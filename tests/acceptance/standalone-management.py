"""Exercise the packaged Hanmoto binaries with real Shomei, En, and PostgreSQL."""

import base64
import contextlib
import http.client
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time
import urllib.parse


ROOT = Path(__file__).resolve().parents[2]
SCOPE = "hanmoto:publish"


def run(command, environment=None, data=None):
    result = subprocess.run(
        command, env={**os.environ, **(environment or {})}, input=data,
        capture_output=True, timeout=45, check=False,
    )
    if result.returncode:
        raise RuntimeError(f"{Path(command[0]).name} exited {result.returncode}")
    return result.stdout


def port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def request(listener, method, path, *, expected=200, token=None, headers=None, data=None):
    headers = dict(headers or {})
    if token is not None:
        headers["Authorization"] = "Bearer " + token
    if isinstance(data, dict):
        headers["Content-Type"] = "application/json"
        data = json.dumps(data)
    connection = http.client.HTTPConnection("127.0.0.1", listener, timeout=7)
    try:
        connection.request(method, path, body=data, headers=headers)
        response = connection.getresponse()
        content = response.read()
        if response.status != expected:
            code = ""
            if "json" in (response.getheader("Content-Type") or ""):
                code = json.loads(content).get("code", "")
            raise AssertionError(f"{method} {path.split('/~g/')[0]}: expected {expected}, got {response.status} {code}")
        if "json" in (response.getheader("Content-Type") or ""):
            return json.loads(content)
        return content, response.getheader("Location")
    finally:
        connection.close()


def boot(stack, name, listener, environment):
    process = subprocess.Popen(
        [os.environ[name]], env={**os.environ, **environment},
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    stack.callback(stop, process)
    for _ in range(100):
        try:
            if name == "HANMOTO_GATEWAY":
                with socket.create_connection(("127.0.0.1", listener), timeout=1):
                    pass
            else:
                request(listener, "GET", "/health/ready")
            return process
        except (OSError, AssertionError):
            if process.poll() is not None:
                break
            time.sleep(0.1)
    raise RuntimeError(f"{name} failed to become ready")


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def oracle(listener, client, route, fields):
    identifier, secret = client
    basic = base64.b64encode(f"{identifier}:{secret}".encode()).decode()
    return request(
        listener, "POST", "/oauth/" + route,
        headers={"Authorization": "Basic " + basic, "Content-Type": "application/x-www-form-urlencoded"},
        data=urllib.parse.urlencode(fields),
    )


def service_account(admin, name, *scopes):
    args = [argument for value in scopes for argument in ("--scope", value)]
    output = admin("service-accounts", "create", "--display-name", name, *args).decode()
    entries = dict(line.split(":", 1) for line in output.splitlines() if ":" in line)
    return entries["client_id"].strip(), entries["client_secret"].split()[0]


def en_object(kind, identifier):
    return {"objectType": kind, "objectId": identifier}


def en_tuple(target, relation, kind, identifier):
    return {"object": target, "relation": relation, "subject": {"kind": "id", **en_object(kind, identifier)}}


def origin(listener):
    return f"http://127.0.0.1:{listener}"


def exercise(stack, directory):
    database = directory / "pg"
    run(["initdb", "-D", str(database), "-U", "hanmoto_test", "-A", "trust", "--no-locale", "-E", "UTF8"])
    run(["pg_ctl", "-D", str(database), "-l", str(directory / "postgres.log"), "-o",
         f"-c listen_addresses='' -k '{directory}'", "-w", "start"])
    stack.callback(run, ["pg_ctl", "-D", str(database), "-m", "fast", "-w", "stop"])
    socket_settings = f"host={directory} user=hanmoto_test"
    for name in ("hanmoto", "en", "shomei"):
        run(["createdb", "-h", str(directory), "-U", "hanmoto_test", name])

    connection = {name: socket_settings + " dbname=" + name for name in ("hanmoto", "en", "shomei")}
    run([os.environ["HANMOTO_MIGRATE"], "up"], {"DATABASE_URL": connection["hanmoto"]})
    run([os.environ["EN_MIGRATE"], "up"], {"DATABASE_URL": connection["en"]})
    shomei_port, en_port, server_port, gateway_port = (port() for _ in range(4))
    issuer, audience = origin(shomei_port), "hanmoto-test"
    shomei_env = {
        "DATABASE_URL": connection["shomei"], "PG_CONNECTION_STRING": connection["shomei"],
        "SHOMEI_BIND_HOST": "127.0.0.1",
        "SHOMEI_PORT": str(shomei_port), "SHOMEI_ISSUER": issuer, "SHOMEI_AUDIENCE": audience,
        "SHOMEI_TOKEN_TRANSPORT": "bearer", "SHOMEI_OIDC_ENABLED": "true",
        "SHOMEI_KEY_ENCRYPTION_KEY": base64.b64encode(secrets.token_bytes(32)).decode(),
    }
    shomei = boot(stack, "SHOMEI_SERVER", shomei_port, shomei_env)

    def admin(*args, data=None):
        return run([os.environ["SHOMEI_ADMIN"], *args], shomei_env, data)

    password = secrets.token_urlsafe(28)
    email = "standalone-reader@example.test"
    admin("users", "create", "--email", email, "--email-verified", data=(password + "\n").encode())
    login = request(shomei_port, "POST", "/v1/auth/login", data={"loginId": email, "password": password})
    person_token = login["token"]["accessToken"]
    introspector = service_account(admin, "Hanmoto introspection")
    agent_client = service_account(admin, "Publication agent", SCOPE, "fixture:other", "token-exchange:subject")
    machine = oracle(shomei_port, agent_client, "token", {"grant_type": "client_credentials", "scope": SCOPE})["access_token"]
    wrong_scope = oracle(shomei_port, agent_client, "token", {"grant_type": "client_credentials", "scope": "fixture:other"})["access_token"]
    delegated = oracle(shomei_port, agent_client, "token", {
        "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
        "subject_token": person_token, "subject_token_type": "urn:ietf:params:oauth:token-type:access_token",
        "scope": SCOPE,
    })["access_token"]

    def evidence(token):
        return oracle(shomei_port, introspector, "introspect", {"token": token})

    person, agent, delegation = map(evidence, (person_token, machine, delegated))
    assert [record["session_kind"] for record in (person, agent, delegation)] == ["interactive", "machine", "delegated"]

    storage = directory / "objects"
    storage.mkdir()
    seed = directory / "signer"
    seed.write_bytes(secrets.token_bytes(32))
    seed.chmod(0o600)
    der = bytes.fromhex("302e020100300506032b657004220420") + seed.read_bytes()
    public = run(["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"], data=der)[-32:]
    verifiers = directory / "verifiers.json"
    verifiers.write_text(json.dumps([["fixture", base64.urlsafe_b64encode(public).rstrip(b"=").decode()]]))
    en_key = secrets.token_hex(24)
    en = boot(stack, "EN_SERVER", en_port, {
        "EN_DATABASE_URL": connection["en"], "EN_PORT": str(en_port),
        "EN_SCHEMA_PATH": str(ROOT / "config/publication.en"), "EN_API_KEYS_READ_WRITE": "hanmoto:" + en_key,
    })
    policy = en_object("publication_policy", "hanmoto")
    agent_id = "agent:" + agent["sub"]
    request(en_port, "POST", "/v1/relationships", token=en_key, data={"tuples": [
        en_tuple(policy, "member", "person", person["sub"]), en_tuple(policy, "member", "agent", agent_id),
        en_tuple(policy, "creator", "person", person["sub"]), en_tuple(policy, "creator", "agent", agent_id),
        en_tuple(en_object("agent", agent_id), "responsible_person", "person", person["sub"]),
    ]})
    server_env = {
        "DATABASE_URL": connection["hanmoto"], "HTTP_PORT": str(server_port),
        "HANMOTO_MANAGEMENT_ENABLED": "true", "HANMOTO_SHOMEI_URL": origin(shomei_port),
        "HANMOTO_SHOMEI_CLIENT_ID": introspector[0], "HANMOTO_SHOMEI_CLIENT_SECRET": introspector[1],
        "HANMOTO_SHOMEI_ISSUER": issuer, "HANMOTO_SHOMEI_AUDIENCE": audience, "HANMOTO_SHOMEI_AGENT_SCOPE": SCOPE,
        "HANMOTO_EN_URL": origin(en_port), "HANMOTO_EN_KEY": en_key,
        "HANMOTO_STORAGE_ROOT": str(storage), "HANMOTO_VIEWER_BASE": origin(server_port),
        "HANMOTO_CONTENT_DOMAIN": "content.hanmoto.test",
        "HANMOTO_VIEW_SIGNING_KEY_ID": "fixture", "HANMOTO_VIEW_SIGNING_KEY_FILE": str(seed),
    }
    server = boot(stack, "HANMOTO_SERVER", server_port, server_env)
    boot(stack, "HANMOTO_GATEWAY", gateway_port, {
        "HANMOTO_GATEWAY_PORT": str(gateway_port), "HANMOTO_GATEWAY_FS_ROOT": str(storage),
        "HANMOTO_CONTENT_DOMAIN": "content.hanmoto.test", "HANMOTO_SHELL_ORIGINS": "https://app.hanmoto.test",
        "HANMOTO_VIEW_VERIFY_KEYS_FILE": str(verifiers),
    })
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
    assert len(request(server_port, "GET", "/v1/publications", token=person_token)["items"]) == 3
    assert len(request(server_port, "GET", "/v1/publications", token=machine)["items"]) == 2
    request(server_port, "GET", reports[0], token=machine, expected=403)
    request(server_port, "GET", reports[1], token=wrong_scope, expected=401)
    request(server_port, "GET", reports[1], token=login["token"]["refreshToken"], expected=401)
    audit = run(["psql", connection["hanmoto"], "-Atc",
                 "SELECT agent_user_id, represented_user_id FROM hanmoto.delegated_sessions"]).decode().strip()
    assert audit == agent["sub"] + "|" + person["sub"]
    oracle(shomei_port, agent_client, "revoke", {"token": machine})
    request(server_port, "GET", reports[1], token=machine, expected=401)
    stop(server)
    server = boot(stack, "HANMOTO_SERVER", server_port, {**server_env, "HANMOTO_SHOMEI_AUDIENCE": "wrong-audience"})
    request(server_port, "GET", reports[0], token=person_token, expected=401)
    stop(server)
    boot(stack, "HANMOTO_SERVER", server_port, server_env)
    stop(en)
    request(server_port, "GET", reports[0], token=person_token, expected=503)
    stop(shomei)
    request(server_port, "GET", reports[0], token=person_token, expected=503)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="hanmoto-management-", dir="/tmp") as work:
        with contextlib.ExitStack() as resources:
            exercise(resources, Path(work))
    print("Standalone management, delegation, authorization, and signed reads passed.")
