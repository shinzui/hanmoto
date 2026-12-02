#!/usr/bin/env python3
"""Verify real browser deliveries and real Kansoku metrics with disposable credentials."""

from collections import Counter
from contextlib import ExitStack, closing
from datetime import datetime, timedelta, timezone
from hashlib import sha256
from http.client import HTTPConnection, HTTPSConnection, HTTPException
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import secrets
from pathlib import Path
import ssl
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Lock, Thread
import time
from urllib.parse import urlencode, urlsplit
from uuid import uuid4

from member_stack import MemberFrontend
from standalone_stack import ROOT, boot, en_object, en_tuple, origin, request, run, start_stack, stop

POLICY_HEADERS = (
    "content-security-policy", "x-content-type-options", "referrer-policy",
    "cross-origin-opener-policy", "cross-origin-resource-policy", "permissions-policy",
)


class Kansoku:
    def __init__(self):
        inputs = {name: os.environ.pop(name, "") for name in (
            "KANSOKU_URL", "KANSOKU_WRITE_KEY", "KANSOKU_SERVICE_TOKEN", "KANSOKU_CA_FILE",
        )}
        for name in ("KANSOKU_URL", "KANSOKU_WRITE_KEY", "KANSOKU_SERVICE_TOKEN"):
            if not inputs[name]:
                raise RuntimeError(f"Set {name} for a disposable Kansoku account")
        self.url = urlsplit(inputs["KANSOKU_URL"])
        if self.url.scheme != "https" or not self.url.hostname or self.url.username is not None or any(
            (self.url.path, self.url.query, self.url.fragment)
        ):
            raise RuntimeError("KANSOKU_URL must be an HTTPS origin")
        self.write_key = inputs["KANSOKU_WRITE_KEY"]
        self.query_token = inputs["KANSOKU_SERVICE_TOKEN"]
        if not self.write_key.startswith("ksk_w_") or not self.query_token.startswith("ksk_s_"):
            raise RuntimeError("Use separate Kansoku write and service credentials")
        self.tls = ssl.create_default_context(cafile=inputs["KANSOKU_CA_FILE"] or None)

    def request(self, method, path, token, data=None):
        headers = {"Authorization": "Bearer " + token, "Accept": "application/json, application/problem+json"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        with closing(HTTPSConnection(self.url.hostname, self.url.port, context=self.tls, timeout=5)) as transport:
            transport.request(method, path, body=data, headers=headers)
            response = transport.getresponse()
            body = response.read(1_048_577)
            if len(body) > 1_048_576:
                raise RuntimeError("Kansoku fixture response exceeded the read bound")
            return response.status, response.getheader("Content-Type", "application/json"), body

    def points(self, host, day, dimension, token=None, publication=None):
        filters = ['source_service:eq:hanmoto', 'host:eq:' + host]
        if publication is not None:
            filters.append(json.dumps({"dimension": "prop:publication", "op": "eq", "value": publication}))
        query = urlencode([
            ("from", day.isoformat()), ("to", (datetime.now(timezone.utc).date() + timedelta(days=1)).isoformat()),
            *(("filter", selection) for selection in filters),
            ("groupBy", dimension), ("timeGrain", "day"),
        ])
        status, _, body = self.request("GET", "/metrics/page-views?" + query, token or self.query_token)
        if token is not None:
            assert status == 403, "the write key must have no metrics authority"
            return []
        assert status == 200, f"Kansoku metrics returned HTTP {status}"
        result = json.loads(body)
        assert result["metric"] == "page_views", "expected the canonical page-view metric"
        return result["points"]

    def counts(self, host, day, publications, token=None):
        totals = Counter()
        for point in self.points(host, day, "route", token=token):
            route = point["group"]["route"]
            parts = route.split("/")
            if len(parts) == 5 and parts[1] == "publications" and parts[2] in publications and parts[3] == "revisions":
                totals[route] += point["value"]
        return totals

    def publication_counts(self, host, day, publications):
        totals = Counter()
        for point in self.points(host, day, "prop:publication"):
            publication = point["group"]["prop:publication"]
            if publication in publications:
                totals[publication] += point["value"]
        return totals

    def revision_counts(self, host, day, publication):
        totals = Counter()
        for point in self.points(host, day, "prop:revision", publication=publication):
            totals[point["group"]["prop:revision"]] += point["value"]
        return totals


class CollectorProxy:
    """Forward real ingest and count attempts without recording tokens, URLs or bodies."""

    def __init__(self, stack, directory, frontend, provider):
        self.lock = Lock()
        self.posts = []
        self.blocked = False
        fixture = self

        class Proxy(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                if self.path != "/v1/events" or self.headers.get("Authorization") != "Bearer " + provider.write_key:
                    self.send_error(403)
                    return
                length = int(self.headers.get("Content-Length", "0"))
                if not 0 < length <= 4096:
                    self.send_error(413)
                    return
                event = self.rfile.read(length)
                document = json.loads(event)
                properties = document.get("properties", {})
                with fixture.lock:
                    fixture.posts.append((document.get("schemaVersion"), properties.get("publication"), properties.get("revision")))
                    blocked = fixture.blocked
                if blocked:
                    status, media, response = 503, "application/problem+json", b'{"retryable":true}'
                else:
                    try:
                        status, media, response = provider.request("POST", self.path, provider.write_key, event)
                    except (OSError, HTTPException, RuntimeError):
                        status, media, response = 503, "application/problem+json", b'{"retryable":true}'
                self.send_response(status)
                self.send_header("Content-Type", media)
                self.send_header("Content-Length", str(len(response)))
                self.end_headers()
                self.wfile.write(response)

        server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Proxy))
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(frontend.certificate, directory / "https-key.pem")
        server.socket = tls.wrap_socket(server.socket, server_side=True)
        self.url = f"https://localhost:{server.server_port}"
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stack.callback(thread.join)
        stack.callback(server.shutdown)

    def attempts(self):
        with self.lock:
            return len(self.posts)

    def recorded_views(self):
        with self.lock:
            return Counter(self.posts)

    def block(self):
        with self.lock:
            self.blocked = True


def wait_for(probe, predicate, deadline, description):
    end = time.monotonic() + deadline
    while time.monotonic() < end:
        value = probe()
        if predicate(value):
            return value
        time.sleep(.1)
    raise RuntimeError(f"Timed out waiting for {description}")


def entry_link(services, publication, revision, token):
    grant = request(
        services.server_port, "POST", f"/v1/publications/{publication}/revisions/{revision}/view-grant", token=token,
    )
    signed = urlsplit(grant["url"])
    headers = {"Host": signed.netloc}
    _, entry = request(services.gateway_port, "GET", signed.path, headers=headers, expected=303)
    return entry, headers


def read_entry(services, entry, headers):
    with closing(HTTPConnection("127.0.0.1", services.gateway_port, timeout=5)) as transport:
        transport.request("GET", entry, headers=headers)
        response = transport.getresponse()
        body = response.read()
        assert response.status == 200, f"entry response returned HTTP {response.status}"
        policy = {name: response.getheader(name) for name in POLICY_HEADERS}
        assert all(policy.values()), "entry response lost an isolation header"
        return body, policy


def storage_digest(directory):
    return {path.relative_to(directory): sha256(path.read_bytes()).digest()
            for path in directory.rglob("*") if path.is_file()}


def exercise(stack, directory, provider):
    frontend = MemberFrontend(stack, directory)
    proxy = CollectorProxy(stack, directory, frontend, provider)
    policy_token = secrets.token_urlsafe(32)
    frontend.policy_requests = 0
    services = start_stack(
        stack, directory, guest_browser_port=frontend.port, browser_fixture=frontend,
        extra_server_env={"HANMOTO_ANALYTICS_POLICY_TOKEN": policy_token},
    )
    owner = services.add_person("owner@analytics.example.test")
    reader = services.add_person("reader@analytics.example.test")
    frontend.persons["Reader"] = reader
    policy = en_object("publication_policy", "hanmoto")
    services.seed(en_tuple(policy, "member", "person", owner.subject),
                  en_tuple(policy, "creator", "person", owner.subject),
                  en_tuple(policy, "member", "person", reader.subject))

    source = directory / "artifact"
    source.mkdir()
    (source / "style.css").write_text("p { color: rgb(8, 60, 120); }")
    html = source / "index.html"

    def publish(text, *args):
        html.write_text('<link rel="stylesheet" href="style.css"><p>' + text + '</p>')
        return json.loads(run([os.environ["HANMOTO_CLI"], "publish", str(source), *args],
                              {"HANMOTO_ENDPOINT": origin(services.server_port), "HANMOTO_TOKEN": owner.token}))

    old = publish("Analytics earlier revision", "--title", "Analytics fixture")
    publication = old["publication"]
    current = publish("Analytics current revision", "--publication", publication)
    other = publish("Analytics separate artifact", "--title", "Analytics separate fixture")
    for target in (publication, other["publication"]):
        request(services.server_port, "PUT", f"/v1/publications/{target}/roles", token=owner.token,
                headers={"Idempotency-Key": str(uuid4())},
                data={"principal": reader.subject, "role": "Viewer", "present": True})
    request(services.server_port, "PUT", f"/v1/publications/{publication}/labels/pinned", token=owner.token,
            headers={"Idempotency-Key": str(uuid4())}, data={"revision": old["revision"]})
    share = request(services.server_port, "POST", f"/v1/publications/{publication}/shares", token=owner.token,
                    headers={"Idempotency-Key": str(uuid4())}, data={"audience": "External", "followCurrent": True})

    detail_path = f"/v1/publications/{publication}"
    secure_policy_path = f"/internal/publications/{publication}/analytics"
    with closing(HTTPSConnection("localhost", frontend.port, context=ssl.create_default_context(cafile=frontend.certificate))) as management:
        for token, expected in ((None, 401), (provider.write_key, 401), (policy_token, 200)):
            authorization = {"Authorization": "Bearer " + token} if token else {}
            management.request("GET", secure_policy_path, headers=authorization)
            response = management.getresponse()
            assert response.status == expected and response.getheader("Cache-Control") == "no-store"
            response.read()

    def set_preference(enabled):
        body = {"analyticsEnabled": enabled}
        assert request(services.server_port, "PUT", detail_path + "/analytics", token=owner.token,
                       headers={"Idempotency-Key": str(uuid4())}, data=body) == body
        assert request(services.server_port, "GET", detail_path, token=owner.token)["analyticsEnabled"] is enabled

    def preference_rows():
        return run(["psql", services.database, "-XAt", "-v", "ON_ERROR_STOP=1", "-c", """
            SELECT enabled, changed_at, enabled_confirmed_at
            FROM hanmoto.publication_analytics
            WHERE publication_id = '""" + publication + """'
        """])

    store = directory / "objects"
    snapshot = storage_digest(store)
    start_day = datetime.now(timezone.utc).date()
    host = urlsplit(frontend.viewer).hostname
    publications = {publication, other["publication"]}
    fetch_counts = lambda: provider.counts(host, start_day, publications)
    provider.counts(host, start_day, publications, token=provider.write_key)
    assert not fetch_counts(), "fresh fixture routes must start with zero views"
    entry, headers = entry_link(services, publication, current["revision"], reader.token)
    baseline, policy_headers = read_entry(services, entry, headers)
    assert b"Analytics current revision" in baseline
    lookups = frontend.policy_requests
    set_preference(False)
    assert read_entry(services, entry, headers) == (baseline, policy_headers)
    set_preference(True)
    assert read_entry(services, entry, headers) == (baseline, policy_headers)
    assert proxy.attempts() == 0 and frontend.policy_requests == lookups

    def restart(previous, settings):
        stop(previous)
        return boot(stack, "HANMOTO_GATEWAY", services.gateway_port, {**services.gateway_env, **settings})

    enabled = restart(services.gateway, {
        "HANMOTO_KANSOKU_URL": proxy.url, "HANMOTO_KANSOKU_WRITE_KEY": provider.write_key,
        "HANMOTO_KANSOKU_VIEWER_ORIGIN": frontend.viewer,
        "HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN": frontend.issuer, "HANMOTO_ANALYTICS_POLICY_TOKEN": policy_token,
        "SSL_CERT_FILE": str(frontend.certificate), "SYSTEM_CERTIFICATE_PATH": str(frontend.certificate),
    })
    entry, headers = entry_link(services, publication, current["revision"], reader.token)
    request(services.gateway_port, "GET", entry.rsplit("/", 1)[0] + "/style.css", headers=headers)
    request(services.gateway_port, "HEAD", entry, headers=headers)
    request(services.gateway_port, "GET", entry, headers={"Host": "unrelated.publication-content.test"}, expected=403)
    request(services.server_port, "POST", f"/v1/publications/{publication}/revisions/{old['revision']}/view-grant",
            token=reader.token)
    time.sleep(.3)
    assert proxy.attempts() == 0, "excluded requests reached the collector"

    def browser(**phase):
        result = subprocess.run(
            ["node", str(ROOT / "tests/acceptance/artifact-analytics-browser.mjs")],
            capture_output=True, text=True, timeout=80,
            input=json.dumps({
                "viewer": frontend.viewer, "guest": frontend.guest, "issuer": frontend.issuer,
                "fingerprint": frontend.fingerprint, "publication": publication, "pinned": old["revision"],
                "other": other["publication"], "share": share["url"], "baselineHash": sha256(baseline).hexdigest(),
                "policyHeaders": policy_headers, **phase,
            }),
        )
        if result.returncode:
            raise AssertionError(result.stderr.strip() or "artifact analytics browser failed")
        assert not frontend.observed_cookies, "member credentials reached a foreign origin"
        return json.loads(result.stdout)

    issued = browser()

    def route(row):
        return f"/publications/{row['publication']}/revisions/{row['revision']}"

    expected = Counter({route(current): 2, route(old): 1, route(other): 1})
    counts = wait_for(fetch_counts, lambda counts: counts == expected, 30, "the three pinned revision groups")
    totals = Counter()
    for path, count in counts.items():
        totals[path.split("/")[2]] += count
    assert totals == {publication: 3, other["publication"]: 1}
    assert proxy.attempts() == 4, "expected one successful post per qualifying browser delivery"

    property_counts = lambda: provider.publication_counts(host, start_day, publications)
    assert property_counts() == totals
    baseline_other = provider.revision_counts(host, start_day, other["publication"])
    assert baseline_other == {other["revision"]: 1}
    assert provider.revision_counts(host, start_day, publication) == {current["revision"]: 2, old["revision"]: 1}
    expected_posts = Counter({
        (2, publication, current["revision"]): 2, (2, publication, old["revision"]): 1,
        (2, other["publication"], other["revision"]): 1,
    })
    assert proxy.recorded_views() == expected_posts

    set_preference(False)
    before_suppressed = frontend.policy_requests
    browser(issued=issued)
    wait_for(proxy.attempts, lambda count: count >= 5, 5, "the enabled publication after both suppressed reads")
    assert frontend.policy_requests == before_suppressed + 3
    expected_posts[(2, other["publication"], other["revision"])] += 1
    assert proxy.recorded_views() == expected_posts, "an opted-out read reached the collector"
    wait_for(property_counts, lambda counts: counts == {publication: 3, other["publication"]: 2},
             30, "only the enabled publication's positive delta")
    assert provider.revision_counts(host, start_day, other["publication"]) == {other["revision"]: 2}

    set_preference(True)
    cutoff = preference_rows()
    assert cutoff.startswith(b"t|") and cutoff.strip().split(b"|")[2]
    set_preference(True)
    assert preference_rows() == cutoff, "a no-op reset the publication cutoff"
    assert read_entry(services, entry, headers) == (baseline, policy_headers)
    expected[route(current)] += 1
    expected[route(other)] += 1
    wait_for(fetch_counts, lambda counts: counts == expected, 30, "the re-enabled view and all revision routes")
    assert property_counts() == {publication: 4, other["publication"]: 2}
    expected_posts[(2, publication, current["revision"])] += 1
    assert proxy.recorded_views() == expected_posts

    proxy.block()
    assert read_entry(services, entry, headers) == (baseline, policy_headers), "collector outage changed the response"
    wait_for(proxy.attempts, lambda count: count > 6, 5, "a rejected collector attempt")
    restart(enabled, {})
    attempts = proxy.attempts()
    lookups = frontend.policy_requests
    assert read_entry(services, entry, headers) == (baseline, policy_headers), "disabled gateway changed the response"
    time.sleep(1)
    assert proxy.attempts() == attempts and frontend.policy_requests == lookups, "disabled gateway attempted export"
    assert fetch_counts() == expected, "outage or disabled reads changed the metrics"
    assert storage_digest(store) == snapshot, "the analytics switch changed stored publication files"

    # Model a process stopping after the enable transaction committed and before confirmation.
    stop(services.server)
    run(["psql", services.database, "-X", "-v", "ON_ERROR_STOP=1", "-c", """
        UPDATE hanmoto.publication_analytics SET enabled_confirmed_at = NULL
        WHERE enabled
    """])
    pending = preference_rows().strip().split(b"|")
    assert len(pending) == 3 and pending[2] == b"", "expected an unconfirmed enable"
    boot(stack, "HANMOTO_SERVER", services.server_port, services.server_env)
    recovered = wait_for(preference_rows, lambda row: row and not row.strip().endswith(b"|"),
                         35, "recovery of the committed enable").strip().split(b"|")
    assert recovered[:2] == pending[:2] and recovered[2], "recovery replaced the transition"

    request(services.server_port, "DELETE", detail_path, token=owner.token, headers={"Idempotency-Key": str(uuid4())})
    assert not preference_rows(), "erasure retained the analytics preference"
    private_activity = run(["psql", services.database, "-XAt", "-v", "ON_ERROR_STOP=1", "-c",
                            "SELECT count(*) FROM hanmoto.publication_activity WHERE kind = 'analytics_changed'"])
    assert private_activity.strip() == b"0", "erasure retained analytics activity"
    print("Kansoku publication groups 4 and 2, revision filters, and route counts 3, 1 and 2 verified.")
    print("Previously issued member and guest grants served full content without posting while opted out.")
    print("Collector outage and disabled export preserved reads. Pending enable recovered and erasure cleared private data.")


if __name__ == "__main__":
    try:
        provider = Kansoku()
        for name in ("HANMOTO_KANSOKU_URL", "HANMOTO_KANSOKU_WRITE_KEY", "HANMOTO_KANSOKU_VIEWER_ORIGIN",
                     "HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN", "HANMOTO_ANALYTICS_POLICY_TOKEN"):
            os.environ.pop(name, None)
        for name in ("SHOMEI_SERVER", "SHOMEI_ADMIN", "EN_SERVER", "EN_MIGRATE", "HANMOTO_PLAYWRIGHT_MODULE"):
            if not os.environ.get(name) or not Path(os.environ[name]).is_file():
                raise RuntimeError(f"Set {name} to the fixture executable or module")
        with TemporaryDirectory(prefix="hanmoto-analytics-", dir="/tmp") as root, ExitStack() as stack:
            exercise(stack, Path(root), provider)
    except (AssertionError, RuntimeError) as error:
        sys.exit(str(error))
    except (OSError, ValueError, HTTPException) as error:
        sys.exit(f"Artifact analytics fixture failed ({type(error).__name__})")
