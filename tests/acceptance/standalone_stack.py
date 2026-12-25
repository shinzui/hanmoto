"""Disposable Hanmoto, Shomei, En and PostgreSQL fixture."""

import base64
from dataclasses import dataclass
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import socket
import subprocess
import time
from typing import Callable
import urllib.parse

ROOT = Path(__file__).resolve().parents[2]
SCOPE = "hanmoto:publish"


def run(command, environment=None, data=None):
    inherited = dict(os.environ)
    if str(command[0]) == inherited.get("HANMOTO_CLI"):
        # The fixture uses this name for the server binary, while the CLI uses it
        # for the selected profile. Explicit test settings still take precedence.
        inherited.pop("HANMOTO_SERVER", None)
    result = subprocess.run(
        command, env={**inherited, **(environment or {})}, input=data,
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
        acceptable = expected if isinstance(expected, tuple) else (expected,)
        if response.status not in acceptable:
            code = ""
            if "json" in (response.getheader("Content-Type") or ""):
                code = json.loads(content).get("code", "")
            route = re.sub(r"/(?:~g|s)/[^/\s]+", "/[secret]", path)
            raise AssertionError(f"{method} {route}: expected {expected}, got {response.status} {code}")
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


@dataclass
class PersonFixture:
    token: str
    subject: str
    refresh_token: str


@dataclass
class StandaloneStack:
    server_port: int
    gateway_port: int
    en_port: int
    shomei_port: int
    en_key: str
    database: str
    server_env: dict
    introspector: tuple
    admin: Callable
    server: subprocess.Popen
    en: subprocess.Popen
    shomei: subprocess.Popen
    gateway: subprocess.Popen
    gateway_env: dict

    def add_person(self, email):
        password = secrets.token_urlsafe(28)
        self.admin("users", "create", "--email", email, "--email-verified", data=(password + "\n").encode())
        login = request(self.shomei_port, "POST", "/v1/auth/login", data={"loginId": email, "password": password})
        token = login["token"]["accessToken"]
        claims = oracle(self.shomei_port, self.introspector, "introspect", {"token": token})
        assert claims["session_kind"] == "interactive"
        return PersonFixture(token, claims["sub"], login["token"]["refreshToken"])

    def seed(self, *tuples):
        return request(self.en_port, "POST", "/v1/relationships", token=self.en_key, data={"tuples": tuples})


def start_stack(
    stack, directory, *, extra_server_env=None, guest_browser_port=None, browser_fixture=None, previous=False,
    schema_path=ROOT / "config/publication.en",
):
    database = directory / "pg"
    run(["initdb", "-D", str(database), "-U", "hanmoto_test", "-A", "trust", "--no-locale", "-E", "UTF8"])
    run(["pg_ctl", "-D", str(database), "-l", str(directory / "postgres.log"), "-o",
         f"-c listen_addresses='' -k '{directory}'", "-w", "start"])
    stack.callback(run, ["pg_ctl", "-D", str(database), "-m", "fast", "-w", "stop"])
    socket_settings = f"host={directory} user=hanmoto_test"
    for name in ("hanmoto", "en", "shomei"):
        run(["createdb", "-h", str(directory), "-U", "hanmoto_test", name])

    connection = {name: socket_settings + " dbname=" + name for name in ("hanmoto", "en", "shomei")}
    migrate_name = "HANMOTO_PREVIOUS_MIGRATE" if previous else "HANMOTO_MIGRATE"
    run([os.environ[migrate_name], "up"], {"DATABASE_URL": connection["hanmoto"]})
    run([os.environ["EN_MIGRATE"], "up"], {"DATABASE_URL": connection["en"]})
    shomei_port, en_port, server_port, gateway_port = (port() for _ in range(4))
    issuer = browser_fixture.issuer if browser_fixture else origin(shomei_port)
    audience = "hanmoto-test"
    suffix = "" if guest_browser_port is None else f":{guest_browser_port}"
    content_domain = "publication-content.test" + suffix
    share_origin = "https://guest.hanmoto.test" + suffix
    shomei_env = {
        "DATABASE_URL": connection["shomei"], "PG_CONNECTION_STRING": connection["shomei"],
        "SHOMEI_BIND_HOST": "127.0.0.1", "SHOMEI_PORT": str(shomei_port),
        "SHOMEI_ISSUER": issuer, "SHOMEI_AUDIENCE": audience,
        "SHOMEI_TOKEN_TRANSPORT": "bearer", "SHOMEI_OIDC_ENABLED": "true",
        "SHOMEI_KEY_ENCRYPTION_KEY": base64.b64encode(secrets.token_bytes(32)).decode(),
    }
    if browser_fixture:
        shomei_env["SHOMEI_PUBLIC_BASE_URL"] = issuer
    shomei = boot(stack, "SHOMEI_SERVER", shomei_port, shomei_env)

    def admin(*args, data=None):
        return run([os.environ["SHOMEI_ADMIN"], *args], shomei_env, data)

    introspector = service_account(admin, "Hanmoto introspection")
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
        "EN_SCHEMA_PATH": str(schema_path), "EN_API_KEYS_READ_WRITE": "hanmoto:" + en_key,
    })
    server_env = {
        "DATABASE_URL": connection["hanmoto"], "HTTP_HOST": "127.0.0.1", "HTTP_PORT": str(server_port),
        "HANMOTO_MANAGEMENT_ENABLED": "true", "HANMOTO_SHOMEI_URL": origin(shomei_port),
        "HANMOTO_SHOMEI_CLIENT_ID": introspector[0], "HANMOTO_SHOMEI_CLIENT_SECRET": introspector[1],
        "HANMOTO_SHOMEI_ISSUER": issuer, "HANMOTO_SHOMEI_AUDIENCE": audience, "HANMOTO_SHOMEI_AGENT_SCOPE": SCOPE,
        "HANMOTO_EN_URL": origin(en_port), "HANMOTO_EN_KEY": en_key,
        "HANMOTO_STORAGE_BACKEND": "filesystem", "HANMOTO_STORAGE_ROOT": str(storage),
        "HANMOTO_VIEWER_BASE": origin(server_port), "HANMOTO_CONTENT_DOMAIN": content_domain,
        "HANMOTO_VIEW_SIGNING_KEY_ID": "fixture", "HANMOTO_VIEW_SIGNING_KEY_FILE": str(seed),
        "HANMOTO_SHARE_BASE": share_origin, **(extra_server_env or {}),
    }
    if browser_fixture:
        server_env.update(browser_fixture.configure(admin, shomei_port, server_port, gateway_port))
    server_name = "HANMOTO_PREVIOUS_SERVER" if previous else "HANMOTO_SERVER"
    server = boot(stack, server_name, server_port, server_env)
    gateway_env = {
        "HANMOTO_GATEWAY_PORT": str(gateway_port), "HANMOTO_GATEWAY_FS_ROOT": str(storage),
        "HANMOTO_CONTENT_DOMAIN": content_domain, "HANMOTO_SHELL_ORIGINS": (browser_fixture.viewer if browser_fixture else "https://app.hanmoto.test") + "," + share_origin,
        "HANMOTO_VIEW_VERIFY_KEYS_FILE": str(verifiers),
    }
    gateway = boot(stack, "HANMOTO_GATEWAY", gateway_port, gateway_env)
    return StandaloneStack(server_port, gateway_port, en_port, shomei_port, en_key,
                           connection["hanmoto"], server_env, introspector, admin, server, en, shomei, gateway, gateway_env)
