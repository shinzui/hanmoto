#!/usr/bin/env python3
"""Run management interface journeys against disposable real providers."""

from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import NamedTemporaryFile, TemporaryDirectory
from urllib.parse import urlsplit
from uuid import uuid4

from standalone_stack import ROOT, SCOPE, oracle, service_account, en_object, en_tuple, origin, port, request, run, start_stack

FIXTURES = ROOT / "tests/api/journeys/fixtures"
POLICY = en_object("publication_policy", "hanmoto")


def publication_id():
    return identifier("pub")


def identifier(prefix):
    alphabet = "0123456789abcdefghjkmnpqrstvwxyz"
    value = uuid4().int
    return prefix + "_" + "".join(alphabet[(value >> shift) & 31] for shift in range(125, -1, -5))


def redact(message, secrets):
    for value in secrets:
        message = message.replace(value, "[secret]")
    message = re.sub(r"/(?:~g|s)/[^/\s\"']+", "/[secret]", message)
    # Hurl can print the bare 32-byte base64url share token on assertion failures.
    return re.sub(r"(?<![\w-])[A-Za-z0-9_-]{43}(?![\w-])", "[secret]", message)


def hurl(directory, selection, bindings, secrets):
    command = [
        "hurl-workbench", "--workspace", "hurl-workbench.dhall", "test", *selection,
        "--allow-mutating", "--connect-timeout", "5", "--max-time", "10",
    ]
    for name, value in bindings.items():
        command.extend(("--variable", f"{name}={value}"))
    with NamedTemporaryFile(mode="w", dir=directory) as secret_file:
        secret_file.writelines(f"{name}={value}\n" for name, value in secrets.items())
        secret_file.flush()
        result = subprocess.run(
            [*command, "--secrets-file", secret_file.name], cwd=ROOT,
            capture_output=True, text=True, timeout=120, check=False,
        )
    if result.returncode:
        diagnostic = redact(result.stderr, secrets.values()).strip()
        raise AssertionError(f"{' '.join(selection)} failed\n{diagnostic}")


def manifest_fields():
    files = {"html": "index.html", "css": "style.css", "second": "second.html"}
    manifest = {}
    for name, filename in files.items():
        data = (FIXTURES / filename).read_bytes()
        manifest[f"{name}_digest"] = hashlib.sha256(data).hexdigest()
        manifest[f"{name}_size"] = len(data)
    return manifest


def person_journey(directory, bindings, secrets):
    hurl(directory, ("suite", "interface", "--external-service"), {
        **bindings,
        **manifest_fields(),
        "journey_publication": publication_id(),
        "journey_second": publication_id(),
        "journey_third": publication_id(),
    }, secrets)


def administrator_journey(services, directory, owner, administrator, bindings, secrets):
    listener = services.server_port
    source = directory / "administrator.html"
    marker = b"Administrator opens the owner's published content"
    source.write_bytes(b"<p>" + marker + b"</p>")
    published = json.loads(run(
        [os.environ["HANMOTO_CLI"], "publish", str(source), "--title", "Administrator target"],
        {"HANMOTO_ENDPOINT": origin(listener), "HANMOTO_TOKEN": owner.token},
    ))
    target, revision = published["publication"], published["revision"]
    route = "/v1/publications/" + target
    # Keep a viewer relationship so the former owner can inspect their changed capabilities.
    request(listener, "PUT", route + "/roles", token=owner.token,
            headers={"Idempotency-Key": str(uuid4())},
            data={"principal": owner.subject, "role": "Viewer", "present": True})
    share = request(listener, "POST", route + "/shares", token=owner.token,
                    headers={"Idempotency-Key": str(uuid4())}, data={"audience": "External"})
    guest = urlsplit(share["url"])
    request(listener, "GET", guest.path, headers={"Host": guest.netloc})

    archived = publication_id()
    archive_route = "/v1/publications/" + archived
    request(listener, "PUT", archive_route, token=owner.token,
            headers={"Idempotency-Key": str(uuid4())}, data={"title": "Archived administrator target"})
    request(listener, "POST", archive_route + "/archive", token=owner.token,
            headers={"Idempotency-Key": str(uuid4())})

    verify_content(services, target, revision, administrator, marker)
    hurl(directory, ("recipe", "administrator-journey"), {
        **bindings,
        "administrator_subject": administrator.subject,
        "admin_target": target,
        "archived_target": archived,
        "admin_revision": revision,
        "admin_share": share["share"],
        "admin_guest_host": guest.netloc,
    }, {
        **secrets, "administrator_token": administrator.token, "admin_guest_path": guest.path,
    })


def verify_content(services, target, revision, reader, marker):
    grant = request(services.server_port, "POST",
                    f"/v1/publications/{target}/revisions/{revision}/view-grant", token=reader.token)
    url = urlsplit(grant["url"])
    _, entry = request(services.gateway_port, "GET", url.path, headers={"Host": url.netloc}, expected=303)
    content, _ = request(services.gateway_port, "GET", entry, headers={"Host": url.netloc})
    assert marker in content, "signed content did not contain the authored text"


def collection_cli(services, directory, owner, collaborator, teammate):
    listener = services.server_port
    client = service_account(services.admin, "Collection agent", SCOPE)
    machine = oracle(services.shomei_port, client, "token",
                     {"grant_type": "client_credentials", "scope": SCOPE})["access_token"]
    agent = "agent:" + oracle(services.shomei_port, services.introspector, "introspect", {"token": machine})["sub"]
    services.seed(
        en_tuple(POLICY, "member", "agent", agent),
        en_tuple(POLICY, "creator", "agent", agent),
        en_tuple(en_object("agent", agent), "responsible_person", "person", owner.subject),
    )
    endpoint = origin(listener)

    def cli(*args, token=owner.token):
        return json.loads(run([os.environ["HANMOTO_CLI"], *args],
                              {"HANMOTO_ENDPOINT": endpoint, "HANMOTO_TOKEN": token}))

    def refused(*args):
        env = dict(os.environ, HANMOTO_ENDPOINT=endpoint, HANMOTO_TOKEN=owner.token)
        env.pop("HANMOTO_SERVER", None)
        result = subprocess.run([env["HANMOTO_CLI"], *args], capture_output=True, text=True,
                                env=env, timeout=30, check=False)
        assert result.returncode == 1 and not result.stdout, "expected CLI refusal"
        problem = json.loads(redact(result.stderr, [owner.token]))
        assert problem["code"] == "permission_denied"
        assert "member of this deployment" in problem["guidance"]

    def detail(pub, person=owner, expected=200):
        return request(listener, "GET", "/v1/publications/" + pub, token=person.token, expected=expected)

    def publish(name, flags=(), token=owner.token):
        path = directory / (name + ".html")
        marker = ("Collection fixture " + name).encode()
        path.write_bytes(b"<p>" + marker + b"</p>")
        result = cli("publish", str(path), "--title", name.title() + " page", *flags, token=token)
        assert result["viewerUrl"] and result["revision"]
        return result, marker

    group = cli("collection", "create", "--title", "CLI collection")["collection"]
    assert group.startswith("col_")
    team = "team:reviewers"
    for subject, role in [(agent, "editor"), (team, "viewer")]:
        assert cli("collection", "roles", "grant", group, "--principal", subject, "--role", role)["changed"]
    assert [r["subject"] for r in cli("collection", "roles", "list", group, "--role", "viewer")] == [team]
    created, marker = publish("agent", flags=["--collection", group], token=machine)
    pub = created["publication"]
    summary = detail(pub)["summary"]
    assert summary["owner"] == owner.subject and summary["collection"]["collection"] == group
    current = request(listener, "GET", f"/v1/publications/{pub}/current", token=owner.token)
    assert current["author"] == agent
    verify_content(services, pub, created["revision"], teammate, marker)
    assert [p["publication"] for p in cli("list", "--collection", group, token=teammate.token)] == [pub]
    assert "view" in cli("collection", "show", group, token=teammate.token)["capabilities"]
    assert [r["subject"] for r in cli("roles", "list", "--publication", pub, "--role", "viewer", "--inherited")] == [team]

    direct, marker = publish("direct")
    page, revision = direct["publication"], direct["revision"]
    assignment = ["--publication", page, "--role", "viewer"]
    recipient = ["--principal", collaborator.subject]

    def denied():
        problem = request(listener, "POST", f"/v1/publications/{page}/revisions/{revision}/view-grant",
                          token=collaborator.token, expected=403)
        assert problem["code"] == "permission_denied"

    denied()
    cli("roles", "grant", *assignment, *recipient)
    assert [r["subject"] for r in cli("roles", "list", *assignment)] == [collaborator.subject]
    shell, _ = request(listener, "GET", urlsplit(direct["viewerUrl"]).path)
    assert revision.encode() in shell or b"<html" in shell
    verify_content(services, page, revision, collaborator, marker)
    cli("roles", "revoke", *assignment, *recipient)
    assert cli("roles", "list", *assignment) == []
    denied()
    outsider = services.add_person("outsider@interfaces.example.test")
    refused("roles", "grant", *assignment, "--principal", outsider.subject)
    assert cli("roles", "list", *assignment) == []
    assert cli("collection", "add", group, "--publication", page)["changed"]
    detail(page, teammate)
    assert cli("collection", "remove", "--publication", page)["changed"]
    detail(page, teammate, 403)
    assert cli("collection", "delete", group)["changed"]
    assert detail(pub)["summary"]["collection"] is None
    detail(pub, teammate, 403)


def check_schema_order(stack, directory):
    schema = (ROOT / "config/publication.en").read_text()
    old = re.sub(r"(?ms)^object collection \{.*?^\}\n", "", schema)
    old = re.sub(r"(?m)^  relation collection: collection\n| \| collection->\w+", "", old)
    assert "collection" not in old
    path = directory / "previous.en"
    path.write_text(old)
    services = start_stack(stack, directory, schema_path=path)
    person = services.add_person("probe@interfaces.example.test")
    services.seed(*(en_tuple(POLICY, role, "person", person.subject) for role in ["creator", "member"]))
    for resource, target, statuses in [("publications", publication_id(), (200, 200, 200)),
                                       ("collections", identifier("col"), (503, 503, 404))]:
        base = "/v1/" + resource
        item = base + "/" + target
        for (method, route), status in zip([("PUT", item), ("GET", base), ("GET", item)], statuses):
            args = {"headers": {"Idempotency-Key": str(uuid4())}, "data": {"title": "Probe"}} if method == "PUT" else {}
            result = request(services.server_port, method, route, expected=status, token=person.token, **args)
            code = result.get("code", "")
            if status != 200:
                assert code == ("collection_unavailable" if status == 404 else "authorization_unavailable")
            print("Previous schema", method, route, status, code)


def browser_check(services, owner, ui_port, foreign_port):
    if not os.environ.get("HANMOTO_PLAYWRIGHT_MODULE"):
        return False
    result = subprocess.run(
        ["node", str(ROOT / "tests/acceptance/interface-browser.mjs")],
        input=json.dumps({
            "serverPort": services.server_port, "uiPort": ui_port, "foreignPort": foreign_port,
            "ownerToken": owner.token, "publication": publication_id(), "key": str(uuid4()),
        }), text=True, capture_output=True, timeout=90, check=False,
    )
    if result.returncode:
        raise AssertionError("Chromium interface check failed\n" + redact(result.stderr, [owner.token]).strip())
    return True


def exercise(stack, directory):
    ui_port, foreign_port = port(), port()
    services = start_stack(stack, directory, extra_server_env={
        "HANMOTO_MANAGEMENT_ALLOWED_ORIGINS": origin(ui_port),
    })
    owner = services.add_person("owner@interfaces.example.test")
    collaborator = services.add_person("collaborator@interfaces.example.test")
    administrator = services.add_person("administrator@interfaces.example.test")
    curator = services.add_person("curator@interfaces.example.test")
    teammate = services.add_person("teammate@interfaces.example.test")
    services.seed(
        en_tuple(POLICY, "member", "person", curator.subject),
        en_tuple(POLICY, "member", "person", teammate.subject),
        en_tuple(POLICY, "team", "team", "team:reviewers"),
        en_tuple(en_object("team", "team:reviewers"), "member", "person", teammate.subject),
        en_tuple(POLICY, "member", "person", owner.subject),
        en_tuple(POLICY, "creator", "person", owner.subject),
        en_tuple(POLICY, "member", "person", collaborator.subject),
        en_tuple(POLICY, "member", "person", administrator.subject),
        en_tuple(POLICY, "administrator", "person", administrator.subject),
    )
    bindings = {
        "base_url": origin(services.server_port), "owner_subject": owner.subject,
        "collaborator_subject": collaborator.subject, "journey_key": str(uuid4()),
    }
    secrets = {"owner_token": owner.token, "collaborator_token": collaborator.token}
    person_journey(directory, bindings, secrets)
    administrator_journey(services, directory, owner, administrator, bindings, secrets)
    hurl(directory, ("recipe", "collection-journey"), {
        **bindings,
        **{k: v for k, v in manifest_fields().items() if not k.startswith("second_")},
        "collection_a": identifier("col"), "collection_b": identifier("col"),
        "collection_page": publication_id(), "curator_subject": curator.subject,
        "team_principal": "team:reviewers",
    }, {
        **secrets, "administrator_token": administrator.token, "curator_token": curator.token,
        "teammate_token": teammate.token,
    })
    collection_cli(services, directory, owner, collaborator, teammate)
    for recipe in ("collections", "collection-membership"):
        variables = {"base_url": origin(services.server_port), "collection_id": identifier("col")}
        if recipe == "collection-membership":
            variables["publication_id"] = publication_id()
        hurl(directory, ("recipe", recipe), variables, {"person_token": owner.token})
    return browser_check(services, owner, ui_port, foreign_port)


if __name__ == "__main__":
    try:
        with TemporaryDirectory(prefix="hanmoto-interface-", dir="/tmp") as work, ExitStack() as stack:
            browser_ran = exercise(stack, Path(work))
        with TemporaryDirectory(prefix="hanmoto-order-", dir="/tmp") as work, ExitStack() as stack:
            check_schema_order(stack, Path(work))
    except (AssertionError, RuntimeError) as error:
        sys.exit(str(error))
    browser_result = "Chromium passed" if browser_ran else "Chromium skipped (set HANMOTO_PLAYWRIGHT_MODULE)"
    print(f"Person, administrator and collection Hurl journeys passed. Collection CLI leg and schema-order probe passed. {browser_result}.")
