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

from standalone_stack import ROOT, en_object, en_tuple, origin, port, request, run, start_stack

FIXTURES = ROOT / "tests/api/journeys/fixtures"
POLICY = en_object("publication_policy", "hanmoto")


def publication_id():
    alphabet = "0123456789abcdefghjkmnpqrstvwxyz"
    value = uuid4().int
    return "pub_" + "".join(alphabet[(value >> shift) & 31] for shift in range(125, -1, -5))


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


def person_journey(directory, bindings, secrets):
    files = {"html": "index.html", "css": "style.css", "second": "second.html"}
    manifest = {}
    for name, filename in files.items():
        data = (FIXTURES / filename).read_bytes()
        manifest[f"{name}_digest"] = hashlib.sha256(data).hexdigest()
        manifest[f"{name}_size"] = len(data)
    hurl(directory, ("suite", "interface", "--external-service"), {
        **bindings,
        **manifest,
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

    verify_administrator_content(services, target, revision, administrator, marker)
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


def verify_administrator_content(services, target, revision, administrator, marker):
    grant = request(services.server_port, "POST",
                    f"/v1/publications/{target}/revisions/{revision}/view-grant", token=administrator.token)
    url = urlsplit(grant["url"])
    _, entry = request(services.gateway_port, "GET", url.path, headers={"Host": url.netloc}, expected=303)
    content, _ = request(services.gateway_port, "GET", entry, headers={"Host": url.netloc})
    assert marker in content, "signed content did not contain the authored text"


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
    services.seed(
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
    return browser_check(services, owner, ui_port, foreign_port)


if __name__ == "__main__":
    try:
        with TemporaryDirectory(prefix="hanmoto-interface-", dir="/tmp") as work, ExitStack() as stack:
            browser_ran = exercise(stack, Path(work))
    except (AssertionError, RuntimeError) as error:
        sys.exit(str(error))
    browser_result = "Chromium passed" if browser_ran else "Chromium skipped (set HANMOTO_PLAYWRIGHT_MODULE)"
    print(f"Person and administrator Hurl journeys passed. {browser_result}.")
