#!/bin/sh
# Push only what carries the checked identity.
#
#     ci/push.sh [remote] [branch]
#
# Defaults to origin and the current branch. Before pushing it sets the
# identity from ci/git-identity.sh, then refuses to push when any commit in
# the range carries an author or committer that is not one of the addresses the
# repository records (the maintainer in MAINTAINERS, the people in CONTRIBUTORS),
# a bot's address, or an address you have explicitly allowed for this push:
#
#     PUSH_IDENTITY_ALLOW="someone@example.com" ci/push.sh
#
# After pushing it reads the branch back from the remote and fails when the
# tip there is not the commit it verified.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
. "$here/git-identity.sh"

remote=${1:-origin}
branch=${2:-$(git rev-parse --abbrev-ref HEAD)}
if [ "$branch" = "HEAD" ]; then
    echo "ci/push.sh: detached HEAD, name the branch to push" >&2
    exit 1
fi

# The range being pushed: everything on this branch that the remote branch
# does not already have.
if git rev-parse --verify -q "refs/remotes/$remote/$branch" >/dev/null; then
    base=$(git merge-base HEAD "refs/remotes/$remote/$branch" 2>/dev/null || true)
else
    base=""
fi
if [ -n "$base" ]; then
    range="$base..HEAD"
else
    range="HEAD"
fi

bad=$(git log --format='%H%x09%an <%ae>%x09%cn <%ce>' "$range" | awk -F'\t' -v ok="$GIT_IDENTITY_EMAIL" -v platform="$GIT_IDENTITY_PLATFORM_EMAIL" -v recorded="$GIT_IDENTITY_ALLOWED" -v allow="${PUSH_IDENTITY_ALLOW:-}" '
BEGIN {
    n = split(recorded, list, " "); for (i = 1; i <= n; i++) if (list[i] != "") allowed[list[i]] = 1
    allowed[platform] = 1
    n = split(allow, list, " "); for (i = 1; i <= n; i++) if (list[i] != "") allowed[list[i]] = 1
}
{
    for (f = 2; f <= 3; f++) {
        who = $f
        email = who
        sub(/^.*</, "", email)
        sub(/>.*$/, "", email)
        if (email in allowed) continue
        if (email ~ /\[bot\]/ || email == platform) continue
        printf "%s %s\n", substr($1, 1, 12), who
    }
}')

if [ -n "$bad" ]; then
    echo "ci/push.sh: refusing to push, these commits do not carry the checked identity $GIT_IDENTITY_EMAIL:" >&2
    echo "$bad" | sed 's/^/  /' >&2
    echo "ci/push.sh: rewrite them (git commit --amend --reset-author, or rebase) or pass the" >&2
    echo "ci/push.sh: addresses you have checked in PUSH_IDENTITY_ALLOW" >&2
    exit 1
fi

want=$(git rev-parse HEAD)
git push "$remote" "$branch"

got=$(git ls-remote "$remote" "refs/heads/$branch" | cut -f1)
if [ -n "$got" ] && [ "$got" != "$want" ]; then
    echo "ci/push.sh: the remote's $branch is $got, not the $want that was verified" >&2
    exit 1
fi
echo "ci/push.sh: pushed $branch at $want, author and committer $GIT_IDENTITY_EMAIL"
