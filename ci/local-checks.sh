#!/bin/sh
# The local, deterministic half of patuh's rules, as commands hk calls.
#
#     sh ci/local-checks.sh <identity|guards|pins|files>
#
# Each one exits non-zero with one line saying what is wrong. Nothing here reads
# the network: the references the guards and the pin are checked against live in
# ci/guards.pin, written when the sync tool last ran, so a slow or broken server
# can never turn a green repository red. A real mismatch still fails.
set -eu
root=$(git rev-parse --show-toplevel)
cd "$root"
maintainer_email=$(sed -n 's/^M:[[:space:]]*[^<]*<\([^>]*\)>.*/\1/p' MAINTAINERS | head -n 1)

fail() { echo "local-checks: $1" >&2; exit 1; }

pinned() {  # name
    sed -n "s/^$1=//p" ci/guards.pin | head -n 1
}

addresses() {  # field letters; the addresses those fields carry, across the identity files
    for f in MAINTAINERS CONTRIBUTORS; do
        [ -f "$f" ] || continue
        for k in "$@"; do
            sed -n "s/^$k:[[:space:]]*[^<]*<\([^>]*\)>.*/\1/p" "$f"
        done
    done | sort -u
}

in_addresses() {  # address, list
    printf '%s\n' "$2" | grep -qxF "$1"
}

commits_this_run_is_about() {
    # The pushed range on a push, the pull request's own head on a pull request. A run that
    # cannot say which commits it looked at fails: passing without knowing is the defect this
    # check exists to catch.
    if [ -n "${CHECKS_HEAD:-}" ]; then
        git cat-file -e "${CHECKS_HEAD}^{commit}" 2>/dev/null \
            || fail "CHECKS_HEAD=$CHECKS_HEAD is not a commit here, so this run cannot say which commits it is about"
        case "${CHECKS_BASE:-}" in
            ""|0000000000000000000000000000000000000000)
                echo "$CHECKS_HEAD" ;;
            *)
                if git cat-file -e "${CHECKS_BASE}^{commit}" 2>/dev/null; then
                    echo "${CHECKS_BASE}..${CHECKS_HEAD}"
                else
                    # The push named a parent this clone does not have. Re-authoring and rebasing
                    # are standing policy here, and another push can land between the run starting
                    # and this step, so the range is gone through no fault of the commits being
                    # published. Read the pushed commit alone instead: it still has to carry a
                    # recorded identity, which is the thing this check exists for, and a commit
                    # with an invented identity still fails. The same fallback is in the identity
                    # guard workflow, so the two cannot disagree (main, 31 December 2026).
                    echo "$CHECKS_HEAD"
                fi ;;
        esac
    elif [ -n "${GITHUB_ACTIONS:-}" ]; then
        fail "CHECKS_HEAD is not set, so this run cannot say which commits it is about"
    else
        echo HEAD   # a run at a keyboard is about the tip
    fi
}

identity() {
    [ -n "$maintainer_email" ] || fail "MAINTAINERS names no address"
    # the identity git would write now
    for field in GIT_AUTHOR_IDENT GIT_COMMITTER_IDENT; do
        got=$(git var "$field" | sed -n 's/.*<\(.*\)>.*/\1/p')
        [ "$got" = "$maintainer_email" ] || fail "$field would be $got, and the repository's address is $maintainer_email"
    done
    # The addresses a commit here may carry: the people the identity files record (M: in
    # MAINTAINERS, E: in CONTRIBUTORS) and the automation they declare (A:). A commit by an
    # address in neither list fails, however plausible the address looks.
    humans=$(addresses M E)
    automation=$(addresses A)
    range=$(commits_this_run_is_about)
    case $range in
        *..*) list=$(git rev-list "$range") ;;
        *)    list=$(git rev-list -n 1 "$range") ;;
    esac
    [ -n "$list" ] || fail "the range $range names no commits, which cannot be right"
    for c in $list; do
        set -- $(git log -1 --format='%ae %ce' "$c")
        short=$(git rev-parse --short "$c")
        in_addresses "$1" "$humans" || in_addresses "$1" "$automation" \
            || fail "commit $short is authored by $1, which is in neither the people nor the automation in MAINTAINERS and CONTRIBUTORS"
        in_addresses "$2" "$humans" || in_addresses "$2" "$automation" \
            || fail "commit $short is committed by $2, which is in neither the people nor the automation in MAINTAINERS and CONTRIBUTORS"
    done
    echo "identity: every commit in $range is authored and committed by a declared identity"
}

guards() {
    for f in ci/push.sh ci/record-contributor.py; do
        [ -f "$f" ] || fail "$f is missing, so the guard copies are not here"
    done
    [ -f ci/guards.pin ] || fail "ci/guards.pin is missing, so there is nothing to compare the guard copies against"
    for pair in push.sh:PUSH; do
        file="ci/${pair%%:*}"
        want=$(pinned "${pair##*:}")
        printf '%s' "$want" | grep -q '^[0-9a-f]\{64\}$' \
            || fail "ci/guards.pin has no ${pair##*:}=<64 hex> line"
        got=$(sha256sum "$file" | cut -d' ' -f1)
        [ "$got" = "$want" ] \
            || fail "$file does not match the hash pinned in ci/guards.pin, so it has drifted from patuh's copy"
    done
    echo "guards: push.sh matches the hash pinned in ci/guards.pin; the identity guard is\n    fetched by ci/install-push-guard.sh and checked by cetakan's identity workflow, not by a pin"
}

pins() {
    [ -f ci/hooks.pin ] || fail "ci/hooks.pin is missing"
    line=$(head -n 1 ci/hooks.pin)
    printf '%s' "$line" | grep -q 'REF=[0-9a-f]\{40\} PRE_COMMIT=[0-9a-f]\{64\} PRE_PUSH=[0-9a-f]\{64\}' \
        || fail "ci/hooks.pin is not REF=<40 hex> PRE_COMMIT=<64 hex> PRE_PUSH=<64 hex>"
    want=$(pinned HOOKS)
    [ -n "$want" ] || fail "ci/guards.pin has no HOOKS= line"
    [ "$line" = "$want" ] \
        || fail "this repository's pin is not the one ci/guards.pin records: the installer here would fetch a different hook"
    echo "pins: ci/hooks.pin is the line ci/guards.pin records, field for field"
}

files() {
    for f in AI-DECLARATION.md README.md LICENSE MAINTAINERS CONTRIBUTORS; do
        [ -f "$f" ] || fail "$f is missing"
    done
    grep -qi 'ai' AI-DECLARATION.md || fail "AI-DECLARATION.md does not mention AI"
    echo "files: the disclosure, licence and maintainer files are here"
}

case "${1:-}" in
    identity|guards|pins|files) "$1" ;;
    *) fail "usage: sh ci/local-checks.sh <identity|guards|pins|files>" ;;
esac
