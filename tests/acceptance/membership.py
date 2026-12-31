#!/usr/bin/env python3
"""Enroll people and check deployment access with the CLI on real disposable deployments."""

from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from uuid import uuid4

from standalone_stack import ROOT, en_object, en_tuple, origin, request, start_stack

POLICY = en_object("publication_policy", "hanmoto")
READERS = "team:readers"
NO_ACCESS = {"access": False, "direct": False, "viaTeam": False}
DIRECT = {"access": True, "direct": True, "viaTeam": False}
VIA_TEAM = {"access": True, "direct": False, "viaTeam": True}


def previous_schema(directory):
    """The publication schema from before enrollment authority and team access."""
    schema = (ROOT / "config/publication.en").read_text()
    old = re.sub(r"(?m)^  (relation enroller|permission (direct_access|team_access|can_enroll))\b.*\n", "", schema)
    old = re.sub(r"(?m)^  permission can_access = .*$", "  permission can_access = member | team", old)
    for name in ("enroller", "direct_access", "team_access", "can_enroll"):
        assert name not in old, name
    path = directory / "previous.en"
    path.write_text(old)
    return path


class Cli:
    def __init__(self, root, stacks):
        self.root = root
        self.config = root / "targets.yaml"
        self.config.write_text("servers:\n" + "".join(
            f"  - name: {name}\n    endpoint: {origin(services.server_port)}\n" for name, services in stacks.items()))
        self.env = {key: value for key, value in os.environ.items() if key not in
                    ("HANMOTO_SERVER", "HANMOTO_ENDPOINT", "HANMOTO_TOKEN", "HANMOTO_TOKEN_FILE")}
        self.env["XDG_CONFIG_HOME"] = str(root)
        for services in stacks.values():
            assert not any(services.en_key in value for value in self.env.values()), "the CLI must hold no En key"

    def __call__(self, server, person, *args, code=0):
        token = self.root / (person.subject + ".token")
        token.write_text(person.token)
        token.chmod(0o600)
        result = subprocess.run(
            [os.environ["HANMOTO_CLI"], "--config", str(self.config), "--server", server,
             "--token-file", str(token), *args],
            cwd=self.root, env=self.env, stdin=subprocess.DEVNULL, text=True, capture_output=True,
            timeout=30, check=False)
        detail = (args[:2], result.returncode, result.stderr.replace(person.token, "[token]"))
        assert result.returncode == code, detail
        return json.loads(result.stdout or "null"), json.loads(result.stderr or "null")

    def refused(self, server, person, *args):
        output, problem = self(server, person, *args, code=1)
        assert output is None, "a refused command prints no result"
        return problem


def session(services, person, expected):
    return request(services.server_port, "GET", "/v1/session", token=person.token, expected=expected)


def memberships(services, person):
    page = request(services.en_port, "POST", "/v1/relationships/query", token=services.en_key, data={
        "consistency": {"mode": "fullyConsistent"},
        "filter": {**POLICY, "relation": "member", "subjectType": "person", "subjectId": person.subject},
    })
    return len(page["edges"])


def outcomes(result):
    return [(entry["subject"], entry["outcome"]) for entry in result["results"]]


def exercise(stack, root):
    stacks = {}
    for name in ("a", "b", "old"):
        directory = root / name
        directory.mkdir()
        options = {"schema_path": previous_schema(directory)} if name == "old" else {}
        stacks[name] = start_stack(stack, directory, **options)
    a, b, old = stacks.values()
    cli = Cli(root, stacks)

    def person(services, name, *relations):
        added = services.add_person(f"{name}@membership.example.test")
        if relations:
            services.seed(*(en_tuple(POLICY, relation, "person", added.subject) for relation in relations))
        return added

    def check(server, operator, subject):
        result, _ = cli(server, operator, "members", "check", subject.subject)
        assert result.pop("subject") == subject.subject
        return result

    operator = person(a, "operator", "member", "enroller")
    operator_b = person(b, "operator", "member", "enroller")
    owner = person(a, "owner", "member", "creator")
    alice, bob, erin, reader, stranger = (person(a, name) for name in ("alice", "bob", "erin", "reader", "stranger"))
    a.seed(en_tuple(POLICY, "team", "team", READERS),
           en_tuple(en_object("team", READERS), "member", "person", reader.subject))

    # AC-1. Enrollment admits both people here and changes nothing on the other deployment.
    for newcomer in (alice, bob):
        session(a, newcomer, 403)
        # The runbook has people read their own ID here before anyone enrolls them.
        assert request(a.shomei_port, "GET", "/oauth/userinfo", token=newcomer.token)["sub"] == newcomer.subject
    enrolled, _ = cli("a", operator, "members", "add", alice.subject, bob.subject)
    assert outcomes(enrolled) == [(alice.subject, "enrolled"), (bob.subject, "enrolled")]
    for newcomer in (alice, bob):
        session(a, newcomer, 200)
        assert memberships(b, newcomer) == 0
        assert check("b", operator_b, newcomer) == NO_ACCESS
    print("AC-1: two people enrolled on one deployment only")

    # AC-2. The check agrees with sign-in. The reader has no membership of their own.
    assert memberships(a, reader) == 0
    for subject, expected, status in ((alice, DIRECT, 200), (reader, VIA_TEAM, 200), (stranger, NO_ACCESS, 403)):
        assert check("a", operator, subject) == expected
        session(a, subject, status)
    print("AC-2: direct, team and absent access agree with sign-in")

    # AC-3. Publication ownership is not enrollment authority, and membership is only membership.
    page = root / "page.html"
    page.write_text("<p>Members only</p>")
    published, _ = cli("a", owner, "publish", str(page), "--title", "Members only")
    refusal = cli.refused("a", owner, "members", "add", stranger.subject)
    assert refusal["code"] == "permission_denied" and "enroller" in refusal["detail"]
    session(a, stranger, 403)
    assert memberships(a, stranger) == 0

    route = "/v1/publications/" + published["publication"]
    alone = {"token": alice.token, "expected": 403}
    denied = [
        request(a.server_port, "GET", route, **alone),
        request(a.server_port, "PUT", "/v1/publications/" + fresh_publication(), **alone,
                headers={"Idempotency-Key": str(uuid4())}, data={"title": "Not allowed"}),
        request(a.server_port, "GET", "/v1/admin/administrators", **alone),
        cli.refused("a", alice, "members", "add", stranger.subject),
    ]
    assert [problem["code"] for problem in denied] == ["permission_denied"] * 4
    grant = ("roles", "grant", "--publication", published["publication"], "--role", "viewer", "--principal")
    # A role grant to someone who is not enrolled says where to look.
    advice = cli.refused("a", owner, *grant, stranger.subject)
    assert advice["code"] == "permission_denied" and "hanmoto members check" in advice["guidance"]
    cli("a", owner, *grant, alice.subject)
    request(a.server_port, "GET", route, token=alice.token)
    request(a.server_port, "POST", f"{route}/revisions/{published['revision']}/view-grant", token=alice.token)
    print("AC-3: only deployment authority enrolls, and enrollment grants only membership")

    # AC-4. Each person gets an outcome, and a retry adds nothing.
    mixed, _ = cli("a", operator, "members", "add", alice.subject, erin.subject, "not-a-user", code=1)
    assert outcomes(mixed) == [(alice.subject, "already_member"), (erin.subject, "enrolled"), ("not-a-user", "invalid")]
    retried, _ = cli("a", operator, "members", "add", alice.subject, erin.subject)
    assert outcomes(retried) == [(alice.subject, "already_member"), (erin.subject, "already_member")]
    assert [memberships(a, subject) for subject in (alice, erin)] == [1, 1]
    print("AC-4: per-person outcomes, and one membership each after a retry")

    # Rollout. Against an En on the previous schema only the member routes fail, and nothing is written.
    veteran = person(old, "veteran", "member", "administrator")
    target = person(old, "target")
    assert "administer" in session(old, veteran, 200)["capabilities"]
    for action in ("check", "add"):
        problem = cli.refused("old", veteran, "members", action, target.subject)
        assert (problem["status"], problem["code"]) == (503, "authorization_unavailable")
    assert memberships(old, target) == 0
    print("Previous schema: sign-in works and the member commands answer 503")


def fresh_publication():
    # A syntactically valid ID that no publication holds.
    return "pub_01" + "".join("0123456789abcdefghjkmnpqrstvwxyz"[byte % 32] for byte in uuid4().bytes + uuid4().bytes)[:24]


if __name__ == "__main__":
    with TemporaryDirectory(prefix="hanmoto-members-", dir="/tmp") as work, ExitStack() as cleanup:
        exercise(cleanup, Path(work))
    print("deployment membership acceptance: ok")
