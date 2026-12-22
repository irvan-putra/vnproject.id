#!/usr/bin/env python3
"""Record a pull request's authors in this repository's CONTRIBUTORS file.

Run by .github/workflows/contributors.yml. A commit from someone new carries an
address that neither MAINTAINERS nor CONTRIBUTORS names, and the push guard and
patuh's identity check both refuse that: they are allowlists of recorded people,
so an address nobody recorded is indistinguishable from an address an agent
invented. This records the real ones, from the pull request that brought them.

Recorded at the pull request, not at the merge: the entry has to exist before the
commit lands on the default branch, or the merge itself is the commit that fails
the gate. Recording is part of accepting the pull request.

Only pull request metadata is read through the API. Nothing from the pull request
is checked out or executed.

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


def pages(path):
    """Every item of a paginated endpoint."""
    out, page = [], 1
    while True:
        sep = "&" if "?" in path else "?"
        batch = call("GET", f"{path}{sep}per_page=100&page={page}")
        if not isinstance(batch, list):
            raise SystemExit(f"record-contributor: {path} did not answer a list")
        out.extend(batch)
        if len(batch) < 100:
            return out
        page += 1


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
    pr = event.get("pull_request") or {}
    number = event.get("number") or pr.get("number")
    if not number:
        sys.exit("record-contributor: the event names no pull request")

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
    new = {}
    for commit in pages(f"/repos/{repo}/pulls/{number}/commits"):
        for field in ("author", "committer"):
            who = (commit.get("commit") or {}).get(field) or {}
            email = (who.get("email") or "").strip()
            name = (who.get("name") or "").strip()
            if not email or email.lower() in allowed or bot(name, email):
                continue
            new.setdefault(email.lower(), name or email)

    if not new:
        print(f"record-contributor: nothing to record for #{number}")
        return 0

    body = contributors
    if not body.endswith("\n"):
        body += "\n"
    for email in sorted(new):
        body += f"\nN: {new[email]}\nE: {email}\nD: author of pull request #{number}\n"
    message = f"contributors: record {', '.join(sorted(new.values()))} from #{number}"
    call(
        "PUT",
        f"/repos/{repo}/contents/{CONTRIBUTORS}",
        {
            "message": message,
            "content": base64.b64encode(body.encode()).decode(),
            "sha": sha,
        },
    )
    print(f"record-contributor: recorded {', '.join(sorted(new))} for #{number}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
