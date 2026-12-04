"""Test-only HTTPS front end for real Shomei, Hanmoto and the isolated gateway."""

import base64
import hashlib
from html import escape
from http.client import HTTPConnection
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import itertools
import json
import secrets
import select
import socket
from socketserver import StreamRequestHandler, ThreadingTCPServer
import ssl
from threading import Thread
from urllib.parse import parse_qs, urlencode, urlsplit

from standalone_stack import run


class MemberFrontend:
    def __init__(self, stack, directory):
        self.persons = {}
        self.operations = {}
        self.issuer_sessions = {}
        self.token_outage = False
        self.policy_requests = None
        self.hold_callback = False
        self.lose_publish = False
        self.lose_share = False
        self.refresh_count = 0
        self.refresh_token = None
        self.observed_cookies = set()
        self.replica_requests = set()
        key, certificate = directory / "https-key.pem", directory / "https-cert.pem"
        run([
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=localhost",
            "-addext", "subjectAltName=DNS:localhost,DNS:app.hanmoto.test,DNS:guest.hanmoto.test,DNS:*.publication-content.test",
            "-keyout", str(key), "-out", str(certificate),
        ])
        public = run(["openssl", "x509", "-in", str(certificate), "-pubkey", "-noout"])
        self.fingerprint = base64.b64encode(hashlib.sha256(
            run(["openssl", "pkey", "-pubin", "-outform", "DER"], data=public)
        ).digest()).decode()
        self.certificate = certificate
        fixture = self

        class Proxy(BaseHTTPRequestHandler):
            def do_GET(self):
                fixture.handle(self)

            do_POST = do_PUT = do_DELETE = do_PATCH = do_HEAD = do_GET

            def log_message(self, *_):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Proxy)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(certificate, key)
        server.socket = tls.wrap_socket(server.socket, server_side=True)
        self.port = server.server_port
        self.issuer = f"https://localhost:{self.port}"
        self.viewer = f"https://app.hanmoto.test:{self.port}"
        self.guest = f"https://guest.hanmoto.test:{self.port}"
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stack.callback(server.server_close)
        stack.callback(server.shutdown)

    def browser_proxy(self, stack):
        """Resolve only this fixture's TLS hosts for browser engines without a DNS override."""
        port = self.port

        class Connect(StreamRequestHandler):
            def handle(self):
                request = self.rfile.readline(4096).split()
                if len(request) != 3 or request[0] != b"CONNECT":
                    return
                host, separator, requested_port = request[1].rpartition(b":")
                allowed = host in (b"localhost", b"app.hanmoto.test", b"guest.hanmoto.test") or host.endswith(b".publication-content.test")
                if not (allowed and separator and requested_port == str(port).encode()):
                    self.wfile.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
                    return
                while self.rfile.readline(4096) not in (b"\r\n", b""):
                    pass
                with socket.create_connection(("127.0.0.1", port), timeout=15) as target:
                    self.wfile.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                    streams = {self.connection: target, target: self.connection}
                    while ready := select.select(list(streams), [], [], 20)[0]:
                        for source in ready:
                            chunk = source.recv(65536)
                            if not chunk:
                                return
                            streams[source].sendall(chunk)

        class Proxy(ThreadingTCPServer):
            daemon_threads = True

            def handle_error(self, *_):
                pass

        server = Proxy(("127.0.0.1", 0), Connect)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stack.callback(server.server_close)
        stack.callback(server.shutdown)
        return f"http://127.0.0.1:{server.server_address[1]}"

    def configure(self, admin, shomei, app, gateway):
        self.shomei, self.app, self.gateway = shomei, app, gateway
        self.replicas = itertools.repeat(app)
        output = admin(
            "oauth-clients", "create", "--display-name", "Hanmoto fixture browser", "--type", "confidential",
            "--redirect-uri", self.viewer + "/auth/callback", "--scope", "openid",
        ).decode()
        entries = dict(line.split(":", 1) for line in output.splitlines() if ":" in line)
        self.client = (entries["client_id"].strip(), entries["client_secret"].split()[0])
        return {
            "HANMOTO_VIEWER_BASE": self.viewer,
            "HANMOTO_BROWSER_ENABLED": "true",
            "HANMOTO_BROWSER_CLIENT_ID": self.client[0],
            "HANMOTO_BROWSER_CLIENT_SECRET": self.client[1],
            "HANMOTO_BROWSER_SESSION_KEY": base64.b64encode(secrets.token_bytes(32)).decode(),
            "SSL_CERT_FILE": str(self.certificate),
            "SYSTEM_CERTIFICATE_PATH": str(self.certificate),
        }

    def register_native(self, admin, callback):
        output = admin(
            "oauth-clients", "create", "--display-name", "Hanmoto fixture CLI", "--type", "public",
            "--redirect-uri", callback, "--scope", "openid",
        ).decode()
        entries = dict(line.split(":", 1) for line in output.splitlines() if ":" in line)
        return entries["client_id"].strip()

    def use_replica(self, listener):
        self.replicas = itertools.cycle([self.app, listener])

    def handle(self, request):
        host = request.headers.get("Host", "").split(":")[0]
        path = urlsplit(request.path).path
        length = int(request.headers.get("Content-Length", "0"))
        body = request.rfile.read(length) if length else None
        if host != "app.hanmoto.test" and "__Host-hanmoto=" in request.headers.get("Cookie", ""):
            self.observed_cookies.add(host)
        if host == "localhost" and path.startswith("/internal/") and self.policy_requests is not None:
            self.policy_requests += 1
            self.forward(request, self.app, body)
        elif host == "localhost":
            self.issuer_request(request, path, body)
        elif host == "app.hanmoto.test" and path == "/_fixture/session" and request.command == "POST":
            self.session_control(request, (body or b"").decode())
        elif host == "app.hanmoto.test":
            listener = next(self.replicas) if path.startswith("/app/api/v1/") else self.app
            if path == "/app/api/v1/session":
                self.replica_requests.add(listener)
            self.forward(request, listener, body)
        elif host == "guest.hanmoto.test":
            self.forward(request, self.app, body)
        elif host.endswith(".publication-content.test"):
            self.forward(request, self.gateway, body)
        else:
            self.send(request, 404, b"")

    def session_control(self, request, command):
        if command in ("refresh", "expire"):
            field = "access_until" if command == "refresh" else "expires_at"
            run(["psql", self.database, "-v", "ON_ERROR_STOP=1", "-c",
                 f"UPDATE hanmoto.browser_sessions SET {field} = now() - interval '1 second'"])
        elif command == "lose-publish":
            self.lose_publish = True
        elif command == "lose-share":
            self.lose_share = True
        elif command == "hold-callback":
            self.hold_callback = True
        elif command == "outage":
            self.token_outage = True
        elif command == "recover":
            self.token_outage = False
        elif command.startswith("advance-current:") and hasattr(self, "advance_current"):
            self.advance_current(command.removeprefix("advance-current:"))
        elif command == "revoke":
            credentials = base64.b64encode(":".join(self.client).encode()).decode()
            connection = HTTPConnection("127.0.0.1", self.shomei, timeout=7)
            try:
                connection.request("POST", "/oauth/revoke", urlencode({
                    "token": self.refresh_token, "token_type_hint": "refresh_token",
                }), {"Authorization": "Basic " + credentials, "Content-Type": "application/x-www-form-urlencoded"})
                response = connection.getresponse()
                response.read()
                assert response.status == 200
            finally:
                connection.close()
        else:
            operation = self.operations.get(command)
            if operation:
                operation()
                self.send(request, 204, b"")
                return
            self.send(request, 400, b"Unknown fixture operation")
            return
        self.send(request, 204, b"")

    def issuer_request(self, request, path, body):
        if path == "/oauth/authorize":
            cookies = SimpleCookie(request.headers.get("Cookie", ""))
            binder = cookies.get("__Host-fixture-issuer")
            token = self.issuer_sessions.get(binder.value) if binder else None
            if token:
                self.forward(request, self.shomei, body, {"Authorization": "Bearer " + token}, authorize=True)
            else:
                self.send(request, 303, b"", [("Location", "/fixture/sign-in?" + urlencode({"return": request.path}))])
        elif path == "/fixture/sign-in":
            destination = parse_qs(urlsplit(request.path).query).get("return", [""])[0]
            if urlsplit(destination).path != "/oauth/authorize" or not destination.startswith("/oauth/authorize?"):
                self.send(request, 400, b"Invalid fixture destination")
                return
            if request.command == "POST":
                role = parse_qs((body or b"").decode()).get("person", [""])[0]
                if role not in self.persons:
                    self.send(request, 400, b"Unknown fixture person")
                    return
                binder = secrets.token_urlsafe(32)
                self.issuer_sessions[binder] = self.persons[role].token
                self.send(request, 303, b"", [
                    ("Location", destination),
                    ("Set-Cookie", f"__Host-fixture-issuer={binder}; Path=/; Secure; HttpOnly; SameSite=Lax"),
                ])
                return
            buttons = "".join(f'<button name="person" value="{escape(role)}">{escape(role)}</button>' for role in self.persons)
            html = f'<title>Fixture Labs sign-in</title><h1>Fixture Labs sign-in</h1><form method="post">{buttons}</form>'
            self.send(request, 200, html.encode(), [("Content-Type", "text/html; charset=utf-8")])
        elif path == "/oauth/token":
            if self.token_outage:
                self.send(request, 503, b"")
                return
            if parse_qs((body or b"").decode()).get("grant_type") == ["refresh_token"]:
                self.refresh_count += 1
            self.forward(request, self.shomei, body, capture_tokens=True)
        elif path == "/.well-known/openid-configuration":
            self.forward(request, self.shomei, body)
        else:
            self.send(request, 404, b"")

    def forward(self, request, listener, body, extra=None, *, capture_tokens=False, authorize=False):
        connection = HTTPConnection("127.0.0.1", listener, timeout=15)
        try:
            headers = {k: v for k, v in request.headers.items() if k.lower() not in ("connection", "transfer-encoding")}
            connection.request(request.command, request.path, body=body, headers={**headers, **(extra or {})})
            response = connection.getresponse()
            payload = response.read()
            route = urlsplit(request.path).path
            if self.lose_publish and route.startswith("/app/api/v1/") and route.endswith("/publish") and response.status == 200:
                self.lose_publish = False
                request.close_connection = True
                return
            if self.lose_share and request.command == "POST" and route.startswith("/app/api/v1/") and route.endswith("/shares") and response.status == 200:
                self.lose_share = False
                request.close_connection = True
                return
            if capture_tokens and response.status == 200:
                self.refresh_token = json.loads(payload)["refresh_token"]
            if authorize and self.hold_callback and response.getheader("Location", "").startswith(self.viewer + "/auth/callback?"):
                self.hold_callback = False
                html = f'<a href="{escape(response.getheader("Location"))}">Continue to Hanmoto</a>'
                self.send(request, 200, html.encode(), [("Content-Type", "text/html; charset=utf-8")])
                return
            headers = [(k, v) for k, v in response.getheaders()
                       if k.lower() not in ("content-length", "transfer-encoding", "connection", "date", "server")]
            self.send(request, response.status, payload, headers)
        finally:
            connection.close()

    def send(self, request, status, payload, headers=()):
        request.send_response(status)
        for name, value in headers:
            request.send_header(name, value)
        request.send_header("Content-Length", str(len(payload)))
        request.end_headers()
        if request.command != "HEAD":
            request.wfile.write(payload)
