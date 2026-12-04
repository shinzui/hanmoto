#!/usr/bin/env python3
"""Exercise the CLI parser and observe requests on two independent endpoints."""

from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread

PUBLICATION = "pub_01jkg000000000000000000000"


def server(stack, requests, revision):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            self.observe()
            self.reply({"edges": [], "pageInfo": {"hasNextPage": False, "hasPreviousPage": False}})

        def do_POST(self):
            self.observe()
            if self.path.endswith("/uploads"):
                self.reply({"uploadId": "fixture", "revisionId": revision, "missing": [], "directUploads": []})
            else:
                assert self.path.endswith("/publish")
                self.reply({
                    "publication": PUBLICATION, "revision": revision, "sequence": 1, "digest": "fixture",
                    "viewerUrl": f"https://viewer.example/publications/{PUBLICATION}/revisions/{revision}",
                    "current": revision, "changed": True,
                })

        def observe(self):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            requests.append((self.path, self.headers.get("Authorization")))

        def reply(self, payload):
            body = json.dumps(payload).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    listener = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = Thread(target=listener.serve_forever, daemon=True)
    thread.start()
    stack.callback(thread.join)
    stack.callback(listener.server_close)
    stack.callback(listener.shutdown)
    return f"http://127.0.0.1:{listener.server_port}"


def exercise(cli, stack, home):
    seen_a, seen_b = [], []
    a, b = server(stack, seen_a, "a-revision"), server(stack, seen_b, "b-revision")
    env = {key: value for key, value in os.environ.items() if not key.startswith("HANMOTO_")}
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home))
    config = home / "hanmoto" / "config.yaml"
    config.parent.mkdir()
    tokens = home / "a.token", home / "b.token"
    for path, value in zip(tokens, ("a-token", "b-token")):
        path.write_text(value + "\n")

    def invoke(*arguments, code=0, extra=None):
        process = subprocess.run([cli, *map(str, arguments)], env=env | (extra or {}), capture_output=True, text=True, timeout=10)
        assert process.returncode == code, (process.returncode, process.stderr)
        assert not (process.stdout if code else process.stderr), process.stderr
        return process.stdout if not code else process.stderr

    example = home / "profiles.yaml"
    example.write_text("""server: staging
servers:
  - name: staging
    endpoint: https://hanmoto.staging.example.org
    issuer: https://identity.staging.example.org
    client-id: staging-cli
    redirect-uri: http://127.0.0.1:18765/callback
  - name: production
    endpoint: https://docs.example.org
    issuer: https://identity.example.org
    client-id: production-cli
    redirect-uri: http://127.0.0.1:18765/callback
""")
    missing = home / "missing.yaml"
    invoke("--check-config", code=4)
    invoke("--config", example, "--check-config")
    invoke("--config", missing, "--check-config", code=3)
    for flag in ("--describe-config-json", "--deployment-contract-json"):
        json.loads(invoke("--config", missing, flag))

    config.write_text(f"""server: staging
servers:
  - name: staging
    endpoint: {a}/docs/
  - name: production
    endpoint: {b}
""")
    later = home / "select.yaml"
    later.write_text("server: production\n")
    history = ["revisions", "--publication", PUBLICATION]

    def explain(*args, extra=None):
        return invoke(*args, "--explain-config-json", extra=extra)

    assert str(config) in explain("--config", later)
    assert str(later) in explain("--config", later)
    assert "command-line.occurrence" in explain("--set", "server=production", "--server", "staging")
    assert "HANMOTO_SERVER" in explain("--config", later, extra={"HANMOTO_SERVER": "staging"})
    for flag in ("--explain-config", "--check-config"):
        invoke(flag)
    invoke("--server", "missing", "--token-file", tokens[0], *history, code=4)
    invoke("--server", "staging", "--endpoint", a, "--token-file", tokens[0], *history, code=4)
    invoke("--server", "staging", *history, code=4, extra={"HANMOTO_TOKEN_FILE": str(tokens[0])})
    invoke("--server", "staging", *history, code=4, extra={"HANMOTO_TOKEN": "ambient-secret"})
    assert not seen_a and not seen_b

    error = invoke("--set", "token=first-secret", "--set", "token=second-secret", "--server", "staging", "--explain-config-json", code=4)
    assert "first-secret" not in error and "second-secret" not in error
    assert "redacted" in error

    for content, code in (
        ("servers: [broken-secret\n", 3),
        (f"servers: [{{name: staging, endpoint: {a}}}, {{name: staging, endpoint: {b}}}]\n", 4),
        (f"servers: [{{name: staging, endpoint: {a}, client-secret: hidden-secret}}]\n", 4),
        (f"servers: [{{name: staging, endpoint: {a}, client-id: partial}}]\n", 4),
        ("servers: [{name: staging, endpoint: 'https://user:bad-secret@host?q=1'}]\n", 4),
        ("servers: [{name: staging, endpoint: 'http://remote.example'}]\n", 4),
        ("servers: []\n", 4),
    ):
        later.write_text(content)
        diagnostic = invoke("--config", later, "--explain-config", code=code)
        assert all(value not in diagnostic for value in ("broken-secret", "hidden-secret", "bad-secret")), diagnostic
    later.write_text("server: production\n")
    invoke("--config", later, "--set", "server=", "--check-config", code=4)
    invoke("--set", "not-a-pair", *history, code=2)
    invoke("--set", "server=production", "--server", "staging", "--token-file", tokens[0], *history)
    invoke("--server", "staging", "--set", "server=production", "--token-file", tokens[1], *history)
    invoke("--config", later, "--token-file", tokens[0], *history, extra={"HANMOTO_SERVER": "staging"})
    invoke("--endpoint", b, "--token-file", tokens[1], *history)
    invoke(*history, extra={"HANMOTO_ENDPOINT": a + "/docs", "HANMOTO_TOKEN": "legacy"})
    assert len(seen_a) == 3 and len(seen_b) == 2, (seen_a, seen_b)
    assert [token for _, token in seen_a] == ["Bearer a-token", "Bearer a-token", "Bearer legacy"]
    assert [token for _, token in seen_b] == ["Bearer b-token", "Bearer b-token"]
    assert all(path.startswith("/docs/v1/publications/") for path, _ in seen_a)
    assert all(path.startswith("/v1/publications/") for path, _ in seen_b)

    seen_a.clear()
    seen_b.clear()
    report = home / "report.html"
    report.write_text("<p>Route the same bundle to two servers</p>")
    publish = ["publish", report, "--publication", PUBLICATION]
    assert json.loads(invoke("--server", "staging", "--token-file", tokens[0], *publish))["revision"] == "a-revision"
    assert json.loads(invoke("--server", "production", "--token-file", tokens[1], *publish))["revision"] == "b-revision"
    for calls, prefix, token in ((seen_a, "/docs", "a-token"), (seen_b, "", "b-token")):
        assert calls == [
            (f"{prefix}/v1/publications/{PUBLICATION}/uploads", f"Bearer {token}"),
            (f"{prefix}/v1/publications/{PUBLICATION}/publish", f"Bearer {token}"),
        ]



if __name__ == "__main__":
    with TemporaryDirectory(prefix="hanmoto-cli-config-") as home, ExitStack() as stack:
        exercise(sys.argv[1], stack, Path(home))
