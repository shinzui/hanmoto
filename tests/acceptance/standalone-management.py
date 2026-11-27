"""Exercise the packaged Hanmoto binaries with real Shomei, En, and PostgreSQL."""

import argparse
import base64
import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time
import urllib.parse


from standalone_stack import (
    ROOT, SCOPE, boot, en_object, en_tuple, oracle, origin, port,
    request, run, service_account, start_stack, stop,
)


def exercise(stack, directory, shares):
    browser_port = port() if shares and os.environ.get("HANMOTO_PLAYWRIGHT_MODULE") else None
    services = start_stack(stack, directory, guest_browser_port=browser_port)
    shomei_port, en_port, server_port, gateway_port = (
        services.shomei_port, services.en_port, services.server_port, services.gateway_port,
    )
    en_key = services.en_key
    server = services.server
    server_env = services.server_env
    person_fixture = services.add_person("standalone-reader@example.test")
    administrator_fixture = services.add_person("standalone-admin@example.test")
    person_token, administrator_token = person_fixture.token, administrator_fixture.token
    agent_client = service_account(services.admin, "Publication agent", SCOPE, "fixture:other", "token-exchange:subject")
    machine = oracle(shomei_port, agent_client, "token", {"grant_type": "client_credentials", "scope": SCOPE})["access_token"]
    wrong_scope = oracle(shomei_port, agent_client, "token", {"grant_type": "client_credentials", "scope": "fixture:other"})["access_token"]
    delegated = oracle(shomei_port, agent_client, "token", {
        "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
        "subject_token": person_token, "subject_token_type": "urn:ietf:params:oauth:token-type:access_token",
        "scope": SCOPE,
    })["access_token"]

    def evidence(token):
        return oracle(shomei_port, services.introspector, "introspect", {"token": token})

    person, agent, delegation = map(evidence, (person_token, machine, delegated))
    assert [record["session_kind"] for record in (person, agent, delegation)] == ["interactive", "machine", "delegated"]
    policy = en_object("publication_policy", "hanmoto")
    agent_id = "agent:" + agent["sub"]
    services.seed(
        en_tuple(policy, "administrator", "person", administrator_fixture.subject),
        en_tuple(policy, "member", "person", administrator_fixture.subject),
        en_tuple(policy, "member", "person", person["sub"]), en_tuple(policy, "member", "agent", agent_id),
        en_tuple(policy, "creator", "person", person["sub"]), en_tuple(policy, "creator", "agent", agent_id),
        en_tuple(en_object("agent", agent_id), "responsible_person", "person", person["sub"]),
    )
    report = directory / "report.html"
    reports = []
    for name, token, author, sid in (
        ("Person", person_token, person["sub"], None),
        ("Machine", machine, agent_id, agent["sid"]),
        ("Delegated", delegated, agent_id, delegation["sid"]),
    ):
        report.write_text(f"<p>{name} publication</p>")
        published = json.loads(run(
            [os.environ["HANMOTO_CLI"], "publish", str(report), "--title", name],
            {"HANMOTO_ENDPOINT": origin(server_port), "HANMOTO_TOKEN": token},
        ))
        route = "/v1/publications/" + published["publication"]
        reports.append(route)
        current = request(server_port, "GET", route + "/current", token=token)
        assert (current["author"], current["agentSession"]) == (author, sid)
        grant = request(server_port, "POST", route + "/revisions/" + current["revision"] + "/view-grant", token=token)
        url = urllib.parse.urlsplit(grant["url"])
        _, entry = request(gateway_port, "GET", url.path, headers={"Host": url.netloc}, expected=303)
        content, _ = request(gateway_port, "GET", entry, headers={"Host": url.netloc})
        assert f"{name} publication".encode() in content
        shell, _ = request(server_port, "GET", urllib.parse.urlsplit(published["viewerUrl"]).path)
        assert b"Hanmoto viewer" in shell
    request(server_port, "GET", reports[0], token=administrator_token)
    assert run(["psql", services.database, "-Atc", "SELECT count(*) FROM hanmoto.publication_policy_links"]).strip() == b"3"
    stop(server)
    # Simulate publications that already existed when policy links were introduced.
    old_links = [en_tuple(en_object("publication", path.rsplit("/", 1)[1]), "policy", "publication_policy", "hanmoto")
                 for path in reports]
    request(en_port, "POST", "/v1/relationships", token=en_key, data={"tuples": [], "deletes": old_links})
    run(["psql", services.database, "-Atc", "DELETE FROM hanmoto.publication_policy_links"])
    server = boot(stack, "HANMOTO_SERVER", server_port, server_env)
    for _ in range(35):
        if run(["psql", services.database, "-Atc", "SELECT count(*) FROM hanmoto.publication_policy_links"]).strip() == b"3":
            break
        time.sleep(0.1)
    else:
        raise AssertionError("Existing publication policy links did not reconcile")
    request(server_port, "GET", reports[0], token=administrator_token)
    person_session = request(server_port, "GET", "/v1/session", token=person_token)
    assert person_session["kind"] == "person" and person_session["subject"] == person["sub"]
    assert "create_publication" in person_session["capabilities"]
    administrator_owned = request(server_port, "GET", "/v1/publications?relation=owned", token=administrator_token)
    assert administrator_owned["edges"] == []
    assert len(request(server_port, "GET", "/v1/publications", token=person_token)["edges"]) == 3
    assert len(request(server_port, "GET", "/v1/publications", token=machine)["edges"]) == 2
    request(server_port, "GET", reports[0], token=machine, expected=403)
    request(server_port, "GET", reports[1], token=wrong_scope, expected=401)
    request(server_port, "GET", reports[1], token=person_fixture.refresh_token, expected=401)
    audit = run(["psql", services.database, "-Atc",
                 "SELECT agent_user_id, represented_user_id FROM hanmoto.delegated_sessions"]).decode().strip()
    assert audit == agent["sub"] + "|" + person["sub"]
    if shares:
        exercise_shares(server_port, gateway_port, en_port, en_key, services.database,
                        reports, report, person_token, machine, browser_port)
    oracle(shomei_port, agent_client, "revoke", {"token": machine})
    request(server_port, "GET", reports[1], token=machine, expected=401)
    stop(server)
    server = boot(stack, "HANMOTO_SERVER", server_port, {**server_env, "HANMOTO_SHOMEI_AUDIENCE": "wrong-audience"})
    request(server_port, "GET", reports[0], token=person_token, expected=401)
    stop(server)
    boot(stack, "HANMOTO_SERVER", server_port, server_env)
    stop(services.en)
    request(server_port, "GET", reports[0], token=person_token, expected=503)
    stop(services.shomei)
    request(server_port, "GET", reports[0], token=person_token, expected=503)


def exercise_shares(server, gateway, en_port, en_key, connection, reports, source, owner, agent, browser_port):
    def cli(token, *args):
        environment = {"HANMOTO_ENDPOINT": origin(server), "HANMOTO_TOKEN": token}
        return json.loads(run([os.environ["HANMOTO_CLI"], *args], environment))

    publication = reports[1].rsplit("/", 1)[1]
    def create(*options):
        return cli(owner, "share", "create", "--publication", publication, *options)

    def guest(url, expected=200):
        target = urllib.parse.urlsplit(url)
        return request(server, "GET", target.path, headers={"Host": target.netloc}, expected=expected)[0]

    def content(body, expected=b"Machine publication"):
        assert b'sandbox="allow-scripts"' in body
        assert b'Revocation blocks new visits immediately' in body
        origin_url = re.search(rb'<iframe[^>]+src="([^"]+)"', body).group(1).decode()
        target = urllib.parse.urlsplit(origin_url)
        _, entry = request(gateway, "GET", target.path, headers={"Host": target.netloc}, expected=303)
        content_bytes, _ = request(gateway, "GET", entry, headers={"Host": target.netloc})
        assert expected in content_bytes
        return target

    pinned = create("--external", "--operation-key", "pinned")
    retry = create("--external", "--operation-key", "pinned")
    assert retry["url"] is None and retry["share"] == pinned["share"]
    follow = create("--external", "--follow-current")
    internal = create("--follow-current")
    old_revision = request(server, "GET", reports[1] + "/current", token=owner)["revision"]
    assert b"Revision 1" in guest(pinned["url"])
    guest_grant = content(guest(follow["url"]))
    discussion_source = reports[1] + "/discussion-source"
    reference = urllib.parse.urlencode({"canonicalRef": "mori://fixture/project/publications/report"})
    selection = {
        "revision": {"number": 1, "token": "sha256:" + "0" * 64},
        "selector": {
            "canonicalTextVersion": "hanmoto-canonical-text/1",
            "position": {"start": 0, "end": 7},
            "quote": {"exact": "Machine"},
        },
    }
    denied = request(server, "GET", discussion_source + "?" + reference, expected=401)
    assert denied["code"] == "invalid_credentials"
    denied = request(server, "POST", discussion_source + "/validate-passage?" + reference,
                     token=guest_grant.path.split("/")[2], data=selection, expected=401)
    assert denied["code"] == "invalid_credentials"
    malformed = request(server, "POST", discussion_source + "/validate-passage?" + reference,
                        token=owner, data={"revision": selection["revision"], "selector": {}}, expected=400)
    assert malformed["code"] == "selector_malformed"
    request(server, "POST", reports[1] + "/shares", token=agent, headers={"Idempotency-Key": "denied"},
            data={"audience": "External"}, expected=403)
    request(server, "POST", reports[1] + "/shares", token=owner, headers={"Idempotency-Key": "conflict"},
            data={"audience": "External", "followCurrent": True, "revision": old_revision}, expected=400)

    source.write_text(
        '<body><p>Second revision</p><script>'
        'try { localStorage.getItem("secret"); document.body.dataset.isolation = "available"; }'
        'catch { document.body.dataset.isolation = "blocked"; }</script></body>'
    )
    revised = cli(agent, "publish", str(source), "--publication", publication)
    assert revised["externalFollowCount"] == 1
    content(guest(pinned["url"]))
    assert b"Revision 2" in guest(follow["url"])
    content(guest(follow["url"]), b"Second revision")
    content(guest(internal["url"]), b"Second revision")
    if browser_port is not None:
        run(["node", str(ROOT / "tests/acceptance/guest-browser.mjs")], data=json.dumps({
            "management": server, "gateway": gateway, "port": browser_port,
            "directory": str(source.parent), "url": follow["url"],
        }).encode())

    request(server, "POST", reports[1] + "/archive", token=owner, headers={"Idempotency-Key": "archive"})
    absent = guest(follow["url"], 404)
    request(server, "POST", reports[1] + "/restore", token=owner, headers={"Idempotency-Key": "restore"})
    content(guest(follow["url"]), b"Second revision")
    request(server, "POST", reports[1] + "/revisions/" + old_revision + "/withdraw", token=owner,
            headers={"Idempotency-Key": "withdraw"}, data={"reason": "Withdrawal fixture"})
    assert guest(pinned["url"], 404) == absent
    expiry = create("--expires-in", "5")
    expiring_grant = content(guest(expiry["url"]), b"Second revision")
    cli(owner, "share", "revoke", "--publication", publication, expiry["share"])
    content(guest(follow["url"]), b"Second revision")
    request(gateway, "GET", expiring_grant.path, headers={"Host": expiring_grant.netloc}, expected=303)
    time.sleep(5.1)
    assert guest(expiry["url"], 404) == absent
    request(gateway, "GET", expiring_grant.path, headers={"Host": expiring_grant.netloc}, expected=410)
    expired = create("--expires-in", "1")
    time.sleep(1.1)
    assert guest(expired["url"], 404) == absent
    token = urllib.parse.urlsplit(follow["url"]).path.split("/")[-1]
    encoded_digest = hashlib.sha256(base64.urlsafe_b64decode(token + "=")).hexdigest()
    digests = run(["psql", connection, "-Atc", "SELECT token_digest FROM hanmoto.share_links"]).decode()
    assert encoded_digest in digests and token not in digests

    en_relation = en_tuple(en_object("publication", publication), "guest", "share_link", internal["share"])
    request(en_port, "POST", "/v1/relationships", token=en_key, data={"tuples": [], "deletes": [en_relation]})
    assert guest(internal["url"], 404) == absent
    for _ in range(2):
        assert cli(owner, "share", "revoke", "--publication", publication, follow["share"])["share"] == follow["share"]
    assert guest(follow["url"], 404) == absent
    invalid = follow["url"].rsplit("/", 1)[0] + "/" + "a" * 43
    assert guest(invalid, 404) == absent
    share_host = urllib.parse.urlsplit(follow["url"]).netloc
    request(server, "GET", "/v1/publications", token=owner, headers={"Host": share_host}, expected=404)
    facts = run(["psql", connection, "-Atc", "SELECT kind, count(*) FROM hanmoto.share_facts GROUP BY kind ORDER BY kind"]).decode().splitlines()
    assert facts == ["created|5", "revoked|2"]

    activity = request(server, "GET", reports[1] + "/activity?first=100", token=owner)
    entries = [edge["node"] for edge in activity["edges"]]
    assert sum(entry["kind"] == "share_created" for entry in entries) == 5
    assert sum(entry["kind"] == "share_revoked" for entry in entries) == 2
    assert all(key not in entry for entry in entries for key in ("token", "digest", "note"))
    final = create("--external", "--note", "Private note")
    request(server, "DELETE", reports[1], token=owner, headers={"Idempotency-Key": "erase"})
    assert guest(final["url"], 404) == absent
    assert run(["psql", connection, "-Atc",
                "SELECT count(*) FROM hanmoto.share_links WHERE note IS NOT NULL OR token_digest IS NOT NULL"]).strip() == b"0"
    assert any(b"Too many share requests" in guest(invalid, (404, 429)) for _ in range(122))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shares", action="store_true", help="also exercise guest links and the sharing CLI")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="hanmoto-management-", dir="/tmp") as work:
        with contextlib.ExitStack() as resources:
            exercise(resources, Path(work), options.shares)
    print("Standalone management, delegation, authorization, and signed reads passed.")
