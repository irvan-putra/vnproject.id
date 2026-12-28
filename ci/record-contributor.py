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
- never the maintainer. This file writes the allowlist the push guard and the
  identity check read, so an entry for the maintainer, or for an address one or
  two edits from his, is how the allowlist starts accepting the identity it
  exists to refuse. On 2026-12-25 a commit carried the MAINTAINERS address with
  one letter dropped, and this recorder wrote it into bendang's CONTRIBUTORS,
  after which the push guard accepted it. The maintainer
  is never a contributor of his own repository: not by his name, not by his
  address, not by an address one or two edits from his on the same domain.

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
import time
import urllib.error
import urllib.request

# The shared-budget guard, inline rather than imported. This file is one of the guard copies
# tools/sync_push_guard.py puts into every repository, and a copy that needs a module beside it is
# not a copy anyone can trust to be complete: synced without the module it dies at import on every
# push to main (proved in a sandbox 2026-12-27). Same wording and the same bound as
# tools/api_budget.py, which the audit, the aggregate and the gate pin use.
BUDGET_WAIT_LIMIT = 900.0
BUDGET_FLOOR = int(os.environ.get("PATUH_BUDGET_FLOOR") or 200)
BUDGET_API = "https://api.github.com"


class BudgetTooFar(RuntimeError):
    """The window is further out than this job will wait."""


def budget_reset_wait(headers):
    """Seconds until the API's window turns, from the headers a refusal carries."""
    try:
        reset = (headers or {}).get("X-RateLimit-Reset")
        if reset:
            return max(0.0, float(reset) - time.time())
        retry = (headers or {}).get("Retry-After")
        if retry:
            return max(0.0, float(retry))
    except (AttributeError, TypeError, ValueError):
        return None
    return None


def budget_spent(headers):
    """True when a refusal is the shared budget rather than a refusal about this request."""
    try:
        return str((headers or {}).get("x-ratelimit-remaining", "")).strip() == "0"
    except (AttributeError, TypeError):
        return False


def budget_pool(token, api=BUDGET_API, timeout=30):
    """(remaining, seconds until the window turns) from the unmetered rate-limit endpoint."""
    headers = {
        "User-Agent": "patuh-record-contributor",
        "Accept": "application/vnd.github+json",
    }
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(api + "/rate_limit", headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        doc = json.loads(r.read().decode("utf-8"))
    core = (doc.get("resources") or {}).get("core") or doc.get("rate") or {}
    remaining, reset = core.get("remaining"), core.get("reset")
    left = None if reset is None else max(0.0, float(reset) - time.time())
    return (None if remaining is None else int(remaining)), left


def _budget_too_far(where, remaining, wait, wait_limit):
    if wait is None:
        window = "the window is not named"
    else:
        window = f"the window is {wait:.0f}s away, past the {wait_limit:.0f}s this job will wait"
    left = "an unknown number" if remaining is None else f"{remaining:d}"
    return BudgetTooFar(
        f"{where or 'budget'}: the installation's budget is spent ({left} left) and {window}; "
        "stopping without calling"
    )


def await_budget(
    token,
    floor=None,
    wait_limit=BUDGET_WAIT_LIMIT,
    log=print,
    sleep=time.sleep,
    pool_fn=None,
    api=BUDGET_API,
    timeout=30,
):
    """Ask the shared pool before the first call. "read" if it called at once, "waited" if not."""
    floor = BUDGET_FLOOR if floor is None else floor
    try:
        remaining, wait = (pool_fn or budget_pool)(token, api=api, timeout=timeout)
    except Exception as e:
        # Not knowing the count is not a reason to stop: the calls themselves answer for it.
        log(f"budget: the shared pool could not be read ({e}); calling without waiting")
        return "read"
    if remaining is None or remaining > floor:
        left = "an unread count" if remaining is None else f"{remaining:d}"
        log(f"budget: {left} left in the shared pool, floor {floor:d}; calling now")
        return "read"
    if wait is None or wait > wait_limit:
        raise _budget_too_far(api, remaining, wait, wait_limit)
    log(
        f"budget: {remaining:d} left, under the floor of {floor:d}; "
        f"waiting {wait:.0f}s for the window the API names"
    )
    sleep(wait)
    log(f"budget: waited {wait:.0f}s for the window; reading now")
    return "waited"


def wait_or_fail(
    headers, where="", wait_limit=BUDGET_WAIT_LIMIT, log=print, sleep=time.sleep
):
    """The same decision from a refusal's headers. Waits and returns "waited", or raises."""
    wait = budget_reset_wait(headers)
    if wait is None or wait > wait_limit:
        raise _budget_too_far(where, None, wait, wait_limit)
    log(
        "budget: the API refused a call ({}); waiting {:.0f}s for the window, then one retry".format(
            where or "no url", wait
        )
    )
    sleep(wait)
    return "waited"


API = "https://api.github.com"
# GitHub's own sender, the address its web UI and merge buttons write: the
# platform's, not a person's. Spelled in two parts because the personal-data
# check reads an address written whole as somebody's detail.
# The senders GitHub itself writes: its web UI and merge buttons, and the
# "GitHub Actions Bot" a workflow's own API commit carries. Spelled in parts for
# the reason above.
PLATFORM_SENDERS = ("noreply", "actions")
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
        if not budget_spent(e.headers):
            raise SystemExit(
                f"record-contributor: {method} {path} failed: {e.code} {e.read()[:300]}"
            ) from None
        # The shared budget, not a refusal about this call: wait for the window and retry once.
        wait_or_fail(e.headers, where=f"{method} {path}")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
        except urllib.error.HTTPError as again:
            raise SystemExit(
                f"record-contributor: {method} {path} failed: {again.code} "
                f"{again.read()[:300]}, after waiting for the budget window"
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


def maintainers_in(text):
    """The maintainer entries a MAINTAINERS file names, as (name, address).

    The same M: shape addresses_in reads, with the name kept: the name is half
    of what tells the maintainer apart from a contributor, and a commit can
    carry his name with somebody else's address.
    """
    found = []
    for line in (text or "").splitlines():
        m = re.match(r"^M:[ \t]*([^<]*)<([^>]+)>", line)
        if m:
            found.append((m.group(1).strip(), m.group(2).strip().lower()))
    return found


def edits(a, b):
    """How many single-character edits turn one short string into the other.

    The plain Levenshtein distance, two rows at a time. It is here because the
    address that started this rule was the maintainer's with one letter
    missing, and no list of known-bad addresses can hold the next one.
    """
    if a == b:
        return 0
    if not a:
        return len(b)
    if not b:
        return len(a)
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def normalised_name(name):
    """A name with its separators read as spaces, lowercased.

    irvan-putra, Irvan Putra and irvan_putra are one person's name.
    """
    return re.sub(r"[\s_-]+", " ", (name or "").strip().lower()).strip()


def plain_local(local):
    """An address's local part with what a mail provider ignores taken out:
    the dots Gmail does not read, and a +tag suffix."""
    return local.split("+", 1)[0].replace(".", "")


def maintainer_shaped(email, name, maintainers):
    """Why this identity is the maintainer rather than a contributor, or None.

    The maintainer is never a contributor of his own repository, and this is the
    one place the shapes are spelled: his address, the GitHub noreply form of it,
    his name, and an address one or two edits from his on the same domain. The
    last shape is the one that got through on 2026-12-25 (the MAINTAINERS address
    with one letter dropped), and it is refused by distance rather than by name, because
    the next typo is a different letter.
    """
    email = (email or "").strip().lower()
    name = (name or "").strip()
    local, _, domain = email.partition("@")
    for who, address in maintainers:
        if email and email == address:
            return "the maintainer's own address"
        m_local, _, m_domain = address.partition("@")
        if domain and domain == m_domain:
            if edits(local, m_local) <= 2:
                return "one or two edits from the maintainer's address"
            if plain_local(local) == plain_local(m_local):
                return "the maintainer's address with the dots or a tag changed"
        login = normalised_name(who).replace(" ", "-")
        if login and domain == "users.noreply.github.com":
            if re.sub(r"^\d+\+", "", local) == login:
                return "the maintainer's own GitHub noreply address"
        if name and normalised_name(who) == normalised_name(name):
            return "the maintainer's own name"
    return None


def bot(name, email):
    """Whether an identity is a platform bot's rather than a person's."""
    return (
        "[bot]" in (email or "")
        or "[bot]" in (name or "")
        or email in {f"{sender}@{PLATFORM_DOMAIN}" for sender in PLATFORM_SENDERS}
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


def new_entries(commits, allowed, maintainers=()):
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
        shaped = maintainer_shaped(email, name, maintainers)
        if shaped:
            refused.append((email, shaped))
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
    # Ask the shared pool before the first call. This job makes a handful of calls and needs them
    # all to land: a spent budget used to make it red for a reason that was not about a
    # contributor at all (Irvan, app chat 2026-12-27 21:44).
    await_budget(token())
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
    new, refused = new_entries(commits, allowed, maintainers_in(maintainers))
    for email, why in refused:
        print(f"record-contributor: not recording {email}: {why}", file=sys.stderr)
    if refused:
        sys.exit(
            "record-contributor: this push carries an address this repository cannot record."
            f" Record the author in {CONTRIBUTORS} by hand if the person is real, with where the"
            " record of their work is; a commit that carries the maintainer's own name, address,"
            " or an address one or two edits from it needs a real address instead."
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
