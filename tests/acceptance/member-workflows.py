#!/usr/bin/env python3
"""Run the Labs browser journeys against disposable Shomei and En."""

from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from member_stack import MemberFrontend
from standalone_stack import ROOT, boot, en_object, en_tuple, origin, port, request, run, start_stack, stop

POLICY = en_object("publication_policy", "hanmoto")


def exercise(stack, directory, journey):
    frontend = MemberFrontend(stack, directory)
    upgrading = journey == "upgrade"
    services = start_stack(
        stack, directory, guest_browser_port=frontend.port, browser_fixture=frontend, previous=upgrading,
    )
    server_port = services.server_port
    replica = port()
    if not upgrading:
        boot(stack, "HANMOTO_SERVER", replica, {**services.server_env, "HTTP_PORT": str(replica)})
        frontend.use_replica(replica)
    frontend.database = services.database
    frontend.persons.update({
        "Reader": services.add_person("reader@members.example.test"),
        "Other member": services.add_person("other@members.example.test"),
    })
    services.seed(*(en_tuple(POLICY, "member", "person", person.subject) for person in frontend.persons.values()))
    owner = services.add_person("owner@members.example.test")
    editor = services.add_person("editor@members.example.test")
    frontend.persons.update({"Owner": owner, "Editor": editor})
    services.seed(
        en_tuple(POLICY, "member", "person", owner.subject),
        en_tuple(POLICY, "creator", "person", owner.subject),
        en_tuple(POLICY, "member", "person", editor.subject),
    )
    source = directory / "content"
    source.mkdir()
    (source / "style.css").write_text("p { color: rgb(8, 60, 120); }")
    (source / "index.html").write_text("""
        <link rel="stylesheet" href="style.css">
        <p>First member revision</p>
        <button onclick="parent.postMessage({type:'hanmoto.grant.expired.v1'}, '*')">Signal grant expiry</button>
    """)

    def publish(*arguments):
        return json.loads(run(
            [os.environ["HANMOTO_CLI"], "publish", str(source), *arguments],
            {"HANMOTO_ENDPOINT": origin(server_port), "HANMOTO_TOKEN": owner.token},
        ))

    first = publish("--title", "Member publication")
    (source / "index.html").write_text("<p>Second member revision</p>")
    second = publish("--publication", first["publication"])
    route = "/v1/publications/" + first["publication"]

    def mutate(path, data):
        return request(server_port, "PUT", route + path, token=owner.token,
                       headers={"Idempotency-Key": str(uuid4())}, data=data)

    reader = frontend.persons["Reader"]
    mutate("/roles", {"principal": reader.subject, "role": "Viewer", "present": True})
    mutate("/roles", {"principal": editor.subject, "role": "Editor", "present": True})
    mutate("/labels/pilot", {"revision": first["revision"]})
    if upgrading:
        stop(services.server)
        migration_env = {"DATABASE_URL": services.database}
        run([os.environ["HANMOTO_MIGRATE"], "up"], migration_env)
        run([os.environ["HANMOTO_MIGRATE"], "verify"], migration_env)
        server_port = port()
        boot(stack, "HANMOTO_SERVER", server_port, {**services.server_env, "HTTP_PORT": str(server_port)})
        frontend.app = server_port
        boot(stack, "HANMOTO_SERVER", replica, {**services.server_env, "HTTP_PORT": str(replica)})
        frontend.use_replica(replica)
        # Preserve the previously published ID and the machine/native publish API.
        current = request(server_port, "GET", route + "/current", token=owner.token)
        assert current["revision"] == second["revision"]
        source.joinpath("index.html").write_text("<p>Published after the migration</p>")
        after = publish("--publication", first["publication"])
        assert after["publication"] == first["publication"]

    for path in ("/app/api/v1/publications/unknown/revisions/unknown/view-grant", "/auth/logout"):
        host = {"Host": frontend.viewer.split("://", 1)[1]}
        request(server_port, "POST", path, headers=host, expected=403)
        request(server_port, "POST", path, headers={**host, "Origin": frontend.issuer}, expected=403)
    frontend.operations.update({
        "move-label": lambda: mutate("/labels/pilot", {"revision": second["revision"]}),
        "remove-viewer": lambda: mutate("/roles", {"principal": reader.subject, "role": "Viewer", "present": False}),
    })
    request(server_port, "GET", route, expected=401)
    if journey == "publish":
        (source / "index.html").write_text("<p>Unrelated fixture</p>")
        other = publish("--title", "Private to the owner")
        selected = directory / "browser-bundle"
        selected.mkdir()
        (selected / "index.html").write_text('<link rel="stylesheet" href="accent.css"><p>Browser-authored publication</p>')
        (selected / "accent.css").write_text("p { color: rgb(14, 82, 169); }")
        not_html = directory / "missing-entry"
        not_html.mkdir()
        (not_html / "guide.html").write_text("<p>No entry</p>")
        (directory / "second.html").write_text("<p>Browser revision two</p>")
        (directory / "third.html").write_text("<p>Browser revision three</p>")

        def concurrent(current_publication):
            (source / "index.html").write_text("<p>Concurrent current revision</p>")
            publish("--publication", current_publication)

        frontend.operations["remove-editor"] = lambda: mutate("/roles", {
            "principal": editor.subject, "role": "Editor", "present": False,
        })
        frontend.advance_current = concurrent
    elif journey == "share":
        def advance(current_publication):
            assert current_publication == first["publication"]
            (source / "index.html").write_text("<p>New latest after sharing</p>")
            publish("--publication", current_publication)
        frontend.advance_current = advance
        other = {"publication": None}
    else:
        other = {"publication": None}
    result = subprocess.run(
        ["node", str(ROOT / "tests/acceptance/member-browser.mjs")],
        input=json.dumps({
            "viewer": frontend.viewer,
            "issuer": frontend.issuer,
            "guest": frontend.guest,
            "fingerprint": frontend.fingerprint,
            "subject": frontend.persons["Reader"].subject,
            "journey": journey,
            "publication": first["publication"],
            "pinned": first["revision"],
            "otherPublication": other["publication"],
            "directory": str(directory),
        }),
        text=True, capture_output=True, timeout=120, check=False,
    )
    if result.returncode:
        staged = re.sub(r"(/auth/callback|/oauth/authorize|/fixture/sign-in)\?[^\s\"']+", r"\1?[redacted]", result.stderr)
        staged = re.sub(r"/(?:~g|s)/[^/\s\"']+", "/[secret]", staged)
        raise AssertionError(staged.strip())
    assert not frontend.observed_cookies, "the browser sent its Hanmoto cookie to another host"
    if journey != "upgrade":
        assert frontend.replica_requests == {server_port, replica}, "both replicas must serve session credentials"
    if journey == "viewer":
        assert frontend.refresh_count == 1, "concurrent requests must rotate the provider token once"
    if journey == "publish":
        assert frontend.refresh_count >= 1, "publishing must recover a provider session"


if __name__ == "__main__":
    try:
        with TemporaryDirectory(prefix="hanmoto-member-", dir="/tmp") as work, ExitStack() as stack:
            exercise(stack, Path(work), sys.argv[1] if len(sys.argv) > 1 else "viewer")
    except (AssertionError, RuntimeError) as error:
        sys.exit(str(error))
    print("Hanmoto member browser journey passed against disposable Shomei and En.")
