"""Check offline assistant context and interactive launches with fake providers."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(cli, home):
    env = {key: value for key, value in os.environ.items() if not key.startswith("HANMOTO_")}
    bin_dir = home / "bin"
    bin_dir.mkdir()
    quiet = home / "outside"
    quiet.mkdir()
    env.update(
        HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_DATA_HOME=str(home),
        XDG_STATE_HOME=str(home), PATH=str(bin_dir),
        PROVIDER_MARKER="present", TERM="dumb",
    )
    git = Path(shutil.which("git")).resolve()
    no_config = home / "MISSING_CONFIG_SENTINEL"
    personal = home / "hanmoto" / "config.yaml"
    record = home / "provider.json"
    env["PROVIDER_RECORD"] = str(record)
    assist = ("agent", "assist")

    def run(*args, cwd=quiet, extra=None, code=0):
        result = subprocess.run(
            [cli, *args], cwd=cwd, env=env | (extra or {}),
            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=15,
        )
        assert result.returncode == code, result
        assert not (result.stdout if code else result.stderr), result
        assert "SENTINEL" not in result.stdout + result.stderr, result
        return result.stderr if code else result.stdout

    def check_topics(preview):
        index = run("help")
        entries = (line.strip().split("  ", 1) for line in index.splitlines() if line.startswith("  "))
        assert [f"- `hanmoto help {name}` ({description})" for name, description in entries] == [
            line for line in preview.splitlines() if line.startswith("- `hanmoto help ")
        ], preview

    def snapshot(root):
        return {
            file.relative_to(root): file.readlink() if file.is_symlink() else file.read_bytes() if file.is_file() else None
            for file in root.rglob("*")
        }

    assert "assist" in run("agent", "--help")
    usage = run(*assist, "--help")
    assert all(word in usage for word in ("--debug", "--provider", "--model", "--effort", "QUESTION")), usage
    run("agent", code=2)
    run(*assist, "one", "SENTINEL_EXTRA", code=2)
    preview = run(*assist, "--debug", "SENTINEL_QUESTION")
    assert preview.startswith("# Hanmoto publishing assistant\n") and preview.endswith("\n")
    assert not preview.endswith("\n\n")
    assert "No server profile is selected." in preview and "Git worktree unavailable" in preview
    assert run(*assist, "--provider", "codex", "--debug") == preview
    assert "A direct endpoint was supplied." in run("--endpoint", "https://endpoint-sentinel.example", *assist, "--debug")
    assert "Could not load" in run("--config", no_config, *assist, "--debug", code=3)
    check_topics(preview)

    repo = home / "WORKSPACE_SENTINEL"
    git_env = env | {"PATH": str(git.parent)}
    subprocess.run([git, "init", "-q", repo], env=git_env, check=True, timeout=10)
    subdir = repo / "nested"
    subdir.mkdir()
    (bin_dir / "git").symlink_to(git)
    assert "No hanmoto.publications.json file was found." in run(*assist, "--debug", cwd=subdir)

    personal.parent.mkdir()
    personal.write_text(
        "server: PROFILE_SENTINEL\nservers:\n"
        "  - name: PROFILE_SENTINEL\n    endpoint: https://ENDPOINT_SENTINEL.example\n"
    )
    token_file = home / "TOKEN_PATH_SENTINEL"
    token_file.write_text("TOKEN_CONTENT_SENTINEL")
    env.update(HANMOTO_TOKEN="TOKEN_ENV_SENTINEL", HANMOTO_TOKEN_FILE=str(token_file),
               HANMOTO_UNDECLARED="OTHER_ENV_SENTINEL")
    (repo / "hanmoto.publications.json").write_text("MAPPING_SENTINEL")
    state = repo / ".git/hanmoto"
    state.mkdir()
    (state / "pending.json").write_text("PENDING_SENTINEL")
    before = snapshot(repo)
    with_mapping = run(*assist, "--debug", cwd=subdir)
    assert "hanmoto.publications.json file is present" in with_mapping
    assert "selected server matches a configured profile" in with_mapping
    assert "does not match a configured profile" in run("--server", "UNKNOWN_SENTINEL", *assist, "--debug", cwd=subdir)
    for args in [
        ("--provider", "PROVIDER_SENTINEL"), ("--effort", "EFFORT_SENTINEL"),
        ("--model", " "), ("--model=-MODEL_SENTINEL",), ("--model", "MODEL_SENTINEL\nb"),
    ]:
        run(*assist, "--debug", *args, code=4)
    broken = home / "broken.yaml"
    broken.write_text("agent: [BROKEN_SENTINEL\n")
    run("--config", broken, *assist, "--debug", code=3)
    broken.write_text("agent: {assist: {effort: INVALID_SENTINEL}}\n")
    run("--config", broken, *assist, "--debug", code=4)
    run(*assist, "--debug", extra={"HANMOTO_AGENT_ASSIST_MODEL": "-ENV_MODEL_SENTINEL"}, code=4)
    assert snapshot(repo) == before and set(state.iterdir()) == {state / "pending.json"}
    assert not record.exists()
    assert "installed and on PATH" in run(*assist, "--provider", "codex", code=1)

    # Use absolute interpreters and a PATH containing these fixtures only.
    for provider in ("claude", "codex"):
        fake = bin_dir / provider
        fake.write_text(rf"""#!{sys.executable}
import json
import os
from pathlib import Path
import sys

with open(os.environ["PROVIDER_RECORD"], "a") as record:
    json.dump({{
        "provider": Path(sys.argv[0]).name,
        "argv": sys.argv[1:],
        "cwd": os.getcwd(),
        "environment": {{key: os.environ.get(key) for key in ("PATH", "HOME", "TERM", "PROVIDER_MARKER")}},
        "hanmotoKeys": sorted(key for key in os.environ if key.startswith("HANMOTO_")),
    }}, record)
    record.write("\n")
sys.exit(int(os.environ.get("PROVIDER_EXIT", "0")))
""")
        fake.chmod(0o755)

    def launch(*args, provider, context, question, model=None, effort=None, extra=None, code=0):
        before_launch = snapshot(home)
        run(*args, cwd=subdir, extra=(extra or {}) | {"PROVIDER_EXIT": str(code)}, code=code)
        captured, = map(json.loads, record.read_text().splitlines())
        record.unlink()
        assert snapshot(home) == before_launch
        assert captured["provider"] == provider, captured
        assert Path(captured["cwd"]) == subdir.resolve(), captured
        assert not captured["hanmotoKeys"], captured
        assert captured["environment"]["PATH"].split(os.pathsep)[0] == str(bin_dir), captured
        for key in ("HOME", "TERM", "PROVIDER_MARKER"):
            assert captured["environment"][key] == env[key], captured
        assert "SENTINEL" not in json.dumps(captured["argv"]).replace(str(subdir.resolve()), ""), captured

        expected = ["--model", model] if model else []
        context = context.removesuffix("\n")  # The preview's final newline terminates stdout.
        if provider == "claude":
            if effort:
                expected += ["--effort", effort]
            expected += ["--system-prompt", context, "--", question]
        else:
            if effort:
                expected += ["-c", f"model_reasoning_effort={effort}"]
            expected += ["--cd", str(subdir.resolve()), "--sandbox", "read-only",
                         "--ask-for-approval", "on-request", "--",
                         f"System instructions:\n{context}\n\nUser request:\n{question}"]
        assert captured["argv"] == expected, (captured["argv"], expected)

    launch(*assist, provider="claude", context=with_mapping, question="What would you like to do with Hanmoto?")
    question = "-Can I publish? $(touch unexpected) ; & 'quotes'"
    launch(*assist, "--provider", "claude", "--model", "claude-fixture", "--effort", "minimal", "--", question,
           provider="claude", context=with_mapping, question=question, model="claude-fixture", effort="low", code=17)
    launch(*assist, "--provider", "codex", "--", question,
           provider="codex", context=with_mapping, question=question, code=17)
    assert not (subdir / "unexpected").exists()
    assert run(*assist, "--debug", "--", question, cwd=subdir) == with_mapping
    assert not record.exists()

    def preferences(file, provider, model, effort):
        with file.open("a") as settings:
            settings.write(f"agent:\n  assist:\n    provider: {provider}\n    model: {model}\n    effort: {effort}\n")

    preferences(personal, "codex", "personal-model", "medium")
    launch(*assist, "--", question, provider="codex", context=with_mapping, question=question,
           model="personal-model", effort="medium")
    later = home / "later.yaml"
    preferences(later, "claude", "file-model", "low")
    launch("--config", later, *assist, "--", question, provider="claude", context=with_mapping,
           question=question, model="file-model", effort="low")
    ambient = {
        "HANMOTO_AGENT_ASSIST_PROVIDER": "codex",
        "HANMOTO_AGENT_ASSIST_MODEL": "env-model",
        "HANMOTO_AGENT_ASSIST_EFFORT": "xhigh",
    }
    launch("--config", later, *assist, "--", question, provider="codex", context=with_mapping,
           question=question, model="env-model", effort="xhigh", extra=ambient)
    root_options = (
        "--config", later, "--set", "agent.assist.provider=claude",
        "--set", "agent.assist.model=root-model", "--set", "agent.assist.effort=high",
    )
    launch(*root_options, *assist, "--", question, provider="claude", context=with_mapping,
           question=question, model="root-model", effort="high", extra=ambient)
    launch(*root_options, *assist, "--provider", "codex", "--model", "named-model", "--effort", "max", "--", question,
           provider="codex", context=with_mapping, question=question, model="named-model", effort="max", extra=ambient)

    # Diagnostics use the management target invariant and never launch a provider.
    run("--server", "UNKNOWN_SENTINEL", "--check-config", *assist, "--debug", code=4)
    assert run("--check-config", *assist, "--debug") == "configuration valid\n"
    ready = home / "ready.yaml"
    ready.write_text("server: example\nservers: [{name: example, endpoint: https://docs.example.org}]\n")
    diagnostics = (
        "--config", ready, "--endpoint", "https://docs.example.org", "--explain-config-json",
    )
    explained = run(*diagnostics, *assist, "--provider", "codex", "--model", "diagnostic-model")
    for source in ("agent.assist.model", "diagnostic-model", "command-line.occurrence", "--model"):
        assert source in explained, explained
    run(*diagnostics, *assist, "--model=-MODEL_SENTINEL", code=4)
    assert not record.exists()
    assert snapshot(repo) == before and set(state.iterdir()) == {state / "pending.json"}

    (bin_dir / "claude").rename(bin_dir / "disabled-claude")
    assert "Could not start claude" in run(*assist, "--provider", "claude", code=1)
    assert not record.exists(), "An alternate provider started after the failure"
    failed = bin_dir / "claude"
    failed.write_text("#!/missing/interpreter/SENTINEL\n")
    failed.chmod(0o755)
    assert "Could not start claude" in run(*assist, "--provider", "claude", code=1)
    assert not record.exists()


if __name__ == "__main__":
    with TemporaryDirectory() as temporary:
        check(Path(sys.argv[1]).resolve(strict=True), Path(temporary))
