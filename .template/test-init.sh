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

# Shims put first on PATH while init runs: a mktemp that always fails, since
# init must not need one, and a git that rejects `--exclude` as a git older
# than 2.42 does.
mkdir -p "$WORK/shims/nomktemp" "$WORK/shims/oldgit"
printf '#!/bin/sh\necho "mktemp: refused by test-init" >&2\nexit 1\n' > "$WORK/shims/nomktemp/mktemp"
real_git=$(command -v git)
cat > "$WORK/shims/oldgit/git" <<SH
#!/bin/sh
for a in "\$@"; do case "\$a" in --exclude*) echo "unknown option \$a" >&2; exit 129 ;; esac; done
exec "$real_git" "\$@"
SH
chmod +x "$WORK/shims/nomktemp/mktemp" "$WORK/shims/oldgit/git"

# run_init <clone> <log> <stdin> [shim dir]
run_init() {
    local d="$1" log="$2" input="$3" shim="${4:-$WORK/shims/nomktemp}"
    (cd "$d" && PATH="$shim:$PATH" ./.template/init-paper.sh "$d" <<< "$input" >"$log" 2>&1)
}

############  A fresh clone, history replaced  ##############################

start "fresh clone, history replaced"
t="$WORK/fresh"
fresh_clone "$t"
old=$(git -C "$t" rev-parse HEAD)
if ! run_init "$t" "$WORK/fresh.log" "${answers}y"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/fresh.log" >&2
fi
grep -q 'removed .*\.github/ \.template/' "$WORK/fresh.log" || fail "the summary leaves out .github/ or .template/"
grep -q PyYAML "$t/README.md" && fail "the paper's README asks for PyYAML"
grep -q 'split into its own document' "$t/README.md" && fail "the paper's README says the PDF splits the supplement"
grep -q 'tables/baseline.docx' "$t/README.md" || fail "the paper's README does not say how a table file is named"
for tool in pdftotext unzip curl; do
    grep -q "$tool" "$t/README.md" || fail "the paper's README does not list $tool"
done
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
for gone in .claude CHANGELOG.md .github .template; do
    [[ -e "$t/$gone" ]] && fail "$gone survives init"
done
grep -q '^# Writing this paper' "$t/CLAUDE.md" 2>/dev/null || fail "init wrote no CLAUDE.md about the paper"
[[ "$(wc -l < "$t/CLAUDE.md")" -le 20 ]] || fail "the paper's CLAUDE.md runs past 20 lines"
grep -q 'paper.yml. is the only settings file' "$t/CLAUDE.md" || fail "the paper's CLAUDE.md does not name paper.yml as the only settings file"
grep -q 'Never edit, add or delete anything under it' "$t/CLAUDE.md" || fail "the paper's CLAUDE.md does not forbid editing the engine"
check "make docx fails on the initialised paper" make -C "$t" docx
check "make lint fails on the initialised paper" make -C "$t" lint
c="$WORK/coauthor"
git clone -q --no-recurse-submodules "$t" "$c" && local_engine "$c"
check "a co-author's clone does not build" make -C "$c" docx

# The engine's suite compares with renderings recorded under one pandoc, so
# under another a paper can fail that comparison and nothing else. Anything
# beyond such failures, or a run that never reached its summary, is a failure.
suite_ran() {
    local out
    out=$(make -C "$1" check 2>&1) && return 0
    grep -q '^\[tests\] summary:' <<< "$out" || return 1
    ! grep '^\[tests\] FAIL' <<< "$out" | grep -qv 'output differs from the recorded rendering'
}

############  A document one level below the engine it shares  #############

start "a document whose engine is one level up"
L="$WORK/layout"
mkdir -p "$L/manuscript"
cp "$WORK/fresh/Makefile" "$WORK/fresh/paper.yml" "$WORK/fresh/main.md" "$WORK/fresh/references.bib" "$L/manuscript/"
ln -s "$WORK/fresh/engine" "$L/engine"
grep -q '^ENGINE := engine$' "$L/manuscript/Makefile" || fail "the Makefile has no 'ENGINE := engine' line"
awk '/^ENGINE := engine$/{ print "ENGINE := ../engine"; next } { print }' "$WORK/fresh/Makefile" > "$L/manuscript/Makefile"
for target in docx pdf submit lint; do
    check "make -C manuscript $target fails" make -C "$L/manuscript" "$target"
done
check "make -C manuscript check did not run the engine's suite" suite_ran "$L/manuscript"

############  The syntax table comes from the template's README  ############

start "the paper's README carries the template README's syntax table"
t="$WORK/table"
fresh_clone "$t"
awk '/^\| a Word paragraph style \|/ { print "| a row only this test writes | x |" } { print }' \
    "$t/README.md" > "$WORK/table.readme" && cat "$WORK/table.readme" > "$t/README.md"
gitq -C "$t" commit -qam 'a row in the syntax table'
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$t/README.md" > "$WORK/table.want"
if ! run_init "$t" "$WORK/table.log" "${answers}n"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/table.log" >&2
fi
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$t/README.md" > "$WORK/table.got"
grep -q '^| a row only this test writes |' "$WORK/table.got" || fail "a row added to the template's table is missing"
cmp -s "$WORK/table.want" "$WORK/table.got" || fail "the paper's table differs from the template's"

############  A tag of the author's own is refused  #########################

start "a tag on a commit no remote holds is refused"
t="$WORK/owntag"
fresh_clone "$t"
gitq -C "$t" commit -q --allow-empty -m 'my own work'
git -C "$t" tag mine
if run_init "$t" "$WORK/owntag.log" "${answers}y"; then
    fail "init accepted a tag the author made"
fi
grep -q 'refs/tags/mine' "$WORK/owntag.log" || fail "the refusal does not name refs/tags/mine"
grep -q 'refs/tags/v1' "$WORK/owntag.log" && fail "the refusal names the template's own tags"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "a refused init changed the working tree"

############  Every other refusal leaves the tree as it was  ################

# refused <name> <log text> <stdin> <setup command...>
refused() {
    local name="$1" expect="$2" input="$3"; shift 3
    start "refuses: $name"
    t="$WORK/refuse-$(printf '%s' "$name" | tr -c 'a-z0-9' '-')"
    fresh_clone "$t"
    (cd "$t" && "$@") >/dev/null 2>&1
    local before
    before=$(git -C "$t" status --porcelain; git -C "$t" stash list)
    if run_init "$t" "$t.log" "$input"; then
        fail "init did not refuse"
    fi
    grep -q "$expect" "$t.log" || { fail "the refusal does not say '$expect'"; sed 's/^/    /' "$t.log" >&2; }
    [[ "$(git -C "$t" status --porcelain; git -C "$t" stash list)" == "$before" ]] \
        || fail "a refused init changed the working tree"
}
refused "a branch of the author's" 'refs/heads/mine' "${answers}y" git branch mine
refused "a stash" 'refs/stash' "${answers}y" \
    bash -c 'echo x >> main.md && git -c commit.gpgsign=false stash -q'
refused "a dirty working tree" 'uncommitted changes' "${answers}y" \
    bash -c 'echo x >> main.md'
refused "a journal with no profile" "no journal profile 'nosuch'" \
    $'Title\nShort\nName\ne\no\nAff\nnosuch\nvancouver\ncollection\ny\n' true
refused "a citation style with no file" "no citation style 'nosuch'" \
    $'Title\nShort\nName\ne\no\nAff\naje\nnosuch\ncollection\ny\n' true
refused "an existing __paper_init branch" '__paper_init already exists' "${answers}y" \
    git branch __paper_init

############  Survived: a detached HEAD, and a git older than 2.42  #########

start "a detached HEAD is survived"
t="$WORK/detached"
fresh_clone "$t"
git -C "$t" checkout -q --detach
if ! run_init "$t" "$WORK/detached.log" "${answers}y"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/detached.log" >&2
fi
git -C "$t" symbolic-ref --quiet HEAD >/dev/null || fail "HEAD is still detached"
[[ "$(git -C "$t" rev-list --all --count)" -eq 1 ]] || fail "more than one commit reachable"

start "a git without for-each-ref --exclude"
t="$WORK/oldgit"
fresh_clone "$t"
if ! run_init "$t" "$WORK/oldgit.log" "${answers}y" "$WORK/shims/oldgit:$WORK/shims/nomktemp"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/oldgit.log" >&2
fi
[[ "$(git -C "$t" for-each-ref --format='%(refname)' refs)" == refs/heads/main ]] || fail "stray refs survive"
[[ "$(git -C "$t" rev-list --all --count)" -eq 1 ]] || fail "more than one commit reachable"

echo
if [[ $failures -gt 0 ]]; then
    echo "[test-init] $failures check(s) failed" >&2
    exit 1
fi
echo "[test-init] every case passed"
