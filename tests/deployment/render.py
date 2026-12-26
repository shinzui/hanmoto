#!/usr/bin/env python3
"""Render nagare/Config.hs and check it against the Hanmoto executables.

The check needs no Nagare context. It evaluates the typed Application with
nagarectl, asserts the trust boundaries between the workloads, then
gives each executable the settings the declaration sets plus the variables
Nagare injects for the bound bucket, key set and database, and asks it to
validate that configuration.

Environment:
  NAGARECTL        nagarectl 0.29.0 or later (default: nagarectl on PATH)
  HANMOTO_SERVER   hanmoto-server executable
  HANMOTO_GATEWAY  hanmoto-gateway executable
  HANMOTO_RENDERER hanmoto-renderer executable
"""

import base64
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
NAGARECTL = os.environ.get("NAGARECTL", "nagarectl")

PLANNING = {
    "NAGARE_CONTENT_DOMAINS": "content.example.net",
    "HANMOTO_NAGARE_IMAGE": "registry.example.org/hanmoto",
    "HANMOTO_NAGARE_TAG": "v1",
    "HANMOTO_NAGARE_VIEWER_HOST": "hanmoto.example.org",
    "HANMOTO_NAGARE_SHARE_HOST": "hanmoto-share.example.org",
    "HANMOTO_NAGARE_SHOMEI_URL": "https://shomei.example.org",
    "HANMOTO_NAGARE_EN_URL": "https://en.example.org",
}

# What a cloud context injects for the bindings. See
# mori://shinzui/nagare/okf/user-documentation/concepts/DOC-48 (object storage) and
# mori://shinzui/nagare/okf/user-documentation/concepts/DOC-47 (signing keys).
BUCKET = {
    "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND": "gcs",
    "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME": "project-context-hanmoto-publications",
    "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_ENDPOINT": "https://storage.googleapis.com",
    "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_CREDENTIALS": "/var/run/nagare/identity/credentials.json",
    "GOOGLE_APPLICATION_CREDENTIALS": "/var/run/nagare/identity/credentials.json",
}
KEYSET = {"NAGARE_KEYSET_HANMOTO_VIEW_GRANTS_DIR": "/var/run/nagare/keysets/hanmoto-view-grants"}
KANSOKU_PLANNING = {
    "HANMOTO_NAGARE_KANSOKU_URL": "https://analytics.example.org",
    "HANMOTO_NAGARE_KANSOKU_SECRET": "hanmoto-analytics-ingest",
    "HANMOTO_NAGARE_ANALYTICS_POLICY_SECRET": "hanmoto-analytics-policy",
}
WRITE_KEY = "HANMOTO_KANSOKU_WRITE_KEY"
POLICY_TOKEN = "HANMOTO_ANALYTICS_POLICY_TOKEN"


def fail(message):
    print(f"deployment render: {message}", file=sys.stderr)
    sys.exit(1)


MEIBO_PLANNING = {
    "HANMOTO_NAGARE_MEIBO_URL": "http://meibo.personal.svc.cluster.local",
    "HANMOTO_NAGARE_MEIBO_CLIENT_ID": "meibo-reader",
    "HANMOTO_NAGARE_MEIBO_ORGANIZATION": "org_pilot",
    "HANMOTO_NAGARE_MEIBO_DATASTORE": "datastore-pilot",
    "HANMOTO_NAGARE_MEIBO_AGENTS": "all",
}
RENDERER_SECRET = "HANMOTO_NAGARE_RENDERER_SECRET"
LEGACY_MEIBO_AGENTS = "HANMOTO_NAGARE_MEIBO_PILOT_AGENTS"
MORI_URL = "HANMOTO_NAGARE_MORI_URL"


def nagarectl(*arguments, options=None, expect_ok=True):
    ambient = {name: value for name, value in os.environ.items()
               if name not in KANSOKU_PLANNING and name not in MEIBO_PLANNING and name not in (LEGACY_MEIBO_AGENTS, RENDERER_SECRET, MORI_URL)}
    environment = {**ambient, **PLANNING, "HANMOTO_NAGARE_BROWSER_CLIENT_ID": "", **(options or {})}
    result = subprocess.run([NAGARECTL, *arguments], cwd=ROOT, env=environment, capture_output=True, text=True)
    if (result.returncode == 0) != expect_ok:
        fail(f"nagarectl {' '.join(arguments)} exited {result.returncode}\n{result.stderr}")
    return json.loads(result.stdout) if expect_ok else result.stderr


def literals(workload, references=("DATABASE_URL",)):
    for entry in workload["env"]:
        if entry["varName"] in references:
            continue
        if entry["kind"] != "Literal":
            fail(f"{workload['name']} sets {entry['varName']} from {entry['kind']}; only literals are declared")
    return {entry["varName"]: entry["value"] for entry in workload["env"] if entry["kind"] == "Literal"}


def check_config(executable_variable, environment, expect_ok=True):
    executable = os.environ.get(executable_variable)
    if not executable:
        fail(f"set {executable_variable}")
    result = subprocess.run([executable, "--check-config"], env=environment, capture_output=True, text=True)
    if (result.returncode == 0) != expect_ok:
        fail(f"{executable_variable} --check-config exited {result.returncode}\n{result.stdout}{result.stderr}")
    return result


def check_renderer(disabled, api_environment):
    assert [workload["name"] for workload in disabled["workers"]] == ["hanmoto-gateway"]
    assert all(not item["varName"].startswith("HANMOTO_RENDERER_") for item in disabled["service"]["env"])
    args = "app", "render", "--file", "nagare/Config.hs"
    rendered = nagarectl(*args, options={RENDERER_SECRET: "hanmoto-renderer-token"})
    enabled = json.loads(rendered["config"])
    gateway, renderer = enabled["workers"]
    assert gateway == disabled["workers"][0]
    assert renderer["name"] == "hanmoto-renderer"
    assert renderer["image"] == gateway["image"]
    assert renderer["managedEnv"] == "None"
    assert renderer["buckets"] == gateway["buckets"]
    assert renderer["http"] == {"port": 8082}
    assert renderer["readiness"]["path"] == "/health/ready"
    assert renderer["cpuLimit"] == "1" and renderer["memoryLimit"] == "1Gi"
    assert renderer["build"] == gateway["build"]
    assert not renderer.get("keySets") and not renderer.get("databases") and not renderer.get("appDatabases")
    token = "HANMOTO_RENDERER_TOKEN"
    reader = {"kind": "SecretRef", "secretName": "hanmoto-renderer-token", "varName": token, "scopes": ["Runtime"]}
    assert [item for item in renderer["env"] if item["kind"] != "Literal"] == [reader]
    assert [item for item in enabled["service"]["env"] if item["varName"] == token] == [reader]
    renderer_environment = literals(renderer, (token,))
    assert renderer_environment == {"HANMOTO_RENDERER_PORT": "8082"}
    credentials = {token: base64.urlsafe_b64encode(bytes(32)).decode().rstrip("=")}
    check_config("HANMOTO_RENDERER", {**BUCKET, **renderer_environment, **credentials})
    api_settings = literals(enabled["service"], ("DATABASE_URL", token))
    assert api_settings["HANMOTO_RENDERER_URL"] == "http://hanmoto-renderer:8082"
    check_config("HANMOTO_SERVER", {**api_environment, **api_settings, **credentials})
    check_config("HANMOTO_SERVER", {**api_environment, **api_settings}, expect_ok=False)


def check_meibo(disabled, api_environment):
    """Meibo owners are optional: unset, nothing renders. Set, they add literals to the
    API only, and need the client secret."""
    args = "app", "render", "--file", "nagare/Config.hs"
    for workload in [disabled["service"], *disabled["workers"], *disabled["tasks"]]:
        assert all(not entry["varName"].startswith("HANMOTO_MEIBO_") for entry in workload["env"])
    enabled = json.loads(nagarectl(*args, options=MEIBO_PLANNING)["config"])
    assert enabled["workers"] == disabled["workers"] and enabled["tasks"] == disabled["tasks"]
    settings = literals(enabled["service"])
    assert settings == {
        **literals(disabled["service"]),
        "HANMOTO_MEIBO_OWNERS_ENABLED": "true",
        **{name.replace("HANMOTO_NAGARE_", "HANMOTO_"): value for name, value in MEIBO_PLANNING.items()},
    }
    assert "HANMOTO_MEIBO_CLIENT_SECRET" not in settings
    for name, value in MEIBO_PLANNING.items():
        assert "leave them all unset" in nagarectl(*args, options={name: value}, expect_ok=False)
    # The deprecated list spelling still renders as before, and conflicts with the new one.
    legacy = {name: value for name, value in MEIBO_PLANNING.items() if name != "HANMOTO_NAGARE_MEIBO_AGENTS"}
    legacy[LEGACY_MEIBO_AGENTS] = "user_01agent"
    legacy_settings = literals(json.loads(nagarectl(*args, options=legacy)["config"])["service"])
    assert legacy_settings["HANMOTO_MEIBO_PILOT_AGENTS"] == "user_01agent" and "HANMOTO_MEIBO_AGENTS" not in legacy_settings
    assert "not both" in nagarectl(*args, options={**MEIBO_PLANNING, LEGACY_MEIBO_AGENTS: "user_01agent"}, expect_ok=False)
    candidate = {**api_environment, **settings}
    check_config("HANMOTO_SERVER", candidate, expect_ok=False)
    check_config("HANMOTO_SERVER", {**candidate, "HANMOTO_MEIBO_CLIENT_SECRET": "fixture"})
    check_config("HANMOTO_SERVER", {**candidate, "HANMOTO_MEIBO_CLIENT_SECRET": "fixture", "HANMOTO_MEIBO_AGENTS": " , "}, expect_ok=False)
    pinned = {**candidate, "HANMOTO_MEIBO_CLIENT_SECRET": "fixture", "HANMOTO_MEIBO_AGENTS": "user_01a, user_01b"}
    check_config("HANMOTO_SERVER", pinned)
    del pinned["HANMOTO_MEIBO_AGENTS"]
    check_config("HANMOTO_SERVER", {**pinned, "HANMOTO_MEIBO_PILOT_AGENTS": "user_01agent"})
    check_config("HANMOTO_SERVER", pinned, expect_ok=False)
    check_config("HANMOTO_SERVER", {**pinned, "HANMOTO_MEIBO_AGENTS": "all", "HANMOTO_MEIBO_PILOT_AGENTS": "user_01agent"}, expect_ok=False)


def check_mori(disabled, api_environment):
    """The Mori registry is optional: unset, nothing renders. Set, only the API service gains
    its URL. The bearer comes from the managed secret store and is never declared."""
    for workload in [disabled["service"], *disabled["workers"], *disabled["tasks"]]:
        assert all(not entry["varName"].startswith("HANMOTO_MORI_") for entry in workload["env"])
    rendered = nagarectl("app", "render", "--file", "nagare/Config.hs", options={MORI_URL: "https://mori.example.org"})
    enabled = json.loads(rendered["config"])
    assert {**enabled, "service": None} == {**disabled, "service": None}
    without_env = lambda service: {key: value for key, value in service.items() if key != "env"}
    assert without_env(enabled["service"]) == without_env(disabled["service"])
    settings = literals(enabled["service"])
    assert settings == {**literals(disabled["service"]), "HANMOTO_MORI_URL": "https://mori.example.org"}
    assert "HANMOTO_MORI_TOKEN" not in rendered["config"]
    check_config("HANMOTO_SERVER", {**api_environment, **settings, "HANMOTO_MORI_TOKEN": "fixture"})


def check_analytics(disabled, gateway_environment, api_environment):
    args = "app", "render", "--file", "nagare/Config.hs"
    for workload in [disabled["service"], *disabled["workers"], *disabled["tasks"]]:
        assert all(not entry["varName"].startswith(("HANMOTO_KANSOKU_", "HANMOTO_ANALYTICS_")) for entry in workload["env"])

    enabled = json.loads(nagarectl(*args, options=KANSOKU_PLANNING)["config"])
    reader = {"kind": "SecretRef", "secretName": "hanmoto-analytics-policy", "varName": POLICY_TOKEN, "scopes": ["Runtime"]}
    service = enabled["service"]
    assert {**service, "env": [entry for entry in service["env"] if entry != reader]} == disabled["service"]
    assert enabled["tasks"] == disabled["tasks"]
    assert [entry for entry in service["env"] if entry["varName"] == POLICY_TOKEN] == [reader]
    (gateway,), (previous,) = enabled["workers"], disabled["workers"]
    assert {key: value for key, value in gateway.items() if key != "env"} == {
        key: value for key, value in previous.items() if key != "env"
    }
    assert [entry for entry in gateway["env"] if entry["kind"] != "Literal"] == [
        reader,
        {"kind": "SecretRef", "secretName": "hanmoto-analytics-ingest", "varName": WRITE_KEY, "scopes": ["Runtime"]}
    ]
    settings = literals(gateway, references=(WRITE_KEY, POLICY_TOKEN))
    assert settings == {
        **literals(previous),
        "HANMOTO_KANSOKU_URL": "https://analytics.example.org",
        "HANMOTO_KANSOKU_VIEWER_ORIGIN": "https://hanmoto.example.org",
        "HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN": "https://hanmoto.example.org",
    }
    for name, value in KANSOKU_PLANNING.items():
        assert "leave them unset" in nagarectl(*args, options={name: value}, expect_ok=False)
    assert "dedicated Secret name" in nagarectl(
        *args, options={**KANSOKU_PLANNING, "HANMOTO_NAGARE_KANSOKU_SECRET": "nagare-secret-hanmoto-runtime"}, expect_ok=False,
    )
    malformed = nagarectl(
        *args, options={**KANSOKU_PLANNING, "HANMOTO_NAGARE_KANSOKU_URL": "https://fixtureDoNotEcho@example.org"}, expect_ok=False,
    )
    assert "collector HTTPS origin" in malformed and "fixtureDoNotEcho" not in malformed

    for secret in ("hanmoto-analytics-ingest", "hanmoto-pg-runtime"):
        assert "dedicated Secret name" in nagarectl(
            *args, options={**KANSOKU_PLANNING, "HANMOTO_NAGARE_ANALYTICS_POLICY_SECRET": secret}, expect_ok=False,
        )
    policy_value = base64.urlsafe_b64encode(bytes(32)).decode().rstrip("=")
    check_config("HANMOTO_SERVER", {**api_environment, POLICY_TOKEN: policy_value})
    rejected = check_config("HANMOTO_SERVER", {**api_environment, POLICY_TOKEN: "fixtureDoNotEcho"}, expect_ok=False)
    assert "fixtureDoNotEcho" not in rejected.stdout + rejected.stderr
    configured = {**gateway_environment, **settings, POLICY_TOKEN: policy_value}
    check_config("HANMOTO_GATEWAY", configured, expect_ok=False)
    check_config("HANMOTO_GATEWAY", {**configured, WRITE_KEY: "ksk_w_fixtureTest"})
    for override in [
        {WRITE_KEY: "ksk_s_fixtureDoNotEcho"},
        {WRITE_KEY: "ksk_w_fixture", POLICY_TOKEN: "fixtureDoNotEcho"},
        {WRITE_KEY: "ksk_w_fixture", "HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN": "https://fixtureDoNotEcho@example.org"},
        {WRITE_KEY: "ksk_w_fixtureDoNotEcho", "HANMOTO_KANSOKU_URL": "https://fixtureDoNotEcho@example.org"},
        {WRITE_KEY: "ksk_w_fixtureDoNotEcho", "HANMOTO_KANSOKU_VIEWER_ORIGIN": "https://hanmoto.example.org/path"},
    ]:
        result = check_config("HANMOTO_GATEWAY", {**configured, **override}, expect_ok=False)
        assert "fixtureDoNotEcho" not in result.stdout + result.stderr


def main():
    summary = nagarectl("app", "check", "--file", "nagare/Config.hs")
    expected = {"kind": "application", "name": "hanmoto", "service": True, "workers": 1, "tasks": 1, "databases": 0, "brokers": 0}
    for key, value in expected.items():
        if summary.get(key) != value:
            fail(f"application summary {key} is {summary.get(key)!r}, expected {value!r}")

    rendered = nagarectl("app", "render", "--file", "nagare/Config.hs")
    application = json.loads(rendered["config"])
    service, (gateway,), (migrate,) = application["service"], application["workers"], application["tasks"]

    # The API writes and signs. It is the only workload with the application's secrets.
    assert service["buckets"] == [{"name": "hanmoto-publications"}], service["buckets"]
    assert service["keySets"] == [{"name": "hanmoto-view-grants", "use": "sign"}], service["keySets"]
    # An application's service cannot bind an app database. It reads the runtime
    # user's URL from that database's runtime Secret and never the migration one.
    database = [e for e in service["env"] if e["varName"] == "DATABASE_URL"]
    assert len(database) == 1 and database[0]["kind"] != "Literal", database
    assert "hanmoto-pg-runtime" in json.dumps(database[0]) and "migration" not in json.dumps(service), database
    assert service.get("appDatabases", []) == [], service.get("appDatabases")
    assert [d["domain"] for d in service["domains"]] == ["hanmoto.example.org", "hanmoto-share.example.org"]
    assert service["scaleMin"] >= 1 and service["probes"]["readiness"]["path"] == "/health/ready"
    assert service["serviceAccount"] is None, "a cloud bucket workload runs as the platform's account"

    # The gateway reads and verifies. It has no database, no secrets and no private key.
    assert gateway["command"] == ["hanmoto-gateway"], gateway["command"]
    assert gateway["buckets"] == [{"name": "hanmoto-publications"}], gateway["buckets"]
    assert gateway["keySets"] == [{"name": "hanmoto-view-grants", "use": "verify"}], gateway["keySets"]
    assert gateway["databases"] == [] and gateway.get("appDatabases", []) == []
    assert gateway["managedEnv"] == "None" and gateway["serviceAccount"] is None
    assert gateway["http"] == {"content": {"domain": "content.example.net", "fixedHosts": []}, "port": 8081}
    assert gateway["readiness"] is not None, "a content route needs a readiness probe"

    # Migrations run only at release, with the migration credential and nothing else.
    assert migrate["trigger"] == "release-only" and migrate["command"] == ["hanmoto-migrate"] and migrate["args"] == ["up"]
    assert migrate["appDatabases"] == [{"name": "hanmoto-pg"}] and migrate["managedEnv"] == "None"
    assert migrate["image"] is None and migrate["app"] == "hanmoto"

    # Neither secret is declared: both come from the application's managed secret store.
    api_settings = literals(service)
    planning_origins = os.environ.get("HANMOTO_NAGARE_UI_ORIGINS", "").strip()
    browser_setting = "HANMOTO_MANAGEMENT_ALLOWED_ORIGINS"
    if planning_origins:
        assert api_settings[browser_setting] == planning_origins
    else:
        assert browser_setting not in api_settings
    assert browser_setting not in literals(gateway) and browser_setting not in literals(migrate)

    browser_secrets = ("HANMOTO_BROWSER_CLIENT_SECRET", "HANMOTO_BROWSER_SESSION_KEY")
    for secret in ("HANMOTO_SHOMEI_CLIENT_SECRET", "HANMOTO_EN_KEY", "DATABASE_URL", *browser_secrets):
        assert secret not in api_settings, f"{secret} must not be a literal"

    api_environment = {
        **api_settings,
        **BUCKET,
        **KEYSET,
        "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_SERVICE_ACCOUNT": "nagare-wl-hanmoto@project.iam.gserviceaccount.com",
        "DATABASE_URL": "postgresql://hanmoto_pg_runtime@shared-pg/hanmoto",
        "HANMOTO_SHOMEI_CLIENT_SECRET": "fixture",
        "HANMOTO_EN_KEY": "fixture",
    }
    check_config("HANMOTO_SERVER", api_environment)
    assert "HANMOTO_BROWSER_ENABLED" not in api_settings
    browser_render = nagarectl(
        "app", "render", "--file", "nagare/Config.hs",
        options={"HANMOTO_NAGARE_BROWSER_CLIENT_ID": "browser-client"},
    )
    browser_app = json.loads(browser_render["config"])
    browser_api = literals(browser_app["service"])
    assert browser_api["HANMOTO_BROWSER_ENABLED"] == "true"
    assert browser_api["HANMOTO_BROWSER_CLIENT_ID"] == "browser-client"
    assert not any(secret in browser_api for secret in browser_secrets)
    for workload in browser_app["workers"] + browser_app["tasks"]:
        assert not any(name.startswith("HANMOTO_BROWSER_") for name in literals(workload))
        assert workload["managedEnv"] == "None"
    candidate = {**api_environment, **browser_api}
    check_config("HANMOTO_SERVER", candidate, expect_ok=False)
    candidate.update({
        "HANMOTO_BROWSER_CLIENT_SECRET": "browser-secret",
        "HANMOTO_BROWSER_SESSION_KEY": base64.b64encode(bytes(32)).decode(),
    })
    check_config("HANMOTO_SERVER", candidate)
    check_config("HANMOTO_SERVER", {**candidate, "HANMOTO_BROWSER_SESSION_KEY": "short"}, expect_ok=False)
    # The API refuses to start without the account that signs uploads.
    unsigned = {k: v for k, v in api_environment.items() if k != "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_SERVICE_ACCOUNT"}
    check_config("HANMOTO_SERVER", unsigned, expect_ok=False)
    # A local context binds the packaged S3 store, which Hanmoto does not speak.
    check_config("HANMOTO_SERVER", {**api_environment, "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND": "s3"}, expect_ok=False)

    gateway_environment = {**literals(gateway), **BUCKET, **KEYSET}
    check_config("HANMOTO_GATEWAY", gateway_environment)
    check_config("HANMOTO_GATEWAY", {**gateway_environment, "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND": "s3"}, expect_ok=False)
    check_analytics(application, gateway_environment, api_environment)
    check_meibo(application, api_environment)
    check_renderer(application, api_environment)
    check_mori(application, api_environment)

    print(f"deployment render: ok (nagare {rendered['nagareVersion']}, config {rendered['configDigest'][:12]})")


if __name__ == "__main__":
    main()
