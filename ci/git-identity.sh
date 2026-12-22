#!/bin/sh
# The one identity every commit to this repository carries.
#
# Commits here are authored and committed by irvan-putra
# <irvan.putra@gmail.com>. Nothing else. An agent's sandbox starts with no git
# identity at all, so a fallback that invents one from the directory name or
# the domain writes a commit that GitHub links to nobody. That happened on
# 2026-12-22: 25 commits landed in bendang as "bendang <dev@vanipy.com>".
#
# Source this before you commit:
#
#     . ci/git-identity.sh
#
# and push with ci/push.sh, which refuses to publish a commit that carries
# anything else. The address below is the single checked source: do not set a
# name or an email by hand, and do not copy it into another file. patuh fails
# a repository whose copy of this file drifts from the canonical one in
# irvan-putra/patuh.

GIT_IDENTITY_NAME="irvan-putra"
GIT_IDENTITY_EMAIL="irvan.putra@gmail.com"
# The GitHub noreply address of the same account: a commit that carries it is
# still his, and GitHub links it to him.
GIT_IDENTITY_ALSO="irvan-putra@users.noreply.github.com"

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
