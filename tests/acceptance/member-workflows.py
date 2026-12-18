#!/usr/bin/env python3
"""Run the Labs browser journeys against disposable Shomei and En."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import json
import os
import pty
from pathlib import Path
import re
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from member_stack import MemberFrontend
from standalone_stack import ROOT, boot, en_object, en_tuple, origin, port, request, run, start_stack, stop

POLICY = en_object("publication_policy", "hanmoto")


def native_acceptance(stack, frontend, services, replica, directory, source, owner):
    alternate = services.add_person("alternate@members.example.test")
    frontend.persons["Alternate"] = alternate
    services.seed(en_tuple(POLICY, "member", "person", alternate.subject),
                  en_tuple(POLICY, "creator", "person", alternate.subject))
    callback_port = port()
    callback = f"http://127.0.0.1:{callback_port}/callback"
    client = frontend.register_native(services.admin, callback)
    config = directory / "native.yaml"
    config.write_text(f"""server: personal
servers:
  - name: personal
    endpoint: {origin(services.server_port)}
    issuer: {frontend.issuer}
    client-id: {client}
    redirect-uri: {callback}
  - name: alias
    endpoint: {origin(services.server_port)}/
    issuer: {frontend.issuer}
    client-id: {client}
    redirect-uri: {callback}
  - name: other
    endpoint: {origin(replica)}
    issuer: {frontend.issuer}
    client-id: {client}
    redirect-uri: {callback}
""")
    launchers = directory / "launchers"
    launchers.mkdir()
    for name in ("open", "xdg-open"):
        launcher = launchers / name
        launcher.write_text('#!/bin/sh\nexec node "$HANMOTO_FIXTURE_LAUNCHER" "$1" >/dev/null 2>&1\n')
        launcher.chmod(0o700)
    environment = {key: value for key, value in os.environ.items() if key not in
                   ("HANMOTO_SERVER", "HANMOTO_ENDPOINT", "HANMOTO_TOKEN", "HANMOTO_TOKEN_FILE")}
    environment.update(
        PATH=f"{launchers}:{os.environ['PATH']}",
        XDG_CONFIG_HOME=str(directory),
        XDG_DATA_HOME=str(directory),
        SYSTEM_CERTIFICATE_PATH=str(frontend.certificate),
        SSL_CERT_FILE=str(frontend.certificate),
        HANMOTO_FIXTURE_LAUNCHER=str(ROOT / "tests/acceptance/member-native.mjs"),
    )
    if sys.platform == "darwin":
        keychain = directory / "fixture.keychain"
        run(["security", "create-keychain", "-p", "disposable-fixture", str(keychain)])
        stack.callback(run, ["security", "delete-keychain", str(keychain)])
        environment["HANMOTO_KEYCHAIN"] = str(keychain)

    def invoke(person, interactive=True, profile="personal", arguments=None):
        master, slave = pty.openpty() if interactive else (None, None)
        try:
            command = [os.environ["HANMOTO_CLI"], "--config", str(config), "--server", profile,
                       *(arguments or ["publish", str(source)])]
            return subprocess.run(command, stdin=slave if interactive else subprocess.DEVNULL, capture_output=True,
                                  text=True, env=environment | {"HANMOTO_FIXTURE_PERSON": person}, timeout=45)
        finally:
            if interactive:
                os.close(slave)
                os.close(master)

    noninteractive = invoke("Owner", False)
    assert noninteractive.returncode and "interactive terminal" in noninteractive.stderr and not noninteractive.stdout

    with socket.socket() as occupied:
        occupied.bind(("127.0.0.1", callback_port))
        occupied.listen()
        blocked = invoke("Owner")
        assert blocked.returncode and "port is already in use" in blocked.stderr and not blocked.stdout

    success = invoke("Owner")
    assert success.returncode == 0, success.stderr
    result = json.loads(success.stdout)
    assert result["sequence"] == 1 and owner.subject in success.stderr
    assert result["currentViewerUrl"] == frontend.viewer + "/publications/" + result["publication"]
    assert result["viewerUrl"] == result["currentViewerUrl"] + "/revisions/" + result["revision"]
    detail = request(services.server_port, "GET", "/v1/publications/" + result["publication"], token=owner.token)
    assert detail["summary"]["owner"] == owner.subject
    request(services.server_port, "PUT", "/v1/publications/" + result["publication"] + "/roles",
            token=owner.token, headers={"Idempotency-Key": "native-reader-fixture"},
            data={"principal": frontend.persons["Reader"].subject, "role": "Viewer", "present": True})
    view = subprocess.run(["node", environment["HANMOTO_FIXTURE_LAUNCHER"], "--viewer", result["viewerUrl"]],
                          capture_output=True, timeout=30)
    assert view.returncode == 0, "ordinary Viewer could not render the link emitted by the native publisher"
    other = invoke("Alternate", profile="other")
    assert other.returncode == 0 and alternate.subject in other.stderr, other.stderr
    with ThreadPoolExecutor(max_workers=2) as workers:
        warm = list(workers.map(lambda profile: invoke("Reader", False, profile), ("personal", "alias")))
    assert all(item.returncode == 0 and owner.subject in item.stderr for item in warm)
    assert frontend.refresh_count == 2, "two processes must rotate in order under the same target"
    frontend.token_outage = True
    try:
        interrupted = invoke("Owner", False)
        assert interrupted.returncode and not interrupted.stdout
    finally:
        frontend.token_outage = False
    ambiguous = invoke("Owner", False)
    assert ambiguous.returncode and "interactive terminal" in ambiguous.stderr
    switched = invoke("Reader")
    assert switched.returncode and "original account" in switched.stderr
    assert invoke("Owner").returncode == 0

    removed = invoke("Owner", False, arguments=["auth", "logout"])
    assert removed.returncode == 0 and not removed.stdout
    signed_out = invoke("Owner", False)
    assert signed_out.returncode and "interactive terminal" in signed_out.stderr
    unaffected = invoke("Reader", False, profile="other")
    assert unaffected.returncode == 0 and alternate.subject in unaffected.stderr, unaffected.stderr
    denied = invoke("Reader")
    assert denied.returncode and not denied.stdout and "permission_denied" in denied.stderr, denied.stderr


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

    if journey == "native":
        native_acceptance(stack, frontend, services, replica, directory, source, owner)
        return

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
        for revision in (first["revision"], second["revision"]):
            state = run(["psql", services.database, "-At", "-c",
                         f"SELECT state FROM hanmoto.revision_thumbnails WHERE revision_id = '{revision}'"])
            assert state.strip() == b"pending", "upgrade did not backfill the published revision"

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
    engine = os.environ.get("HANMOTO_BROWSER_ENGINE", "chromium")
    result = subprocess.run(
        ["node", str(ROOT / "tests/acceptance/member-browser.mjs")],
        input=json.dumps({
            "viewer": frontend.viewer,
            "issuer": frontend.issuer,
            "guest": frontend.guest,
            "fingerprint": frontend.fingerprint,
            "engine": engine,
            "proxy": frontend.browser_proxy(stack) if engine == "webkit" else None,
            "subject": frontend.persons["Reader"].subject,
            "journey": journey,
            "publication": first["publication"],
            "pinned": first["revision"],
            "current": second["revision"],
            "pinnedUrl": first["viewerUrl"],
            "otherPublication": other["publication"],
            "directory": str(directory),
        }),
        text=True, capture_output=True, timeout=120, check=False,
    )
    if result.returncode:
        staged = re.sub(r"(/auth/callback|/oauth/authorize|/fixture/sign-in)\?[^\s\"']+", r"\1?[redacted]", result.stderr)
        staged = re.sub(r"/(?:~g|s)/[^/\s\"']+", "/[secret]", staged)
        raise AssertionError(staged.strip())
    if result.stdout:
        print(result.stdout.strip())
    assert not frontend.observed_cookies, "the browser sent its Hanmoto cookie to another host"
    if journey != "upgrade" and engine == "chromium":
        assert frontend.replica_requests == {server_port, replica}, "both replicas must serve session credentials"
    if journey == "viewer" and engine == "chromium":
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
