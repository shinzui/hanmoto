"""Verify that the executable reports its build before reading configuration."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--expect-revision")
    args = parser.parse_args()
    cli = args.cli.resolve(strict=True)
    package = Path(__file__).resolve().parents[2] / "hanmoto-client/hanmoto-client.cabal"
    version = re.search(r"^version:\s*(\S+)", package.read_text(), re.MULTILINE)[1]
    prefix = f"hanmoto v{version}".encode()
    with tempfile.TemporaryDirectory() as temporary:
        home = Path(temporary)
        config = home / "invalid.yaml"
        config.write_text("servers: [")
        env = {key: value for key, value in os.environ.items() if not key.startswith("HANMOTO_")}
        env.update(HOME=temporary, XDG_CONFIG_HOME=temporary, HANMOTO_TOKEN_FILE=str(home / "missing-token"))

        def run(*arguments, cwd=home):
            return subprocess.run([cli, *arguments], cwd=cwd, env=env, capture_output=True, timeout=10)

        result = run("--config", str(config), "--version")
        assert (result.returncode, result.stderr) == (0, b""), result
        if args.expect_revision is not None:
            suffix = f" ({args.expect_revision})".encode() if args.expect_revision else b""
            assert result.stdout == prefix + suffix + b"\n", result
        else:
            assert re.fullmatch(re.escape(prefix) + rb"(?: \((?:[0-9a-f]{7}|dirty)\))?\n", result.stdout), result
        assert run("--config", str(home / "missing.yaml"), "--version").stdout == result.stdout
        repo = home / "workspace"
        repo.mkdir()
        subprocess.run(["git", "init", "-q", repo], env=env, check=True, timeout=10)
        subprocess.run(["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                        "-c", "commit.gpgsign=false", "-C", repo, "commit", "--allow-empty", "-qm", "fixture"],
                       env=env, check=True, timeout=10)
        elsewhere = run("--version", cwd=repo)
        assert (elsewhere.returncode, elsewhere.stdout, elsewhere.stderr) == (0, result.stdout, b""), elsewhere
        for arguments, flag in [(("--help",), b"--version"), (("publish", "--help"), b"--expected-current")]:
            help_result = run(*arguments)
            assert help_result.returncode == 0 and flag in help_result.stdout, help_result
        bad = run("--unknown-option", "DO-NOT-ECHO")
        assert bad.returncode == 2 and not bad.stdout and b"DO-NOT-ECHO" not in bad.stderr, bad
        print(result.stdout.decode(), end="")


if __name__ == "__main__":
    main()
