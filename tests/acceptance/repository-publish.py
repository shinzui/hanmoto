#!/usr/bin/env python3
"""Run cross-deployment publication recovery using real disposable providers."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import pty
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread

from standalone_stack import en_object, en_tuple, origin, request, run, start_stack


class ManagementProxy:
    def __init__(self, stack, backend):
        self.drop = None
        self.after_publish = None
        fixture = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.forward()

            do_PUT = do_POST = do_GET

            def log_message(self, *_):
                pass

            def forward(self):
                if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                    chunks = []
                    while size := int(self.rfile.readline().split(b";", 1)[0].strip(), 16):
                        chunks.append(self.rfile.read(size))
                        assert self.rfile.read(2) == b"\r\n"
                    assert self.rfile.readline() == b"\r\n"
                    body = b"".join(chunks)
                else:
                    body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                headers = {key: value for key, value in self.headers.items()
                           if key.lower() not in ("transfer-encoding", "content-length", "connection")}
                with_socket = HTTPConnection("127.0.0.1", backend, timeout=10)
                try:
                    with_socket.request(self.command, self.path, body=body, headers=headers)
                    response = with_socket.getresponse()
                    payload = response.read()
                    stage = (self.command, self.path.rsplit("/", 1)[1])
                    if fixture.drop and fixture.drop(stage) and response.status == 200:
                        self.close_connection = True
                        return
                    if stage == ("POST", "publish") and response.status == 200 and fixture.after_publish:
                        callback, fixture.after_publish = fixture.after_publish, None
                        callback()
                    self.send_response(response.status)
                    for key, value in response.getheaders():
                        if key.lower() not in ("transfer-encoding", "content-length", "connection", "server", "date"):
                            self.send_header(key, value)
                    self.send_header("Content-Length", str(len(payload)))
                    self.end_headers()
                    self.wfile.write(payload)
                finally:
                    with_socket.close()

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.endpoint = origin(server.server_port)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stack.callback(thread.join)
        stack.callback(server.server_close)
        stack.callback(server.shutdown)


def exercise(stack, root):
    a_dir, b_dir = root / "a", root / "b"
    a_dir.mkdir()
    b_dir.mkdir()
    a, b = start_stack(stack, a_dir), start_stack(stack, b_dir)
    proxy = ManagementProxy(stack, a.server_port)
    policy = en_object("publication_policy", "hanmoto")
    tokens = {}
    for name, service in (("author", a), ("colleague", a), ("second", b)):
        person = service.add_person(f"{name}@example.test")
        service.seed(en_tuple(policy, "member", "person", person.subject),
                     en_tuple(policy, "creator", "person", person.subject))
        file = root / f"{name}.token"
        file.write_text(person.token)
        tokens[name] = (file, person)
    config = root / "targets.yaml"
    config.write_text(f"""servers:
  - name: a
    endpoint: {proxy.endpoint}
  - name: colleague-alias
    endpoint: {proxy.endpoint}/
  - name: b
    endpoint: {origin(b.server_port)}
  - name: retargeted
    endpoint: {proxy.endpoint}/separate
""")
    env = {key: value for key, value in os.environ.items() if key not in
           ("HANMOTO_SERVER", "HANMOTO_ENDPOINT", "HANMOTO_TOKEN", "HANMOTO_TOKEN_FILE")}
    env["XDG_CONFIG_HOME"] = str(root)
    original, cloned = root / "original", root / "clone"
    original.mkdir()

    def git(directory, *args):
        return run(["git", "-C", str(directory), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                    "-c", "core.hooksPath=/dev/null", *args])

    def invoke(cwd, name, server, *args, remember=False, code=0):
        master, slave = pty.openpty() if remember else (None, None)
        try:
            if remember:
                os.write(master, b"y\n")
            command = [os.environ["HANMOTO_CLI"], "--config", str(config), "--server", server,
                       "--token-file", str(tokens[name][0]), "publish", *args]
            result = subprocess.run(command, cwd=cwd, env=env, stdin=slave if remember else subprocess.DEVNULL,
                                    text=True, capture_output=True, timeout=30)
        finally:
            if remember:
                os.close(slave)
                os.close(master)
        assert result.returncode == code, (result.returncode, result.stderr)
        return json.loads(result.stdout) if code == 0 else result.stderr

    git(original, "init", "-q")
    folder = original / "docs"
    folder.mkdir()
    report = folder / "report.html"
    report.write_text("<p>Original binding</p>")
    mapping = original / "hanmoto.publications.json"
    private = original / ".git" / "hanmoto" / "pending.json"
    proxy.drop = lambda stage: stage[0] == "PUT" and stage[1].startswith("pub_")
    invoke(folder, "author", "a", "report.html", remember=True, code=1)
    reserved = json.loads(private.read_text())["publications"][0]["publication"]
    assert not mapping.exists()
    proxy.drop = None
    first = invoke(folder, "author", "colleague-alias", "report.html")
    assert first["publication"] == reserved and first["sequence"] == 1
    assert not json.loads(private.read_text())["publications"]

    second = invoke(original, "second", "b", "docs/report.html", remember=True)
    assert first["publication"] != second["publication"] and second["sequence"] == 1
    before = json.loads(mapping.read_text())
    assert {entry["endpoint"] for entry in before["publications"]} == {proxy.endpoint, origin(b.server_port)}
    assert "Deliberately create" in invoke(original, "author", "retargeted", "docs/report.html", code=1)
    request(a.server_port, "PUT", "/v1/publications/" + first["publication"] + "/roles",
            token=tokens["author"][1].token, headers={"Idempotency-Key": "fixture-editor"},
            data={"principal": tokens["colleague"][1].subject, "role": "Editor", "present": True})
    git(original, "add", "docs/report.html", mapping.name)
    git(original, "commit", "-qm", "docs: share the publication bindings")
    git(root, "clone", "-q", str(original), str(cloned))

    report.write_text("<p>Revision with a lost reply</p>")
    proxy.drop = lambda stage: stage == ("POST", "publish")
    invoke(folder, "author", "a", "report.html", code=1)
    saved = json.loads(private.read_text())["publications"][0]
    assert saved["upload"] and saved["publication"] == first["publication"]
    proxy.drop = None
    assert "original account" in invoke(folder, "colleague", "a", "report.html", code=1)
    report.write_text("<p>Different file</p>")
    assert "original account" in invoke(folder, "author", "a", "report.html", code=1)
    report.write_text("<p>Revision with a lost reply</p>")
    recovered = invoke(folder, "author", "a", "report.html")
    assert recovered["sequence"] == 2 and recovered["publication"] == first["publication"]

    clone_report = cloned / "docs" / "report.html"
    clone_report.write_text("<p>Independent edit from a stale checkout</p>")
    clone_map = cloned / mapping.name
    stale_mapping = clone_map.read_bytes()
    conflict = invoke(cloned, "colleague", "colleague-alias", "docs/report.html", code=1)
    assert "current_conflict" in conflict and clone_map.read_bytes() == stale_mapping
    next_revision = invoke(cloned, "colleague", "colleague-alias", "docs/report.html",
                           "--expected-current", recovered["current"])
    assert next_revision["sequence"] == 3 and next_revision["publication"] == first["publication"]
    assert invoke(cloned, "colleague", "a", "docs/report.html")["changed"] is False
    remote_b = request(b.server_port, "GET", "/v1/publications/" + second["publication"] + "/current",
                       token=tokens["second"][1].token)
    assert remote_b["revision"] == second["revision"]

    clone_report.write_text("<p>Recover after the mapping write fails</p>")
    acknowledged = clone_map.read_bytes()
    proxy.after_publish = lambda: clone_map.write_text("invalid state")
    assert "Invalid Hanmoto state" in invoke(cloned, "colleague", "a", "docs/report.html", code=1)
    clone_map.write_bytes(acknowledged)
    fourth = invoke(cloned, "colleague", "a", "docs/report.html")
    assert fourth["sequence"] == 4

    clone_report.write_text("<p>Draft keeps current</p>")
    draft = invoke(cloned, "colleague", "a", "docs/report.html", "--no-set-current")
    assert draft["current"] == fourth["revision"]
    clone_report.write_text("<p>Two local updates to independent destinations</p>")
    with ThreadPoolExecutor(max_workers=2) as workers:
        primary = workers.submit(invoke, cloned, "colleague", "a", "docs/report.html")
        secondary = workers.submit(invoke, cloned, "second", "b", "docs/report.html")
        accepted = primary.result(), secondary.result()
    mapping_by_endpoint = {entry["endpoint"]: entry for entry in json.loads(clone_map.read_text())["publications"]}
    assert mapping_by_endpoint[proxy.endpoint]["current"] == accepted[0]["revision"]
    assert mapping_by_endpoint[origin(b.server_port)]["current"] == accepted[1]["revision"]

    (cloned / "index.html").write_text("<p>Publish the repository root</p>")
    root_first = invoke(cloned, "colleague", "a", ".", remember=True)
    root_again = invoke(cloned, "colleague", "a", ".")
    assert root_again["revision"] == root_first["revision"] and root_again["changed"] is False

    adopted_file = cloned / "adopted.html"
    adopted_file.write_text("<p>Adopt an existing publication</p>")
    adopted = invoke(cloned, "second", "b", adopted_file.name, "--publication", second["publication"], remember=True)
    assert adopted["publication"] == second["publication"]
    assert any(entry["path"] == adopted_file.name and entry["publication"] == second["publication"]
               for entry in json.loads(clone_map.read_text())["publications"])
    print("Verified two endpoints, clone adoption, stable retry keys, conflicts and mapping recovery.")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="hanmoto-repo-", dir="/tmp") as work, ExitStack() as stack:
        exercise(stack, Path(work))
