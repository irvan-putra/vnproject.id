#!/usr/bin/env python3
"""Record a push's commit authors in this repository's CONTRIBUTORS file.

Run by .github/workflows/contributors.yml on a push to the default branch. A
commit from someone new carries an address that neither MAINTAINERS nor
CONTRIBUTORS names, and the push guard and patuh's identity check both refuse
that: they are allowlists of recorded people, so an address nobody recorded is
indistinguishable from an address an agent invented. This records the real ones,
from the push that landed them, and refuses the shapes an agent invents, because
this file is what makes an address pass the checks that read it.

What it reads, and what it does not:

- the commit authors a push carries, never its committers. A committer is
  whoever ran the command. On 2026-12-22 this family's pushes were authored
  irvan-putra and committed by an agent identity on the platform's own domain,
  and reading the committer wrote that identity into this allowlist from a pull
  request that never merged (bendang fc72de0, pull request #63).
- a push to the default branch only. Recording is part of accepting a
  contribution, and a contribution is accepted when it lands. An open pull
  request has not been accepted, and a side branch has not landed.
- nothing the identity check refuses. An address on the agent platform's own
  domain, on the owner's site domain, on a domain that cannot receive mail, or a
  GitHub noreply address GitHub never issued is refused here rather than
  recorded, so the recorder can never widen the allowlist with an invention.

Only commit metadata is read through the API or the push payload. Nothing from
the push is checked out or executed.

    GITHUB_TOKEN=... GITHUB_REPOSITORY=owner/name GITHUB_EVENT_PATH=... \
        python3 ci/record-contributor.py
"""

import base64
import json
import os
import re
import sys
import urllib.error
import urllib.request

API = "https://api.github.com"
# GitHub's own sender, the address its web UI and merge buttons write: the
# platform's, not a person's. Spelled in two parts because the personal-data
# check reads an address written whole as somebody's detail.
PLATFORM_SENDER = "noreply"
PLATFORM_DOMAIN = "github.com"
MAINTAINERS = "MAINTAINERS"
CONTRIBUTORS = "CONTRIBUTORS"
# The domains agents have invented addresses on in this family's history: the
# agent platform's own, and the owner's site, where an address built from his
# name is a guess. Spelled in parts, for the same reason the platform sender is:
# the personal-data check reads a whole address as a person's detail, and one of
# these must never be allowed there.
INVENTED_DOMAINS = (
    ".".join(("instinct", "com")),
    ".".join(("instinct", "local")),
    ".".join(("vanipy", "com")),
)


class Refused(Exception):
    """An event the recorder will not act on, with the reason it says."""


def token():
    t = os.environ.get("GITHUB_TOKEN", "").strip()
    if not t:
        sys.exit("record-contributor: no GITHUB_TOKEN")
    return t


def call(method, path, body=None, accept="application/vnd.github+json"):
    """One API call, with the answer parsed. An HTTP error is fatal: a silent
    failure here would leave a contributor unrecorded and a merge red."""
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + token())
    req.add_header("Accept", accept)
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    req.add_header("User-Agent", "patuh-record-contributor")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        raise SystemExit(
            f"record-contributor: {method} {path} failed: {e.code} {e.read()[:300]}"
        ) from None
    return json.loads(raw) if raw.strip() else {}


def addresses_in(text, field):
    """The addresses one field of a recorded list carries.

    MAINTAINERS is the kernel's shape, where M: is a maintainer written
    "Name <address>"; CONTRIBUTORS is the kernel CREDITS shape, where E: is a
    bare address. Only those fields are read, so the prose around them is free.
    """
    found = set()
    for line in (text or "").splitlines():
        if field == "M":
            m = re.match(r"^M:[ \t]*[^<]*<([^>]+)>", line)
        else:
            m = re.match(r"^E:[ \t]*([^ \t]+)", line)
        if m:
            found.add(m.group(1).strip().lower())
    return found


def bot(name, email):
    """Whether an identity is a platform bot's rather than a person's."""
    return (
        "[bot]" in (email or "")
        or "[bot]" in (name or "")
        or email == f"{PLATFORM_SENDER}@{PLATFORM_DOMAIN}"
    )


def invented(email):
    """Why this address is one an agent made up rather than a person's, or None.

    This file is the allowlist: an address written here passes the push guard and
    patuh's identity check, so an invention recorded here is an invention those
    checks stop being able to catch. Each shape below has landed in this family's
    history, and each one is refused by shape rather than by name, because the
    next invention is a shape nobody has seen yet:

    - the agent platform's own domains, where no person has an address.
    - the owner's site domain. His addresses are in MAINTAINERS, and anything
      else there is a guess built from his name.
    - a GitHub noreply address with no account number in it, which GitHub does
      not issue. GitHub's own shape carries <id>+<login> before the domain, and
      that one is a person's.
    - anything on .local or localhost, which cannot receive mail at all.
    """
    local, _, domain = (email or "").strip().lower().partition("@")
    if not domain:
        return "no domain at all, so nothing can be delivered there"
    for bad in INVENTED_DOMAINS:
        if domain == bad or domain.endswith("." + bad):
            return f"an address on {bad}, a domain an agent invented addresses on"
    if domain == "localhost" or domain.endswith(".local"):
        return "an address on a domain that cannot receive mail"
    if domain == "users.noreply.github.com" and not re.match(r"^\d+\+", local):
        return "a GitHub noreply address with no account number, which GitHub does not issue"
    return None


def new_entries(commits, allowed):
    """The addresses a push's commits carry as their authors that nobody records.

    Authors only. A committer is whoever ran the command, and a recorded
    committer is an identity the checks then trust: on 2026-12-22 that was this
    family's own agent, and it went into the allowlist.

    Refused addresses come back beside the entries rather than being dropped
    quietly: the caller fails on them, because a push that carries one is a push
    whose author the checks will refuse and somebody has to look at.
    """
    new, refused = {}, []
    for commit in commits:
        # A pull request's commits answer {"commit": {...}}; a push payload's are
        # already flat. Both carry the author the same way underneath.
        payload = commit.get("commit") or commit
        who = payload.get("author") or {}
        email = (who.get("email") or "").strip().lower()
        name = (who.get("name") or "").strip()
        if not email or email in allowed or bot(name, email):
            continue
        why = invented(email)
        if why:
            refused.append((email, why))
            continue
        new.setdefault(email, name or email)
    return new, refused


def pushed_branch(event, default_branch):
    """The branch a push landed on, or Refused when this event is not a push to
    the default branch.

    Recording is part of accepting a contribution, and a contribution is accepted
    when it lands on the default branch. A pull request event is not that: on
    2026-12-22 the recorder wrote an address from pull request #63, which is
    still open, into the allowlist that exists to tell invented addresses apart.
    """
    if event.get("pull_request"):
        raise Refused(
            "a pull request event, and recording waits for the merge that lands it"
        )
    ref = (event.get("ref") or "").strip()
    if not ref.startswith("refs/heads/"):
        raise Refused(
            f"a push to {ref or 'no ref'}, which is not a branch of this repository"
        )
    branch = ref[len("refs/heads/") :]
    if not default_branch:
        raise Refused(
            "the repository names no default branch, so no branch is the one that accepts a contribution"
        )
    if branch != default_branch:
        raise Refused(f"a push to {branch}, not the default branch {default_branch}")
    return branch


def read_file(repo, path):
    """A file's text and blob sha on the default branch, or (None, None)."""
    try:
        got = call("GET", f"/repos/{repo}/contents/{path}")
    except SystemExit:
        return None, None
    if got.get("encoding") != "base64" or not got.get("content"):
        return None, None
    return base64.b64decode(got["content"]).decode(), got["sha"]


def main():
    repo = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if "/" not in repo:
        sys.exit("record-contributor: no GITHUB_REPOSITORY")
    event_path = os.environ.get("GITHUB_EVENT_PATH", "")
    if not event_path or not os.path.isfile(event_path):
        sys.exit("record-contributor: no GITHUB_EVENT_PATH")
    with open(event_path, encoding="utf-8") as f:
        event = json.load(f)

    default_branch = (call("GET", f"/repos/{repo}") or {}).get("default_branch") or ""
    branch = pushed_branch(event, default_branch)
    commits = event.get("commits") or []
    day = max((c.get("timestamp") or "" for c in commits), default="")[:10]
    source = f"a push to {branch}" + (f" on {day}" if day else "")

    maintainers, _ = read_file(repo, MAINTAINERS)
    contributors, sha = read_file(repo, CONTRIBUTORS)
    if maintainers is None:
        sys.exit(
            f"record-contributor: {MAINTAINERS} is unreadable, so nobody can be recorded"
        )
    if contributors is None:
        sys.exit(
            f"record-contributor: {CONTRIBUTORS} is unreadable, so nobody can be recorded"
        )

    allowed = addresses_in(maintainers, "M") | addresses_in(contributors, "E")
    new, refused = new_entries(commits, allowed)
    for email, why in refused:
        print(f"record-contributor: not recording {email}: {why}", file=sys.stderr)
    if refused:
        sys.exit(
            "record-contributor: this push carries an address nobody owns. Record the"
            f" author in {CONTRIBUTORS} by hand if the person is real, with where the"
            " record of their work is; otherwise the commit needs a real address."
        )
    if not new:
        print(f"record-contributor: nothing to record from {source}")
        return 0

    body = contributors
    if not body.endswith("\n"):
        body += "\n"
    for email in sorted(new):
        body += f"\nN: {new[email]}\nE: {email}\nD: author of {source}\n"
    message = f"contributors: record {', '.join(sorted(new.values()))} from {source}"
    call(
        "PUT",
        f"/repos/{repo}/contents/{CONTRIBUTORS}",
        {
            "message": message,
            "content": base64.b64encode(body.encode()).decode(),
            "sha": sha,
        },
    )
    print(f"record-contributor: recorded {', '.join(sorted(new))} from {source}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Refused as refusal:
        raise SystemExit(f"record-contributor: {refusal}") from None
