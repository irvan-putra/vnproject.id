#!/bin/sh
# Point this clone's hooks at ci/hooks, so the identity check runs on every push.
#
#     ci/install-hooks.sh
#
# Run once per clone, from the repository root or anywhere inside it. It sets
# core.hooksPath in this clone's config and prints what it set. Nothing is
# written outside the clone, and nothing is copied into .git/hooks: the hook
# lives in ci/hooks, so it is versioned with the rest of ci and reviewed like it.
set -eu

root=$(git rev-parse --show-toplevel)
cd "$root"

for _hook in ci/hooks/pre-commit ci/hooks/pre-push; do
    if [ ! -f "$_hook" ]; then
        echo "ci/install-hooks.sh: $_hook is missing" >&2
        exit 1
    fi
    chmod +x "$_hook" 2>/dev/null || true
done

git config --local core.hooksPath ci/hooks
# Read back what this clone stores, not what git resolves: a command-line or
# global core.hooksPath can still override it, and saying so beats pretending.
echo "ci/install-hooks.sh: this clone's core.hooksPath is $(git config --local core.hooksPath)"
_resolved=$(git config core.hooksPath 2>/dev/null || true)
if [ "$_resolved" != "ci/hooks" ]; then
    echo "ci/install-hooks.sh: warning, git currently resolves core.hooksPath to ${_resolved:-nothing}," >&2
    echo "ci/install-hooks.sh: so the hook will not run until that override is removed" >&2
fi
echo "ci/install-hooks.sh: $(ls ci/hooks | tr '\n' ' ')"
echo "ci/install-hooks.sh: next, in this shell, run '. ci/git-identity.sh' so a commit here is authored as the maintainer"
