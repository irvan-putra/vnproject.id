#!/bin/sh
# Push only what carries the checked identity.
#
#     ci/push.sh [remote] [branch]
#     ci/push.sh --commit <git commit arguments>
#
# Defaults to origin and the current branch. With --commit it makes the commit first, with the
# identity set from the repository's own files, and refuses when the commit it just made does not
# carry that identity: creating a commit and pushing it are one act, so a commit written with
# whatever the sandbox had configured never reaches the remote at all. Before pushing it sets the
# identity from ci/git-identity.sh, then refuses to push when any commit in
# the range carries an author or committer that is not one of the addresses the
# repository records (the maintainer in MAINTAINERS, the people in CONTRIBUTORS),
# a bot's address, or an address you have explicitly allowed for this push:
#
#     PUSH_IDENTITY_ALLOW="someone@example.com" ci/push.sh
#
# The maintainer is refused whatever any list says (changed 2026-12-25): an
# address within one or two edits of the MAINTAINERS one on the same domain, the
# maintainer's own address, or a commit carrying his name is never pushed, even
# when CONTRIBUTORS records it or PUSH_IDENTITY_ALLOW names it. On 2026-12-25
# the MAINTAINERS address with one letter dropped was recorded in CONTRIBUTORS
# by the contributors bot and then accepted here.
#
# After pushing it reads the branch back from the remote and fails when the
# tip there is not the commit it verified.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
. "$here/git-identity.sh"

# --commit: make the commit here, with the identity ci/git-identity.sh set and verified above,
# then carry on to the push. Read the commit back before anything leaves the machine.
if [ "${1:-}" = "--commit" ]; then
    shift
    git commit "$@"
    made_author=$(git log -1 --format='%ae')
    made_committer=$(git log -1 --format='%ce')
    made_name=$(git log -1 --format='%an')
    if [ "$made_author" != "$GIT_IDENTITY_EMAIL" ] || [ "$made_committer" != "$GIT_IDENTITY_EMAIL" ]; then
        echo "ci/push.sh: the commit just made is $made_name <$made_author>, committed by <$made_committer>," >&2
        echo "ci/push.sh: not $GIT_IDENTITY_NAME <$GIT_IDENTITY_EMAIL>. Refusing to push it; amend it" >&2
        echo "ci/push.sh: with git commit --amend --reset-author before going on." >&2
        exit 1
    fi
    echo "ci/push.sh: committed $(git rev-parse --short HEAD) as $made_name <$made_author>"
    set -- origin "$(git rev-parse --abbrev-ref HEAD)"
fi

remote=${1:-origin}
branch=${2:-$(git rev-parse --abbrev-ref HEAD)}
if [ "$branch" = "HEAD" ]; then
    echo "ci/push.sh: detached HEAD, name the branch to push" >&2
    exit 1
fi

# The range being pushed: everything on this branch that the remote branch
# does not already have.
#
# The branch is fetched first. A tracking ref is only as new as the last fetch, and on a fork a
# stale one puts the base deep in the imported upstream history - which is how pantau's push on 31
# December 2026 was refused over commits by the upstream project this fork never authored. A
# failed fetch is not fatal, because the tracking ref is still the best answer there is, but it is
# said out loud: the range then means something weaker.
if git fetch -q "$remote" "$branch" 2>/dev/null; then
    if git rev-parse --verify -q FETCH_HEAD >/dev/null 2>&1; then
        git update-ref "refs/remotes/$remote/$branch" "$(git rev-parse FETCH_HEAD)" 2>/dev/null || true
    fi
else
    echo "ci/push.sh: could not fetch $remote/$branch, so the range is judged against the last known head" >&2
fi
if git rev-parse --verify -q "refs/remotes/$remote/$branch" >/dev/null; then
    base=$(git merge-base HEAD "refs/remotes/$remote/$branch" 2>/dev/null || true)
else
    base=""
fi
# The range: what this branch has that the remote does not.
#
# With a remote counterpart that is the merge base forward. With none - a new branch, which is how
# a fix travels on a fork - there is no base, and the range is every commit the remote does not
# already have. Judging all of HEAD instead was wrong: on a fork that is the imported upstream
# project's history, and the guard refused 1054 commits by its author over a push carrying one
# commit of ours (unggun, 1 January 2027, #56).
range_commits() {  # extra git rev-list arguments
    if [ -n "$base" ]; then
        git rev-list "$base..HEAD" "$@"
    else
        git rev-list HEAD --not --remotes="$remote" "$@"
    fi
}
if [ -n "$base" ]; then
    echo "ci/push.sh: range $base..HEAD"
else
    echo "ci/push.sh: no refs/remotes/$remote/$branch, so the range is every commit $remote does not already have"
fi

# On a fork the upstream project's commits are not this fork's to answer for. When there is a
# remote named upstream, everything reachable from its branch is left out of the range and the
# number left out is printed, so the output says what it did instead of narrowing in silence.
commits=$(range_commits 2>/dev/null || true)
upstream="refs/remotes/upstream/$branch"
if git rev-parse --verify -q "$upstream" >/dev/null 2>&1; then
    kept=$(range_commits --not "$upstream" 2>/dev/null || true)
    all_count=$(printf '%s\n' "$commits" | grep -c . || true)
    kept_count=$(printf '%s\n' "$kept" | grep -c . || true)
    if [ "$all_count" != "$kept_count" ]; then
        echo "ci/push.sh: skipping $((all_count - kept_count)) commits the upstream project authored" >&2
    fi
    commits="$kept"
fi

# One identity may this push carry: a recorded address, a bot, the platform's
# own sender, or an address named for this push alone.
identity_allowed() {  # email name
    case " $GIT_IDENTITY_ALLOWED $GIT_IDENTITY_PLATFORM_SENDERS ${PUSH_IDENTITY_ALLOW:-} " in
        *" $1 "*) return 0 ;;
    esac
    case "$1" in
        *"[bot]"*) return 0 ;;
    esac
    case "${2:-}" in
        *"[bot]"*) return 0 ;;
    esac
    return 1
}

bad=""
refuse_identity() {  # sha name email
    # The maintainer's own address is the checked identity itself: it is what
    # every commit here carries, so it is allowed before the shape test runs.
    if [ "$3" = "$GIT_IDENTITY_EMAIL" ]; then
        return 0
    fi
    if _why=$(git_identity_maintainer_shaped "$3" "$2"); then
        bad="$bad
  $(printf '%.12s' "$1") $2 <$3>: $_why, and a contributor is never the maintainer"
        return 0
    fi
    if identity_allowed "$3" "$2"; then
        return 0
    fi
    bad="$bad
  $(printf '%.12s' "$1") $2 <$3>"
}

# Author and committer both: this environment exports a committer identity of
# its own, which is exactly what the guard is for. Read through a file, so the
# refusals collected here survive the loop.
_log=$(mktemp)
trap 'rm -f "$_log"' EXIT
for _sha in $commits; do
    git log -1 --format='%H%x09%an%x09%ae%x09%cn%x09%ce' "$_sha" >> "$_log"
done
while IFS='	' read -r _sha _an _ae _cn _ce; do
    [ -n "$_sha" ] || continue
    refuse_identity "$_sha" "$_an" "$_ae"
    refuse_identity "$_sha" "$_cn" "$_ce"
done < "$_log"
rm -f "$_log"
trap - EXIT

if [ -n "$bad" ]; then
    echo "ci/push.sh: refusing to push, these commits do not carry the checked identity $GIT_IDENTITY_EMAIL:" >&2
    echo "$bad" >&2
    echo "ci/push.sh: rewrite them (git commit --amend --reset-author, or rebase) or pass the" >&2
    echo "ci/push.sh: addresses you have checked in PUSH_IDENTITY_ALLOW. The maintainer's own" >&2
    echo "ci/push.sh: name and address, and an address one or two edits from it, are never allowed." >&2
    exit 1
fi

want=$(git rev-parse HEAD)
git push "$remote" "$branch"

# Read the branch back in its own step. Through a pipe the check would take cut's exit status, so a
# failed ls-remote would read as "the branch is not there" and the check would pass unverified; and
# "if there is something and it is wrong" passes when there is nothing, which is the same hole.
if ! listed=$(git ls-remote "$remote" "refs/heads/$branch"); then
    echo "ci/push.sh: could not read $branch back from $remote, so the push is unverified" >&2
    exit 1
fi
got=$(printf '%s\n' "$listed" | cut -f1)
if [ -z "$got" ] || [ "$got" != "$want" ]; then
    echo "ci/push.sh: the remote's $branch is '${got:-missing}', not the $want that was verified" >&2
    exit 1
fi
echo "ci/push.sh: pushed $branch at $want, author and committer $GIT_IDENTITY_EMAIL"
