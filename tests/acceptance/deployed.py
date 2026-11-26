#!/usr/bin/env python3
"""Exercise a deployed Hanmoto through its public routes.

The runner publishes with the packaged CLI, which uploads through signed URLs
when the deployment offers them, then loads the revision through the content
gateway and moves and reads history. It uses only public endpoints and the
caller's bearer token, so it shows what an unprivileged client can do.

Environment:
  HANMOTO_ENDPOINT   API origin, for example https://hanmoto.example.org
  HANMOTO_TOKEN      Shomei access token of the publishing principal
  HANMOTO_CLI        hanmoto executable
  HANMOTO_EVIDENCE   optional path for the JSON evidence document

The token is never printed. Signed URLs and view grants are bearer secrets and
are reduced to their host and object path in the evidence.
"""

import datetime
import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

ENDPOINT = os.environ["HANMOTO_ENDPOINT"].rstrip("/")
TOKEN = os.environ["HANMOTO_TOKEN"]
CLI = os.environ["HANMOTO_CLI"]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def http(method, url, token=None, data=None, headers=None):
    request = urllib.request.Request(url, method=method, headers=dict(headers or {}))
    if token:
        request.add_header("Authorization", "Bearer " + token)
    if isinstance(data, (dict, list)):
        data = json.dumps(data).encode()
        request.add_header("Content-Type", "application/json")
    try:
        with OPENER.open(request, data=data, timeout=60) as response:
            return response.status, response.read(), lower(response.headers)
    except urllib.error.HTTPError as error:
        return error.code, error.read(), lower(error.headers)


def lower(headers):
    return {name.lower(): value for name, value in headers.items()}


def api(method, path, expected=200, token=TOKEN, **kwargs):
    status, body, _ = http(method, ENDPOINT + path, token=token, **kwargs)
    if status != expected:
        raise SystemExit(f"{method} {path}: expected {expected}, got {status}: {body[:300]!r}")
    return json.loads(body) if body else None


def cli(*arguments):
    environment = {**os.environ, "HANMOTO_ENDPOINT": ENDPOINT, "HANMOTO_TOKEN": TOKEN}
    result = subprocess.run([CLI, *arguments], env=environment, capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(f"hanmoto {arguments[0]} exited {result.returncode}: {result.stderr[:400]}")
    return json.loads(result.stdout)


def redact(url):
    parts = urllib.parse.urlsplit(url)
    path = "/".join(segment if len(segment) < 80 else "<redacted>" for segment in parts.path.split("/"))
    return f"{parts.scheme}://{parts.netloc}{path}"


def view(route, revision, marker):
    grant = api("POST", f"{route}/revisions/{revision}/view-grant")
    status, _, headers = http("GET", grant["url"])
    assert status == 303, f"grant root answered {status}"
    entry = urllib.parse.urljoin(grant["url"], headers["location"])
    status, body, headers = http("GET", entry)
    assert status == 200 and marker.encode() in body, f"entry answered {status}"
    return {
        "origin": redact(grant["url"]),
        "contentSecurityPolicy": headers.get("content-security-policy", "")[:160],
        "cacheControl": headers.get("cache-control"),
    }


def main():
    evidence = {"endpoint": ENDPOINT, "startedAt": datetime.datetime.now(datetime.timezone.utc).isoformat()}
    with tempfile.TemporaryDirectory() as scratch:
        directory = pathlib.Path(scratch) / "report"
        # Fresh bytes each run, so the deployment must stage new objects.
        nonce = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S%f")
        (directory / "assets").mkdir(parents=True)
        (directory / "index.html").write_text('<link rel="stylesheet" href="assets/site.css"><p>Deployed revision one</p><!-- ' + nonce + ' -->')
        (directory / "assets" / "site.css").write_text("p { color: #123456 }")

        # Preparing an upload shows whether the deployment hands out signed URLs.
        first = cli("publish", str(directory), "--title", "Deployment acceptance")
        route = "/v1/publications/" + first["publication"]
        current = api("GET", route + "/current")
        evidence["publish"] = {key: first.get(key) for key in ("publication", "revision", "sequence", "digest", "viewerUrl")}
        evidence["author"] = {"author": current.get("author"), "agentSession": bool(current.get("agentSession"))}
        evidence["view"] = view(route, current["revision"], "Deployed revision one")

        # A signed URL is bound to one staged object and its exact length.
        (directory / "index.html").write_text('<link rel="stylesheet" href="assets/site.css"><p>Deployed revision two</p><!-- ' + nonce + ' -->')
        body = (directory / "index.html").read_bytes()
        digest = hashlib.sha256(body).hexdigest()
        draft = {
            "entryPath": "index.html",
            "files": [
                {"path": "index.html", "sha256": digest, "size": len(body), "mediaType": "text/html"},
                {"path": "assets/site.css", "sha256": hashlib.sha256(b"p { color: #123456 }").hexdigest(),
                 "size": 20, "mediaType": "text/css"},
            ],
        }
        status, prepared_body, _ = http("POST", ENDPOINT + route + "/uploads", token=TOKEN, data=draft,
                                        headers={"Idempotency-Key": "acceptance-" + digest[:16]})
        if status == 200:
            prepared = json.loads(prepared_body)
            targets = prepared.get("directUploads", [])
            evidence["signedUpload"] = {"offered": bool(targets), "missing": len(prepared.get("missing", []))}
            if targets:
                target = targets[0]
                headers = dict(target["headers"])
                wrong, _, _ = http("PUT", target["url"], data=body + b"x", headers={**headers, "Content-Length": str(len(body) + 1)})
                moved = target["url"].replace("/staging/", "/blobs/", 1)
                elsewhere, _, _ = http("PUT", moved, data=body, headers=headers)
                unsigned, _, _ = http("PUT", target["url"].split("?", 1)[0], data=body, headers=headers)
                evidence["signedUpload"].update({
                    "target": redact(target["url"]),
                    "wrongLength": wrong, "otherObject": elsewhere, "withoutSignature": unsigned,
                })
                assert wrong in (400, 403) and elsewhere == 403 and unsigned in (401, 403), evidence["signedUpload"]
        else:
            evidence["signedUpload"] = {"prepareStatus": status, "detail": prepared_body[:200].decode(errors="replace")}

        second = cli("publish", str(directory), "--publication", first["publication"], "--message", "Second revision")
        assert second["sequence"] == first["sequence"] + 1, second
        evidence["secondView"] = view(route, second["revision"], "Deployed revision two")
        identical = cli("publish", str(directory), "--publication", first["publication"])
        evidence["identicalContentAppends"] = identical["changed"]
        assert identical["revision"] == second["revision"] and not identical["changed"], identical
        history = cli("revisions", "--publication", first["publication"])
        evidence["history"] = len(history["items"] if isinstance(history, dict) else history)
        # Moving current needs manage authority. An agent publishes as an editor,
        # so its rollback is refused and the owner's is accepted.
        status, body, _ = http("PUT", ENDPOINT + route + "/current", token=TOKEN,
                               data={"revision": first["revision"], "expectedCurrent": None},
                               headers={"Idempotency-Key": "acceptance-rollback-" + first["revision"][-12:]})
        now = api("GET", route + "/current")["revision"]
        evidence["rollback"] = {"status": status, "currentIsFirst": now == first["revision"]}
        assert (status == 200) == (now == first["revision"]) and status in (200, 403), (status, body[:200])

    evidence["anonymous"] = http("GET", ENDPOINT + route)[0]
    evidence["finishedAt"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    document = json.dumps(evidence, indent=2)
    if os.environ.get("HANMOTO_EVIDENCE"):
        pathlib.Path(os.environ["HANMOTO_EVIDENCE"]).write_text(document + "\n")
    print(document)


if __name__ == "__main__":
    try:
        main()
    except AssertionError as failure:
        print(f"deployed acceptance failed: {failure}", file=sys.stderr)
        sys.exit(1)
