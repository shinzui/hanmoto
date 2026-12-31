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

    def publication_ids(token, query=""):
        page = request(server_port, "GET", "/v1/publications" + query, token=token)
        return [edge["node"]["publication"] for edge in page["edges"]]

    administrator_visible = publication_ids(administrator_token)
    assert sorted(administrator_visible) == sorted(route.rsplit("/", 1)[-1] for route in reports)
    assert publication_ids(administrator_token, "?relation=granted") == []
    assert publication_ids(person_token) == publication_ids(person_token, "?relation=granted") == administrator_visible
    assert len(request(server_port, "GET", "/v1/publications", token=machine)["edges"]) == 2
    request(server_port, "GET", reports[0], token=machine, expected=403)
    request(server_port, "GET", reports[1], token=wrong_scope, expected=401)
    request(server_port, "GET", reports[1], token=person_fixture.refresh_token, expected=401)
    audit = run(["psql", services.database, "-Atc",
                 "SELECT agent_user_id, represented_user_id FROM hanmoto.delegated_sessions"]).decode().strip()
    assert audit == agent["sub"] + "|" + person["sub"]
    if shares:
        erased_shares = exercise_shares(server_port, gateway_port, en_port, en_key, services.database,
                                        reports, report, person_token, machine, browser_port)
        exercise_share_listings(services, report, person_fixture, administrator_fixture, erased_shares)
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
    return {entry["share"] for entry in (pinned, follow, internal, expiry, expired, final)}


def exercise_share_listings(services, source, creator, administrator, erased_shares):
    server = services.server_port
    other = services.add_person("standalone-second-creator@example.test")
    policy = en_object("publication_policy", "hanmoto")
    services.seed(en_tuple(policy, "member", "person", other.subject),
                  en_tuple(policy, "creator", "person", other.subject))

    def listing(caller, path="/v1/shares", expected=200, **filters):
        query = urllib.parse.urlencode(filters)
        return request(server, "GET", f"{path}?{query}", token=caller.token, expected=expected)

    def nodes(page):
        result = [edge["node"] for edge in page["edges"]]
        fields = {"publication", "title", "share", "audience", "revision", "followCurrent",
                  "note", "creator", "createdAt", "expiresAt", "status", "revokedAt"}
        assert all(node.keys() == fields for node in result)
        return result

    def share_ids(page):
        return [node["share"] for node in nodes(page)]

    def admin_ids(**filters):
        return set(share_ids(listing(administrator, "/v1/admin/shares", first=100, **filters)))

    def publication_route(publication):
        return f"/v1/publications/{publication}"

    def issue(caller, publication, audience):
        issued = request(server, "POST", publication_route(publication) + "/shares", token=caller.token,
                         headers={"Idempotency-Key": "listing"}, data={"audience": audience})
        assert issued["url"]
        return issued["share"]

    source.write_text("<p>Cross-publication share listing</p>")
    by_share = {}
    for index in range(30):
        title = f"Share listing {index}"
        published = json.loads(run(
            [os.environ["HANMOTO_CLI"], "publish", str(source), "--title", title],
            {"HANMOTO_ENDPOINT": origin(server), "HANMOTO_TOKEN": creator.token},
        ))
        publication = published["publication"]
        audience = "External" if index % 2 == 0 else "Internal"
        by_share[issue(creator, publication, audience)] = (publication, title, audience)

    issued = list(by_share)
    shared_publication = by_share[issued[0]][0]
    assert share_ids(listing(other)) == []
    request(server, "PUT", publication_route(shared_publication) + "/roles", token=creator.token,
            headers={"Idempotency-Key": "listing-manager"},
            data={"principal": other.subject, "role": "Manager", "present": True})
    other_share = issue(other, shared_publication, "Internal")

    # Make ties span page boundaries and add a reservation that must stay invisible.
    run(["psql", services.database, "-v", "ON_ERROR_STOP=1", "-v", "ids=" + ",".join(issued),
         "-v", "publication=" + shared_publication, "-v", "creator=" + creator.subject], data=b"""
        UPDATE hanmoto.share_links AS link
        SET created_at = '2026-01-01T00:00:00Z'::timestamptz + (fixture.ordinality / 16) * interval '1 second'
        FROM unnest(string_to_array(:'ids', ',')) WITH ORDINALITY AS fixture(share_id, ordinality)
        WHERE link.share_id = fixture.share_id;
        INSERT INTO hanmoto.share_links
          (share_id, publication_id, creator, operation_key, request_digest, audience, expires_at, status)
        VALUES ('listing-pending', :'publication', :'creator', 'listing-pending',
                'fixture', 'External', now() + interval '1 hour', 'pending');
    """)
    expected = sorted(issued[15:]) + sorted(issued[:15])
    first = listing(creator, creator="me", status="active", first=7)
    page = first
    active = nodes(first)
    while page["pageInfo"]["hasNextPage"]:
        page = listing(creator, creator="me", status="active", first=7, after=page["pageInfo"]["endCursor"])
        active.extend(nodes(page))
    assert [node["share"] for node in active] == expected
    assert all(node["creator"] == creator.subject and node["status"] == "active" for node in active)
    assert [(node["publication"], node["title"], node["audience"]) for node in active] == [
        by_share[share] for share in expected
    ]
    last = listing(creator, status="active", last=7)
    assert share_ids(last) == expected[-7:]
    previous = listing(creator, status="active", last=7, before=last["pageInfo"]["startCursor"])
    assert share_ids(previous) == expected[-14:-7]
    assert share_ids(listing(other)) == [other_share]
    for filters, code in [
        ({"first": 101}, "page_size_too_large"),
        ({"first": "unrecognized"}, "invalid_integer"),
        ({"first": 7, "after": "invalid"}, "invalid_cursor"),
        ({"status": "pending"}, "invalid_filter"),
    ]:
        assert listing(creator, expected=400, **filters)["code"] == code
    assert listing(creator, expected=403, creator=other.subject)["code"] == "permission_denied"
    assert listing(creator, "/v1/admin/shares", expected=403)["code"] == "permission_denied"
    error = listing(administrator, "/v1/admin/shares", expected=400, audience="Guest")
    assert (error["code"], error["parameter"]) == ("invalid_filter", "audience")

    request(server, "POST", publication_route(shared_publication) + "/archive", token=creator.token,
            headers={"Idempotency-Key": "listing-archive"})
    assert share_ids(listing(other)) == []
    assert admin_ids(publication=shared_publication) == {issued[0], other_share}
    request(server, "POST", publication_route(shared_publication) + "/restore", token=creator.token,
            headers={"Idempotency-Key": "listing-restore"})

    # Transfer a publication whose link would be on the next page.
    transferred = expected[7]
    transferred_publication = by_share[transferred][0]
    request(server, "PUT", publication_route(transferred_publication) + "/owner", token=creator.token,
            headers={"Idempotency-Key": "listing-transfer"}, data={"owner": other.subject})
    next_page = listing(creator, status="active", first=7, after=first["pageInfo"]["endCursor"])
    assert share_ids(next_page) == expected[8:15]
    assert share_ids(listing(other)) == [other_share]

    revoked, expired = [share for share in issued if share != transferred][:2]
    request(server, "DELETE", publication_route(by_share[revoked][0]) + "/shares/" + revoked,
            token=creator.token, headers={"Idempotency-Key": "listing-revoke"})
    run(["psql", services.database, "-v", "ON_ERROR_STOP=1", "-v", "revoked=" + revoked,
         "-v", "expired=" + expired], data=b"""
        UPDATE hanmoto.share_links SET expires_at = now() - interval '1 second'
        WHERE share_id IN (:'revoked', :'expired');
    """)
    visible = [share for share in expected if share != transferred]
    assert share_ids(listing(creator, first=100, status="active")) == [
        share for share in visible if share not in {revoked, expired}
    ]
    assert share_ids(listing(creator, status="revoked")) == [revoked]
    assert share_ids(listing(creator, status="expired")) == [expired]
    assert share_ids(listing(creator, first=100)) == visible
    assert share_ids(listing(creator, first=100, status="any")) == visible

    admin = listing(administrator, "/v1/admin/shares", first=100)
    assert set(share_ids(admin)) == set(issued) | {other_share} | erased_shares
    assert {node["share"] for node in nodes(admin) if node["title"] is None} == erased_shares
    assert [share for share in share_ids(admin) if share in by_share] == expected
    assert admin_ids(owner=other.subject) == {transferred}
    assert admin_ids(owner=creator.subject) == set(issued) - {transferred} | {other_share}
    assert admin_ids(publication=shared_publication) == {issued[0], other_share}
    page = listing(administrator, "/v1/admin/shares", first=1, publication=shared_publication)
    assert share_ids(page) == [other_share] and page["pageInfo"]["hasNextPage"]
    page = listing(administrator, "/v1/admin/shares", first=1, publication=shared_publication,
                   after=page["pageInfo"]["endCursor"])
    assert share_ids(page) == [issued[0]] and not page["pageInfo"]["hasNextPage"]
    internal = {share for share, (_, _, audience) in by_share.items() if audience == "Internal"}
    # The original erased fixture has three internal links.
    assert admin_ids(audience="Internal") - erased_shares == internal | {other_share}
    assert len(admin_ids(audience="Internal") & erased_shares) == 3
    assert admin_ids(status="active") == set(issued) - {revoked, expired} | {other_share}
    assert admin_ids(status="active", owner=creator.subject, audience="External") == (
        set(issued) - internal - {revoked, expired, transferred}
    )
    filters = {"status": "active", "publication": transferred_publication, "audience": by_share[transferred][2]}
    assert admin_ids(owner=other.subject, **filters) == {transferred}
    assert admin_ids(owner=creator.subject, **filters) == set()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shares", action="store_true", help="also exercise guest links and the sharing CLI")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="hanmoto-management-", dir="/tmp") as work:
        with contextlib.ExitStack() as resources:
            exercise(resources, Path(work), options.shares)
    print("Standalone management, delegation, authorization, and signed reads passed.")
