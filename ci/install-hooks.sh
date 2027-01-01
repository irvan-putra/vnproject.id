#!/bin/sh
# Install this repository's git hooks from cetakan, at the version ci/hooks.pin
# names: one place holds the hook, and every repository carries only this
# installer and that one line.
#
#     sh ci/install-hooks.sh
#
# It fetches the hook at the pinned full sha, checks its sha256 against the
# digest the line carries, and installs it only on a match. The names git runs
# are wrappers around the fetched files: cetakan's hook first, then this
# repository's own identity guard, ci/pre-push-identity.sh, which every
# repository carries (patuh's guard copies, synced by tools/sync_push_guard.py).
# On 1 January 2027 a commit carried the agent's address, ci/push.sh printed its
# refusal and was not used, and a plain `git push` published it, because the
# identity guard lived in ci/push.sh and the hook did not ask for it. A guard that
# only runs where someone remembered to route through it is not a guard. If it cannot fetch,
# or the digest does not match, it fails and says the clone has no hook: it never
# exits 0 having installed nothing, because that is a hook that looks installed
# and is not.
#
# CI is the one place it installs nothing and says so: no job commits from a
# working clone, so a hook there protects nothing, and fetching one makes every
# job depend on raw.githubusercontent.com. On 2026-12-27 four 503s from that CDN
# failed npm ci and took the golden-path walk down before it ran. The pin is
# still parsed first, so a malformed pin is still red everywhere.
#
# If cetakan is ever rewritten, the pinned sha stops existing and this fails
# loudly until the pin is moved. That is the accepted cost of having one copy.
set -eu
root=$(git rev-parse --show-toplevel)
cd "$root"
pin=ci/hooks.pin
if [ ! -f "$pin" ]; then
    echo "install-hooks: $pin is missing, so there is nothing to install" >&2
    exit 1
fi
line=$(head -n 1 "$pin")
ref=$(printf '%s' "$line" | sed -n 's/.*REF=\([0-9a-f]\{40\}\).*/\1/p')
pre=$(printf '%s' "$line" | sed -n 's/.*PRE_COMMIT=\([0-9a-f]\{64\}\).*/\1/p')
push=$(printf '%s' "$line" | sed -n 's/.*PRE_PUSH=\([0-9a-f]\{64\}\).*/\1/p')
if [ -z "$ref" ] || [ -z "$pre" ] || [ -z "$push" ]; then
    echo "install-hooks: $pin does not name a ref and two digests on its first line" >&2
    echo "install-hooks: the line reads REF=<40 hex> PRE_COMMIT=<64 hex> PRE_PUSH=<64 hex>" >&2
    exit 1
fi

# No hook in CI, and no network call to find that out. GitHub Actions sets CI and
# GITHUB_ACTIONS; either one is enough.
if [ "${CI:-}" = "true" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "install-hooks: CI, so nothing is installed here and nothing is fetched"
    exit 0
fi

dest="$root/.git/cetakan-hooks"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

digest() {  # path
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

fetch() {  # name expected-digest
    url="https://raw.githubusercontent.com/irvan-putra/cetakan/$ref/ci/hooks/$1"
    if command -v curl >/dev/null 2>&1; then
        ok=0; curl --fail --silent --show-error --location --retry 3 --max-time 60 "$url" -o "$tmp/$1" || ok=$?
    else
        ok=0; wget -q -O "$tmp/$1" "$url" || ok=$?
    fi
    if [ "$ok" -ne 0 ]; then
        echo "install-hooks: could not fetch $url" >&2
        echo "install-hooks: THIS CLONE HAS NO HOOK. If cetakan was rewritten, the pin in $pin" >&2
        echo "install-hooks: needs moving; otherwise check the network and run this again." >&2
        exit 1
    fi
    got=$(digest "$tmp/$1")
    if [ "$got" != "$2" ]; then
        echo "install-hooks: $1 does not match the digest $pin pins" >&2
        echo "install-hooks: expected $2, got $got; refusing to install it" >&2
        echo "install-hooks: THIS CLONE HAS NO HOOK." >&2
        exit 1
    fi
}

fetch pre-commit "$pre"
fetch pre-push "$push"

mkdir -p "$dest"
cp "$tmp/pre-commit" "$dest/cetakan-pre-commit"
cp "$tmp/pre-push" "$dest/cetakan-pre-push"
chmod 755 "$dest/cetakan-pre-commit" "$dest/cetakan-pre-push"

# The fetched hooks keep their own names and their pinned digests; the names git
# runs are these wrappers, so one hook directory holds cetakan's check and this
# repository's identity guard. A clone that has not been synced yet has no
# ci/pre-push-identity.sh: the wrapper then runs cetakan's hook alone rather than
# failing every push, and the patuh check names the missing copy.
cat > "$dest/pre-commit" <<'HOOK'
#!/bin/sh
# cetakan's pre-commit, and nothing of this repository's to add to it.
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec "$dir/cetakan-pre-commit" "$@"
HOOK

cat > "$dest/pre-push" <<'HOOK'
#!/bin/sh
# cetakan's pre-push, then this repository's identity guard, on the same lines: a
# push ci/push.sh would refuse is refused here too, whether or not anyone
# remembered to use ci/push.sh. The ref lines arrive on stdin once, so they are
# kept and handed to both hooks.
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
"$dir/cetakan-pre-push" "$@" < "$tmp" || exit $?
guard=$(git rev-parse --show-toplevel)/ci/pre-push-identity.sh
[ -f "$guard" ] || exit 0
exec sh "$guard" "$@" < "$tmp"
HOOK

chmod 755 "$dest/pre-commit" "$dest/pre-push"
git config --local core.hooksPath "$dest"

resolved=$(git config core.hooksPath 2>/dev/null || true)
if [ "$resolved" != "$dest" ]; then
    echo "install-hooks: installed into $dest, but git resolves core.hooksPath to" >&2
    echo "install-hooks: ${resolved:-nothing} in this environment, so the hooks will not run here." >&2
    echo "install-hooks: in an agent sandbox that is core.hooksPath=/dev/null set outside this" >&2
    echo "install-hooks: clone; CI still checks the same identity." >&2
fi
echo "install-hooks: installed pre-commit and pre-push from cetakan $ref"
if [ -f "$root/ci/pre-push-identity.sh" ]; then
    echo "install-hooks: the pre-push hook also runs this repository's ci/pre-push-identity.sh"
else
    echo "install-hooks: this clone carries no ci/pre-push-identity.sh, so the identity guard is not" >&2
    echo "install-hooks: installed; run patuh's tools/sync_push_guard.py on this clone" >&2
fi
