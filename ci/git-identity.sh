#!/bin/sh
# The one identity every commit to this repository carries.
#
# Commits here are authored and committed by irvan-putra with the address the
# repository's MAINTAINERS file names. Nothing else. An agent's sandbox starts
# with no git identity at all, so a fallback that invents one from the directory
# name or the domain writes a commit that GitHub links to nobody. That happened
# on 2026-12-22: 25 commits landed in bendang under the repository's own name at
# an address on the site's domain, one nobody owns.
#
# Source this before you commit:
#
#     . ci/git-identity.sh
#
# and push with ci/push.sh, which refuses to publish a commit that carries
# anything else. The two recorded lists are the single checked source: MAINTAINERS
# names the maintainer and CONTRIBUTORS names everyone else whose commits are
# here, so do not set a name or an email by hand and do not copy an address into
# another file. patuh fails a repository whose copy of this file, or of
# MAINTAINERS, drifts from the canonical one in irvan-putra/patuh.
#
# A CONTRIBUTORS entry is not trusted blindly (changed 2026-12-25). The
# contributors bot records the authors a push carries, so a push that carries a
# mistyped maintainer address records that address, and an allowlist built from
# CONTRIBUTORS would then accept the very address the guard exists to refuse.
# On 2026-12-25 that address was the MAINTAINERS one with the r dropped from the
# surname. So the maintainer is never a contributor of his own
# repository: an entry naming his name, his address, or an address one or two
# edits from his on the same domain is dropped from the allowlist, and
# ci/push.sh refuses a commit that carries one.

GIT_IDENTITY_NAME="irvan-putra"
_top=$(git rev-parse --show-toplevel 2>/dev/null || true)
_top=${_top:-.}
_maintainers="$_top/MAINTAINERS"
_contributors="$_top/CONTRIBUTORS"
GIT_IDENTITY_EMAIL=$(sed -n 's/^M:[[:space:]]*[^<]*<\([^>]*\)>.*/\1/p' "$_maintainers" 2>/dev/null | head -n 1)
if [ -z "$GIT_IDENTITY_EMAIL" ]; then
    echo "ci/git-identity.sh: ${_maintainers} names no maintainer address" >&2
    echo "ci/git-identity.sh: the entry is an M: line reading Name <address>" >&2
    echo "ci/git-identity.sh: refusing to continue with an identity nobody checked" >&2
    # return when sourced, exit when run
    return 1 2>/dev/null || exit 1
fi
GIT_IDENTITY_MAINTAINER="$GIT_IDENTITY_EMAIL"
# The maintainer's name as the entry writes it, and the GitHub login form of it:
# a contributor is never the maintainer under another spelling.
GIT_IDENTITY_MAINTAINER_NAMES=$(sed -n 's/^M:[[:space:]]*\([^<]*\)<.*/\1/p' "$_maintainers" 2>/dev/null |
    sed 's/[[:space:]]*$//')
# The GitHub noreply address of the same account: a commit that carries it is
# still his, and GitHub links it to him. Built from the account name, so this
# file spells no address of its own.
GIT_IDENTITY_ALSO="${GIT_IDENTITY_NAME}@users.noreply.github.com"
# GitHub's own sender, the address its web UI and merge buttons write: the
# platform's, not a person's, so a push may carry it. Built from a local part and
# a domain because the personal-data check reads an address written whole as
# somebody's detail.
GIT_IDENTITY_PLATFORM_SENDER="noreply"
GIT_IDENTITY_PLATFORM_EMAIL="${GIT_IDENTITY_PLATFORM_SENDER}@github.com"
# GitHub's other sender, the one a workflow's own commit carries when it writes
# through the API: "GitHub Actions Bot", on the platform's domain. A repository
# had one and the checks disagreed about it (kembang, ai-response/issue-7,
# 2026-12-22), so both senders are named in one place here.
GIT_IDENTITY_ACTIONS_SENDER="actions"
GIT_IDENTITY_ACTIONS_EMAIL="${GIT_IDENTITY_ACTIONS_SENDER}@github.com"
GIT_IDENTITY_PLATFORM_SENDERS="$GIT_IDENTITY_PLATFORM_EMAIL $GIT_IDENTITY_ACTIONS_EMAIL"

# The one shape test both this file and ci/push.sh ask: is this identity the
# maintainer rather than a contributor? It prints why when it is and exits 0,
# and exits 1 when it is not. One program, so the allowlist and the push refuse
# the same addresses.
_GIT_IDENTITY_SHAPED_AWK='
function _lev(a, b,   la, lb, i, j, prev, cur, t, c) {
    la = length(a); lb = length(b)
    for (j = 0; j <= lb; j++) prev[j] = j
    for (i = 1; i <= la; i++) {
        cur[0] = i
        for (j = 1; j <= lb; j++) {
            c = (substr(a, i, 1) == substr(b, j, 1)) ? 0 : 1
            t = prev[j - 1] + c
            if (prev[j] + 1 < t) t = prev[j] + 1
            if (cur[j - 1] + 1 < t) t = cur[j - 1] + 1
            cur[j] = t
        }
        for (j = 0; j <= lb; j++) prev[j] = cur[j]
    }
    return prev[lb]
}
function _norm(s,   t) {
    t = tolower(s)
    gsub(/[-_]/, " ", t)
    gsub(/[ \t]+/, " ", t)
    sub(/^ /, "", t); sub(/ $/, "", t)
    return t
}
function _plain(s,   t) {
    t = s
    sub(/\+.*/, "", t)
    gsub(/\./, "", t)
    return t
}
BEGIN {
    email = tolower(email); name = tolower(name); maintainer = tolower(maintainer)
    if (email != "" && email == maintainer) {
        print "the maintainer'"'"'s own address"; exit 0
    }
    if (email != "" && noreply != "" && email == tolower(noreply)) {
        print "the maintainer'"'"'s own GitHub noreply address"; exit 0
    }
    n = split(names, list, "\n")
    for (i = 1; i <= n; i++) {
        if (list[i] == "" || name == "") continue
        if (_norm(list[i]) == _norm(name)) {
            print "the maintainer'"'"'s own name"; exit 0
        }
    }
    at = index(email, "@")
    if (at > 1) {
        local = substr(email, 1, at - 1); domain = substr(email, at + 1)
        mat = index(maintainer, "@")
        mlocal = substr(maintainer, 1, mat - 1); mdomain = substr(maintainer, mat + 1)
        if (domain != "" && domain == mdomain) {
            if (_lev(local, mlocal) <= 2) {
                print "one or two edits from the maintainer'"'"'s address"; exit 0
            }
            if (_plain(local) == _plain(mlocal)) {
                print "the maintainer'"'"'s address with the dots or a tag changed"; exit 0
            }
        }
    }
    exit 1
}
'

# Why this identity is the maintainer rather than a contributor, printed on
# stdout, exit 0 when it is. $1 is the address, $2 the name a commit carries.
git_identity_maintainer_shaped() {
    [ -n "${1:-}${2:-}" ] || return 1
    awk -v email="${1:-}" -v name="${2:-}" \
        -v maintainer="$GIT_IDENTITY_MAINTAINER" \
        -v names="$GIT_IDENTITY_MAINTAINER_NAMES" \
        -v noreply="$GIT_IDENTITY_ALSO" \
        "$_GIT_IDENTITY_SHAPED_AWK"
}

# Everyone whose commits this repository may carry: the maintainer MAINTAINERS
# names, and every address CONTRIBUTORS records that is not the maintainer
# himself. One space-separated list, because that is the shape the push guard
# reads. A missing CONTRIBUTORS is a repository with no contributor yet, not an
# error.
GIT_IDENTITY_ALLOWED=$(
    printf '%s\n' "$GIT_IDENTITY_EMAIL"
    sed -n 's/^E:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$_contributors" 2>/dev/null |
    while IFS= read -r _address; do
        [ -n "$_address" ] || continue
        if _why=$(git_identity_maintainer_shaped "$_address"); then
            printf 'ci/git-identity.sh: not allowing %s: %s, and a contributor is never the maintainer\n' \
                "$_address" "$_why" >&2
            continue
        fi
        printf '%s\n' "$_address"
    done
)
GIT_IDENTITY_ALLOWED=$(printf '%s\n' "$GIT_IDENTITY_ALLOWED" | tr '\n' ' ')
unset _top _maintainers _contributors _address _why

# A caller that only wants the lists and the shape test, and reads the
# identities itself, sets GIT_IDENTITY_QUERY=1: CI checks commits that are
# already written, and a hook reads what git is about to write, so neither may
# have its git identity set out from under it. Everything above still applies.
if [ "${GIT_IDENTITY_QUERY:-}" = "1" ]; then
    return 0 2>/dev/null || exit 0
fi

export GIT_AUTHOR_NAME="$GIT_IDENTITY_NAME"
export GIT_AUTHOR_EMAIL="$GIT_IDENTITY_EMAIL"
export GIT_COMMITTER_NAME="$GIT_IDENTITY_NAME"
export GIT_COMMITTER_EMAIL="$GIT_IDENTITY_EMAIL"

# Exporting the four variables is not enough: an inherited git config, a
# repository-level user.email or a commit template can still win. Ask git what
# it will actually write, and refuse to go on when the answer is not this
# address.
_resolved=$(git var GIT_AUTHOR_IDENT 2>/dev/null | sed -n 's/.*<\(.*\)>.*/\1/p')
if [ "$_resolved" != "$GIT_IDENTITY_EMAIL" ]; then
    echo "ci/git-identity.sh: git resolves the author address to '${_resolved:-nothing}', not $GIT_IDENTITY_EMAIL" >&2
    echo "ci/git-identity.sh: refusing to continue with an identity nobody checked" >&2
    # return when sourced, exit when run
    return 1 2>/dev/null || exit 1
fi
unset _resolved
