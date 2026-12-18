#!/usr/bin/env python3
"""Publish and retire a thumbnail through disposable real services."""

from contextlib import ExitStack
import http.client
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess
from tempfile import TemporaryDirectory
import time
from uuid import uuid4

from standalone_stack import ROOT, en_object, en_tuple, origin, port, request, run, start_stack, stop


def get(listener, path, token, validator=None):
    headers = {"Authorization": "Bearer " + token, "Accept": "image/webp, application/problem+json"}
    if validator is not None:
        headers["If-None-Match"] = validator
    connection = http.client.HTTPConnection("127.0.0.1", listener, timeout=7)
    try:
        connection.request("GET", path, headers=headers)
        response = connection.getresponse()
        return response.status, dict((key.lower(), value) for key, value in response.getheaders()), response.read()
    finally:
        connection.close()


def dimensions(image):
    assert image[:4] == b"RIFF" and image[8:12] == b"WEBP"
    assert len(image) == int.from_bytes(image[4:8], "little") + 8
    tag = image[12:16]
    if tag == b"VP8X":
        return tuple(int.from_bytes(image[offset:offset + 3], "little") + 1 for offset in (24, 27))
    if tag == b"VP8L":
        bits = int.from_bytes(image[21:25], "little")
        return (bits & 16383) + 1, ((bits >> 14) & 16383) + 1
    assert tag == b"VP8 " and image[23:26] == bytes.fromhex("9d 01 2a")
    return tuple(int.from_bytes(image[offset:offset + 2], "little") & 16383 for offset in (26, 28))


def start_renderer(stack, directory, listener, token, filesystem):
    cmd = [os.environ["HANMOTO_RENDERER"]]
    if os.environ.get("HANMOTO_RENDERER_FIXTURE_MODE") == "1":
        cmd.append("--serve-fixtures")
    log = stack.enter_context((directory / "renderer.log").open("w+"))
    process = subprocess.Popen(cmd, env={
        **os.environ, "HANMOTO_RENDERER_PORT": str(listener), "HANMOTO_RENDERER_TOKEN": token,
        "HANMOTO_RENDERER_FS_ROOT": filesystem,
    }, stdout=log, stderr=log)
    stack.callback(stop, process)
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline and process.poll() is None:
        try:
            request(listener, "GET", "/health/ready")
            return
        except (OSError, AssertionError):
            time.sleep(0.1)
    log.seek(0)
    raise AssertionError(f"renderer failed readiness: {log.read().strip()}")


def problem(result):
    status, _, body = result
    return status, json.loads(body)["code"]


def exercise(stack, directory):
    listener, renderer_token = port(), secrets.token_urlsafe(32)
    services = start_stack(stack, directory, extra_server_env={
        "HANMOTO_RENDERER_URL": origin(listener), "HANMOTO_RENDERER_TOKEN": renderer_token,
    })
    filesystem = services.gateway_env["HANMOTO_GATEWAY_FS_ROOT"]
    start_renderer(stack, directory, listener, renderer_token, filesystem)
    owner = services.add_person("owner@thumbnails.example.test")
    stranger = services.add_person("stranger@thumbnails.example.test")
    policy = en_object("publication_policy", "hanmoto")
    services.seed(*(en_tuple(policy, relation, "person", owner.subject) for relation in ("member", "creator")))
    services.seed(en_tuple(policy, "member", "person", stranger.subject))

    def publish(path, *options):
        environment = {name: value for name, value in os.environ.items() if name != "HANMOTO_SERVER"}
        result = subprocess.run([os.environ["HANMOTO_CLI"], "publish", str(path), *options],
            env={**environment, "HANMOTO_ENDPOINT": origin(services.server_port), "HANMOTO_TOKEN": owner.token},
            capture_output=True, timeout=45, check=False, cwd=directory,
        )
        if result.returncode:
            raise AssertionError("Fixture publish failed: " + result.stderr.decode().replace(owner.token, "[secret]").strip())
        return json.loads(result.stdout)

    architecture = directory / "hanmoto-architecture.html"
    shutil.copyfile(ROOT / "docs/artifacts/hanmoto-architecture.html", architecture)
    first = publish(architecture, "--title", "Thumbnail architecture fixture")
    base = f"/v1/publications/{first['publication']}"
    revision = f"{base}/revisions/{first['revision']}"
    thumbnail = revision + "/thumbnail"
    deadline = time.monotonic() + 60
    while True:
        status, headers, image = get(services.server_port, thumbnail, owner.token)
        if status == 200:
            break
        assert problem((status, headers, image)) == (404, "thumbnail_unavailable")
        assert time.monotonic() < deadline, "thumbnail did not become ready"
        time.sleep(0.5)
    assert headers["content-type"] == "image/webp"
    assert headers["cache-control"] == "private, no-cache"
    assert len(image) <= 262144 and dimensions(image) == (1920, 1200)
    print(f"ok  thumbnail is a 1920x1200 WebP ({len(image)} bytes)")
    cached = get(services.server_port, thumbnail, owner.token, 'W/' + headers["etag"])
    assert cached[0] == 304 and cached[1]["etag"] == headers["etag"] and cached[2] == b""
    print("ok  304 for a matching If-None-Match")
    assert problem(get(services.server_port, thumbnail, stranger.token)) == problem(
        get(services.server_port, revision, stranger.token))
    print("ok  a stranger gets what the revision route gives")
    activity = request(services.server_port, "GET", base + "/activity?kind=view_granted", token=owner.token)
    assert not activity["edges"]
    print("ok  no view_granted activity")

    broken = directory / "endless.html"
    broken.write_text("<script>for(;;){}</script>")
    started = time.monotonic()
    second = publish(broken, "--publication", first["publication"])
    assert time.monotonic() - started < 10, "publish waited for the browser"
    broken_route = f"{base}/revisions/{second['revision']}/thumbnail"
    deadline = time.monotonic() + 40
    while True:
        value = run(["psql", services.database, "-At", "-c",
            f"SELECT coalesce(failure, '') FROM hanmoto.revision_thumbnails WHERE revision_id = '{second['revision']}'"])
        if value.strip():
            break
        assert time.monotonic() < deadline, "the worker did not finish the hostile capture"
        time.sleep(0.5)
    assert problem(get(services.server_port, broken_route, owner.token)) == (404, "thumbnail_unavailable")
    assert get(services.server_port, thumbnail, owner.token)[2] == image
    print("ok  a page that never yields has no thumbnail")
    request(services.server_port, "POST", revision + "/withdraw", token=owner.token,
            headers={"Idempotency-Key": str(uuid4())}, data={"reason": "Acceptance test"})
    assert get(services.server_port, thumbnail, owner.token)[0] == 404
    assert not (Path(filesystem) / "thumbnails" / first["publication"] / (first["revision"] + ".1920x1200.webp")).exists()
    print("ok  withdrawn: no thumbnail, no object")
    target = ROOT / ".dev/thumbnail-acceptance.webp"
    target.write_bytes(image)
    print(f"saved {target.relative_to(ROOT)}")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="hanmoto-thumbnail-") as directory, ExitStack() as stack:
        exercise(stack, Path(directory))
