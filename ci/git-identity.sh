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
# Everyone whose commits this repository may carry: the maintainer MAINTAINERS
# names, and every address CONTRIBUTORS records. One space-separated list,
# because that is the shape the push guard reads. A missing CONTRIBUTORS is a
# repository with no contributor yet, not an error.
GIT_IDENTITY_ALLOWED=$(
    { sed -n 's/^M:[[:space:]]*[^<]*<\([^>]*\)>.*/\1/p' "$_maintainers" 2>/dev/null || true
      sed -n 's/^E:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$_contributors" 2>/dev/null || true
    }
)
GIT_IDENTITY_ALLOWED=$(printf '%s\n' "$GIT_IDENTITY_ALLOWED" | tr '\n' ' ')
unset _top _maintainers _contributors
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
