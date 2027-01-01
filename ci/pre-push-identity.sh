#!/bin/sh
# The identity guard, as a hook: a plain `git push` is refused too.
#
# ci/push.sh refuses a commit that carries anything but the checked identity, but it only runs when
# someone remembers to use it. On 1 January 2027 a commit was written with the agent's own address,
# ci/push.sh was not used, and a plain `git push` published it: a check you have to remember to
# route around is not a check. So the same rules run here, from a real pre-push hook, and the two
# paths refuse the same commits because both read ci/git-identity.sh.
#
# The rules are that file's: the maintainer's address is the checked identity, a recorded
# contributor is allowed, the platform's own senders are allowed, and the maintainer's name or an
# address one or two edits from his is never allowed however it is recorded.
#
#     sh ci/pre-push-identity.sh      with the pre-push lines on stdin
#     git push                        the same, through the hook ci/install-hooks.sh installs
set -eu
root=$(git rev-parse --show-toplevel)
cd "$root"
. "$root/ci/git-identity.sh"

ZERO=0000000000000000000000000000000000000000
allowed() {  # email name
    case " $GIT_IDENTITY_ALLOWED $GIT_IDENTITY_PLATFORM_SENDERS ${PUSH_IDENTITY_ALLOW:-} " in
        *" $1 "*) return 0 ;;
    esac
    case "$1" in *"[bot]"*) return 0 ;; esac
    case "${2:-}" in *"[bot]"*) return 0 ;; esac
    return 1
}

bad=""
refuse() {  # sha name email
    [ -n "$3" ] || { bad="$bad
  $(printf '%.12s' "$1") $2 <no address>"; return 0; }
    [ "$3" = "$GIT_IDENTITY_EMAIL" ] && return 0
    if _why=$(git_identity_maintainer_shaped "$3" "$2"); then
        bad="$bad
  $(printf '%.12s' "$1") $2 <$3>: $_why, and a contributor is never the maintainer"
        return 0
    fi
    allowed "$3" "$2" && return 0
    bad="$bad
  $(printf '%.12s' "$1") $2 <$3>"
}

commits=""
while IFS=' ' read -r _local_ref local_sha _remote_ref remote_sha; do
    [ -n "${local_sha:-}" ] || continue
    [ "$local_sha" = "$ZERO" ] && continue
    if [ "${remote_sha:-$ZERO}" = "$ZERO" ]; then
        # A branch the remote does not have yet: the commits it brings are the ones no remote holds.
        _range=$(git rev-list "$local_sha" --not --remotes 2>/dev/null || true)
        [ -n "$_range" ] || _range=$(git rev-list -n 200 "$local_sha")
    else
        _range=$(git rev-list "$remote_sha..$local_sha")
    fi
    commits="$commits
$_range"
done

for _sha in $commits; do
    _line=$(git log -1 --format='%H%x09%an%x09%ae%x09%cn%x09%ce' "$_sha" 2>/dev/null || true)
    [ -n "$_line" ] || continue
    _an=$(printf '%s' "$_line" | cut -f2); _ae=$(printf '%s' "$_line" | cut -f3)
    _cn=$(printf '%s' "$_line" | cut -f4); _ce=$(printf '%s' "$_line" | cut -f5)
    refuse "$_sha" "$_an" "$_ae"
    refuse "$_sha" "$_cn" "$_ce"
done

if [ -n "$bad" ]; then
    echo "pre-push: refusing the push, these commits do not carry the checked identity $GIT_IDENTITY_EMAIL:" >&2
    echo "$bad" >&2
    echo "pre-push: rewrite them (git commit --amend --reset-author) or pass the addresses you have" >&2
    echo "pre-push: checked in PUSH_IDENTITY_ALLOW. ci/push.sh applies the same rule." >&2
    exit 1
fi
exit 0
