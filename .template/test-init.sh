#!/usr/bin/env bash
# test-init.sh — run init-paper.sh on throwaway clones of this working tree and
# check what it leaves behind.
#
# Each case clones the template, overlays the working tree on the clone and
# commits it there, so an uncommitted change to init is what gets tested and
# the clone is still clean, as init requires. The clone keeps the template's
# tags, as a clone from GitHub does, and its origin is set to the template's
# GitHub URL, so init treats it exactly as it treats a real user's clone.
#
# The engine comes from the local checkout rather than from GitHub, so the
# test needs no network except where `make lint` fetches its pinned linters.
# TEST_INIT_ENGINE names another engine repository to use instead.
#
# Exit codes: 0 every case passed, 1 a case failed.

set -uo pipefail

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
ENGINE_SRC=${TEST_INIT_ENGINE:-$SRC/engine}
UPSTREAM=https://github.com/lorenzoFabbri/paper-template.git

# An explicit template, because macOS mktemp ignores TMPDIR without one.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-init.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

failures=0
case_name=""
start() { case_name="$1"; echo "[test-init] $case_name"; }
fail() { echo "[test-init] FAIL $case_name: $*" >&2; failures=$((failures + 1)); }
check() { local what="$1"; shift; "$@" >/dev/null 2>&1 || fail "$what"; }

# Local commits in the clones are test scaffolding, not the author's work, so
# they are neither signed nor run through hooks.
gitq() { git -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

# Point a repository's engine submodule at the local engine and check it out.
local_engine() {
    git -C "$1" config submodule.engine.url "$ENGINE_SRC"
    git -C "$1" -c protocol.file.allow=always submodule update --init -q
}

# Copy every tracked and untracked, non-ignored file of the working tree except
# the engine into $1, deleting first whatever the working tree has deleted.
overlay() {
    local dest="$1" f
    (cd "$dest" && git ls-files -z | { grep -zvx engine || true; } | xargs -0 rm -f)
    (cd "$SRC" && git ls-files -z --cached --others --exclude-standard) |
        while IFS= read -r -d '' f; do
            [[ "$f" == engine || ! -e "$SRC/$f" ]] && continue
            printf '%s\0' "$f"
        done |
        tar -C "$SRC" --null -T - -cf - | tar -C "$dest" -xf -
}

# A clone of the template as a user receives it, carrying the working tree.
fresh_clone() {
    local d="$1"
    git clone -q --no-recurse-submodules "$SRC" "$d"
    git -C "$d" branch -M main
    git -C "$d" remote set-url origin "$UPSTREAM"
    local_engine "$d"
    overlay "$d"
    gitq -C "$d" add -A
    gitq -C "$d" diff --cached --quiet || gitq -C "$d" commit -qm 'working tree under test'
}

answers=$'Title\nShort\nName\nname@example.org\n0000-0002-1825-0097\nAffiliation\naje\nvancouver\ncollection\n'

############  A fresh clone, history replaced  ##############################

start "fresh clone, history replaced"
t="$WORK/fresh"
fresh_clone "$t"
old=$(git -C "$t" rev-parse HEAD)
if ! (cd "$t" && ./.template/init-paper.sh "$t" <<< "${answers}y" >"$WORK/fresh.log" 2>&1); then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/fresh.log" >&2
fi
git -C "$t" cat-file -e "$old^{commit}" 2>/dev/null && fail "the template's commit survives"
[[ "$(git -C "$t" rev-list --all --count)" -eq 1 ]] || fail "more than one commit reachable"
[[ "$(git -C "$t" cat-file --batch-all-objects --batch-check='%(objecttype)' | grep -c '^commit$')" -eq 1 ]] \
    || fail "more than one commit object in the store"
git -C "$t" for-each-ref --format='%(refname)' refs | grep -qvxF refs/heads/main \
    && fail "refs besides main survive"
[[ -z "$(git -C "$t" remote)" ]] || fail "the template's origin survives"
check "engine is no longer a gitlink" bash -c "git -C '$t' ls-tree HEAD engine | grep -q '^160000 commit '"
check ".gitmodules lost branch = release" bash -c "git -C '$t' cat-file -p HEAD:.gitmodules | grep -q 'branch = release'"
check "the engine pin moved" bash -c "git -C '$t' submodule status | grep -q '^ [0-9a-f]\{40\} engine'"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "working tree not clean after init"
grep -q template-init "$t/Makefile" && fail "the init block survives in the Makefile"
grep -n PHONY "$t/Makefile" | grep -qw init && fail "init is still declared phony"
for gone in CLAUDE.md .claude CHANGELOG.md .github .template; do
    [[ -e "$t/$gone" ]] && fail "$gone survives init"
done
check "make docx fails on the initialised paper" make -C "$t" docx
check "make lint fails on the initialised paper" make -C "$t" lint
c="$WORK/coauthor"
git clone -q --no-recurse-submodules "$t" "$c" && local_engine "$c"
check "a co-author's clone does not build" make -C "$c" docx

############  A tag of the author's own is refused  #########################

start "a tag on a commit no remote holds is refused"
t="$WORK/owntag"
fresh_clone "$t"
gitq -C "$t" commit -q --allow-empty -m 'my own work'
git -C "$t" tag mine
if (cd "$t" && ./.template/init-paper.sh "$t" <<< "${answers}y" >"$WORK/owntag.log" 2>&1); then
    fail "init accepted a tag the author made"
fi
grep -q 'refs/tags/mine' "$WORK/owntag.log" || fail "the refusal does not name refs/tags/mine"
grep -q 'refs/tags/v1' "$WORK/owntag.log" && fail "the refusal names the template's own tags"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "a refused init changed the working tree"

echo
if [[ $failures -gt 0 ]]; then
    echo "[test-init] $failures check(s) failed" >&2
    exit 1
fi
echo "[test-init] every case passed"
