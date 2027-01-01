#!/bin/sh
# Install the identity guard.
#
#     sh ci/install-push-guard.sh
#
# The guard exists once, in cetakan's ci/pre-push-identity.sh. A repository commits this installer
# and nothing else: no copy of the guard, no digest of it, no pin naming which version it has. The
# install fetches cetakan's current file and writes it to .git/hooks/pre-push, so a clone that runs
# this once is guarded, and a guard change reaches every repository that installs again without a
# commit in any of them (Irvan, 1 January 2027: a stamp "is still hash and pin", and comparing copies
# byte for byte "is also a recipe for disaster").
#
# It fetches, so it needs a network; the hook it installs does not, and a push never reaches out.
# Nothing here is silent about failing: a fetch that fails, or a body that is not the guard, leaves
# whatever hook was there untouched and exits non-zero, because a hook that looks installed and is not
# is worse than no hook.
set -eu
root=$(git rev-parse --show-toplevel)
cd "$root"
source_url=${PUSH_GUARD_URL:-https://raw.githubusercontent.com/irvan-putra/cetakan/main/ci/pre-push-identity.sh}
dest="$root/.git/hooks/pre-push"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
if ! curl -fsSL "$source_url" -o "$tmp"; then
    echo "install-push-guard: could not fetch $source_url, so no hook was installed" >&2
    echo "install-push-guard: the clone has no guard until this succeeds" >&2
    exit 1
fi
first=$(head -n 1 "$tmp")
if [ "$first" != "#!/bin/sh" ]; then
    echo "install-push-guard: what came back is not a shell script (first line: $first), so no hook was installed" >&2
    exit 1
fi
if ! grep -q 'pre-push: refusing the push' "$tmp"; then
    echo "install-push-guard: what came back does not carry the refusal, so no hook was installed" >&2
    exit 1
fi
install -m 755 "$tmp" "$dest"
echo "install-push-guard: installed $(wc -l < "$dest" | tr -d ' ') lines at $dest from $source_url"
