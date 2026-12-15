"""Check offline guides, argument handling and terminal-aware wrapping."""

import errno
import fcntl
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import sys
import termios
from tempfile import TemporaryDirectory
from time import monotonic


def terminal_output(cli, args, home, env, columns):
    master, slave = pty.openpty()
    try:
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 25, columns, 0, 0))
        with subprocess.Popen(
            [cli, *args], cwd=home, env=env, stdin=subprocess.DEVNULL, stdout=slave, stderr=subprocess.PIPE
        ) as child:
            os.close(slave)
            slave = None
            output = bytearray()
            deadline = monotonic() + 10
            try:
                while select.select([master], [], [], max(0, deadline - monotonic()))[0]:
                    try:
                        chunk = os.read(master, 8192)
                    except OSError as error:
                        if error.errno != errno.EIO:
                            raise
                        break
                    if not chunk:
                        break
                    output.extend(chunk)
                _, stderr = child.communicate(timeout=max(0, deadline - monotonic()))
            except BaseException:
                child.kill()
                raise
            assert (child.returncode, stderr) == (0, b""), (child.returncode, stderr)
        return bytes(output).replace(b"\r\n", b"\n")
    finally:
        os.close(master)
        if slave is not None:
            os.close(slave)


def check(cli, home):
    topics = Path(__file__).resolve().parents[2] / "hanmoto-client" / "help"
    env = {key: value for key, value in os.environ.items() if not key.startswith("HANMOTO_")}
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_DATA_HOME=str(home), XDG_STATE_HOME=str(home))
    config = home / "hanmoto" / "config.yaml"
    config.parent.mkdir()
    config.write_text("servers: [SENTINEL_CONFIG\n")
    token = home / "token"
    token.write_text("SENTINEL_TOKEN")
    env["HANMOTO_TOKEN_FILE"] = str(token)

    def snapshot():
        return {path: path.read_bytes() if path.is_file() else None for path in home.rglob("*")}

    before = snapshot()

    def run(*args, code=0):
        result = subprocess.run(
            [cli, *args], cwd=home, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=10
        )
        assert result.returncode == code, result
        assert not (result.stdout if code else result.stderr), result
        assert b"SENTINEL" not in result.stdout + result.stderr, result
        return result.stderr if code else result.stdout

    index = run("help")
    assert index.startswith(b"HELP TOPICS\n") and b"hanmoto help TOPIC" in index, index
    assert index == run("help", "--list")
    assert run("--config", str(home / "missing.yaml"), "help") == index
    usage = run("help", "--help")
    names = [line.split()[0].decode() for line in index.splitlines() if line.startswith(b"  ")]
    assert sorted(names) == sorted(path.stem for path in topics.glob("*.md")), names
    for name in names:
        source = (topics / f"{name}.md").read_bytes()
        assert run("help", name) == source == run("help", name.upper())
        assert usage.split().count(name.encode()) + usage.split().count(name.encode() + b",") == 1, usage
    assert b"Read offline help topics" in run("--help")
    assert b"--expected-current" in run("current", "set", "--help")
    assert b"--follow-current" in run("share", "create", "--help")
    run(code=2)
    unknown = run("help", "SENTINEL_TOPIC", code=2)
    assert all(name.encode() in unknown for name in names), unknown
    for args in [
        ("config", "extra"), ("--list", "config"), ("config", "--width", "0"),
        ("config", "--width", "-5"), ("config", "--width", "bad"),
        ("config", "--width", "18446744073709551617"),
    ]:
        run("help", *args, code=2)
    run("--config", str(home / "missing.yaml"), "--check-config", "help", "config", code=3)

    plain = run("help", "publish")
    narrow = run("help", "publish", "--width", "60")
    capped = run("help", "publish", "--width", "140")
    wide = run("help", "publish", "--width", "200")
    assert len({plain, narrow, capped, wide}) == 4
    assert narrow.startswith(b"PUBLISH HTML\n\n")
    assert narrow.split() == plain.split()
    assert b"hanmoto.publications.json" in run("help", "publish", "--width", "8").split()
    assert [line for line in narrow.splitlines() if line.startswith(b"  ")] == [
        line for line in plain.splitlines() if line.startswith(b"  ")
    ]
    assert all(len(line) <= 60 for line in narrow.splitlines() if not line.startswith(b"  "))
    assert terminal_output(cli, ["help", "publish"], home, env, 60) == narrow
    assert terminal_output(cli, ["help", "publish"], home, env, 200) == capped
    assert terminal_output(cli, ["help", "publish", "--width", "200"], home, env, 60) == wide
    assert terminal_output(cli, ["help", "publish"], home, env, 0) == plain
    assert snapshot() == before, "Help changed local state"


if __name__ == "__main__":
    with TemporaryDirectory() as temporary:
        check(Path(sys.argv[1]).resolve(strict=True), Path(temporary))
