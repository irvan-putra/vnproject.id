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
# identity from the installed guard and then hands the push to that same guard, which refuses when
# any commit in the range carries an author or committer that is not one of the addresses the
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
# The rules live in the guard, and the guard is installed rather than copied: cetakan holds it, and
# sh ci/install-push-guard.sh writes it to this clone's hooks directory. Sourcing it here is what
# makes ci/push.sh and a plain `git push` refuse the same commits by the same rules, instead of two
# copies of the rules drifting apart. A clone with no guard is refused rather than pushed unchecked.
# --git-dir, not --git-path hooks: an agent sandbox sets core.hooksPath=/dev/null outside the
# clone, and --git-path hooks honours that, so the route would look for a guard that can never
# be installed. The installer writes to this same path.
guard=$(git rev-parse --git-dir)/hooks/pre-push
if [ ! -f "$guard" ]; then
    # One line, because the reader is mid-push and needs the command and the reason, not a
    # diagnosis: what to run, that it is once per clone, and what happens if it is skipped.
    echo "ci/push.sh: no guard installed in this clone, so run sh ci/install-push-guard.sh once (it fetches cetakan's guard) and push again - without it this push would go out unchecked" >&2
    exit 1
fi
GIT_IDENTITY_SET=1
. "$guard"

# --commit: make the commit here, with the identity the installed guard set and verified above,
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

# The commits this push carries are judged by the guard, on the same lines git hands a real
# pre-push hook: <local ref> <local sha> <remote ref> <remote sha>. A base of all zeroes is a branch
# the remote does not have yet, and the guard then judges the commits no remote already holds.
ZERO=0000000000000000000000000000000000000000
if printf '%s %s %s %s\n' "refs/heads/$branch" "$(git rev-parse HEAD)" \
        "refs/heads/$branch" "${base:-$ZERO}" | sh "$guard"; then
    :
else
    echo "ci/push.sh: the guard refused this push; nothing was sent" >&2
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
