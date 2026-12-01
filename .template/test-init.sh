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
# TEST_INIT_ENGINE names another engine repository to use instead; every case
# pins its current commit.
#
# Exit codes: 0 every case passed, 1 a case failed.

set -uo pipefail

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
ENGINE_SRC=${TEST_INIT_ENGINE:-$SRC/engine}
UPSTREAM=https://github.com/lorenzoFabbri/paper-template.git

# An explicit template, because macOS mktemp ignores TMPDIR without one.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-init.XXXXXX")
# TEST_INIT_KEEP=1 keeps the clones for inspection and prints where they are.
if [[ -n "${TEST_INIT_KEEP:-}" ]]; then
    trap 'echo "[test-init] kept $WORK"' EXIT
else
    trap 'rm -rf "$WORK"' EXIT
fi

failures=0
case_name=""
start() { case_name="$1"; echo "[test-init] $case_name"; }
fail() { echo "[test-init] FAIL $case_name: $*" >&2; failures=$((failures + 1)); }
check() { local what="$1"; shift; "$@" >/dev/null 2>&1 || fail "$what"; }
# same_comments <template paper.yml> <written paper.yml>: the two hold the same
# comment and blank lines in the same order, apart from the results-file line,
# which a study document has switched on.
same_comments() {
    diff <(grep -E '^ *(#|$)' "$1" | grep -v 'results-file: ') \
         <(grep -E '^ *(#|$)' "$2" | grep -v 'results-file: ') >/dev/null
}
# make lint exits 0 on a yamllint warning, so its output is read as well.
lint_clean() {
    local out
    out=$(make -C "$1" lint 2>&1) || return 1
    ! grep -E '(warning|error) ' <<<"$out" >/dev/null
}
# A grep that ends a pipe reads its whole input, with >/dev/null rather than
# -q: grep -q exits at the first match, and under pipefail the writer's
# broken pipe would then decide the check.

# Every commit made here, init's own included, is throwaway, so none is signed
# or run through hooks, and the developer's own signing or hook set-up cannot
# fail a case. GIT_CONFIG_COUNT reaches each git this script and init start,
# and overrides the global and repository configuration.
# init.defaultBranch is fixed too, since init names a detached clone's branch
# after it. A case adds keys from index 3 with GIT_CONFIG_COUNT raised.
export GIT_CONFIG_COUNT=3 \
    GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=false \
    GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=/dev/null \
    GIT_CONFIG_KEY_2=init.defaultBranch GIT_CONFIG_VALUE_2=main

# Point a repository's engine submodule at the local engine and check it out.
local_engine() {
    git -C "$1" config submodule.engine.url "$ENGINE_SRC"
    git -C "$1" -c protocol.file.allow=always submodule update --init -q
}

# The engine the working tree has checked out, which is the pin under test even
# before a bump is committed.
engine_under_test=$(git -C "$ENGINE_SRC" rev-parse HEAD)

# Copy every tracked and untracked, non-ignored file of the working tree except
# the engine into $1, after removing every file $1 tracks, so a file the
# working tree has deleted does not survive.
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
# fresh_clone <dir> [no-engine]: the second argument leaves engine/ empty, as
# a clone without --recurse-submodules does.
fresh_clone() {
    local d="$1"
    git clone -q --no-recurse-submodules "$SRC" "$d"
    git -C "$d" branch -M main
    git -C "$d" remote set-url origin "$UPSTREAM"
    if [[ "${2:-}" != no-engine ]]; then
        local_engine "$d"
        git -C "$d/engine" checkout -q "$engine_under_test"
    fi
    overlay "$d"
    git -C "$d" add -A
    git -C "$d" diff --cached --quiet || git -C "$d" commit -qm 'working tree under test'
    # In a clone from GitHub the branch is where the remote's is.
    git -C "$d" update-ref refs/remotes/origin/main HEAD
}

# The answers for one document, in the order init asks them, and the same
# preceded by the layout question init asks at a repository's root.
doc_answers=$'Title\nShort\nName\nname@example.org\n0000-0002-1825-0097\nAffiliation\naje\nvancouver\ncollection\n'
answers=$'paper\n'"$doc_answers"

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

# The command a failed init printed to restore the template, run as printed.
run_restore() {
    local cmd
    cmd=$(sed -n 's/^\[init\] *\(git -C .* checkout -f .*\)$/\1/p' "$1")
    if [[ -z "$cmd" ]]; then
        fail "the failure does not print the checkout that restores the template"
        sed 's/^/    /' "$1" >&2
        return
    fi
    eval "$cmd" >/dev/null 2>&1 || fail "the printed checkout does not run"
}

# The Makefile a document keeps, as the engine's document.mk documents it, with
# ENGINE set to $1.
engine_makefile() {
    # shellcheck disable=SC2016  # make's $(ENGINE), matched literally
    sed -n '/^#     ENGINE := engine$/,/^#     include \$(ENGINE)\/document.mk$/p' "$ENGINE_SRC/document.mk" |
        sed -e 's/^#     //' -e "s|^ENGINE := engine\$|ENGINE := $1|"
}
[[ "$(engine_makefile engine | wc -l)" -eq 5 ]] \
    || { echo "[test-init] the engine's document.mk documents no five-line Makefile" >&2; exit 1; }

# The text of the template's README that init carries into the README it
# writes: template_text paragraph <opening words> is the paragraph that begins
# with them, template_text section <heading> the lines under the heading up to
# the next heading, without leading or trailing blank lines.
template_text() {
    case "$1" in
        paragraph) awk -v p="$2" 'index($0, p) == 1 { print; exit }' "$SRC/README.md" ;;
        section) awk -v h="$2" 'f && /^#+ / { exit } f && (n || NF) { n++; print } $0 == h { f = 1 }' "$SRC/README.md" ;;
    esac
}
# Carried into a paper's README and a study's alike. A study's README words
# its own opening paragraphs for a folder per document, so only a paper's
# carries the README's first two paragraphs under Write as well.
shared_text=('paragraph:Figures are files you drop in' 'paragraph:Numbering is automatic'
             'section:### Authors and affiliations'
             'section:### Numbers from the analysis' 'paragraph:Every build stops rather than print'
             'section:## Revision, and the Word problem' 'section:## Requirements')
paper_text=('paragraph:Prose lives in ' 'paragraph:Metadata and settings live in' "${shared_text[@]}")
# carries_text <readme> <whose> <kind:words>...: the README holds each text
# exactly as the template's README has it.
carries_text() {
    local readme="$1" whose="$2" body want spec; shift 2
    body=$(cat "$readme")
    for spec in "$@"; do
        want=$(template_text "${spec%%:*}" "${spec#*:}")
        if [[ -z "$want" ]]; then
            fail "the template's README has no ${spec%%:*} '${spec#*:}'"
        elif [[ "$body" != *"$want"* ]]; then
            fail "$whose README does not carry the template README's ${spec%%:*} '${spec#*:}' as it stands"
        fi
    done
}

# run_init <clone> <log> <stdin> [shim dir]
run_init() {
    local d="$1" log="$2" input="$3" shim="${4:-$WORK/shims/nomktemp}"
    (cd "$d" && PATH="$shim:$PATH" ./.template/init-paper.sh "$d" <<< "$input" >"$log" 2>&1)
}

# run_init_tty <clone> <log> <answer>...: init on a pseudo-terminal, as a
# person runs it, typing each answer when a prompt appears. A prompt is output
# that ends in ": " with nothing more arriving for half a second.
run_init_tty() {
    local d="$1" log="$2"; shift 2
    PATH="$WORK/shims/nomktemp:$PATH" python3 - "$d" "$log" "$@" <<'PY'
import os, pty, select, sys
d, log, answers = sys.argv[1], sys.argv[2], sys.argv[3:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(d)
    os.execv("./.template/init-paper.sh", ["init-paper.sh", d])
out = pending = b""
while True:
    if not select.select([fd], [], [], 60)[0]:
        break
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    out += data
    pending += data
    if pending.endswith(b": ") and answers and not select.select([fd], [], [], 0.5)[0]:
        os.write(fd, answers.pop(0).encode() + b"\n")
        pending = b""
status = os.waitpid(pid, 0)[1]
open(log, "wb").write(out)
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1)
PY
}

# run_init with commit signing on and a signing program that always fails, so
# init's commit fails.
run_init_nosign() {
    GIT_CONFIG_COUNT=6 \
        GIT_CONFIG_KEY_3=commit.gpgsign GIT_CONFIG_VALUE_3=true \
        GIT_CONFIG_KEY_4=gpg.format GIT_CONFIG_VALUE_4=openpgp \
        GIT_CONFIG_KEY_5=gpg.program GIT_CONFIG_VALUE_5="$(command -v false)" \
        run_init "$@"
}

############  The README names the engine the template pins  ###############

# A study adds its engine by the README's commands, so the tag they check out
# must be the release this template is tested against.
start "the README checks out the engine release the template pins"
pin=$(git -C "$SRC" ls-files --stage engine | awk '{ print $2 }')
named=$(sed -n 's/^git -C engine checkout \(v[0-9][0-9.]*\)$/\1/p' "$SRC/README.md")
if [[ -z "$named" ]]; then
    fail "the README has no 'git -C engine checkout <tag>' line"
elif [[ "$(git -C "$SRC/engine" rev-parse -q --verify "refs/tags/$named^{commit}")" != "$pin" ]]; then
    fail "the README checks out $named, but the template pins $pin"
fi

############  A fresh clone, history replaced  ##############################

start "fresh clone, history replaced"
t="$WORK/fresh"
fresh_clone "$t"
old=$(git -C "$t" rev-parse HEAD)
if ! run_init "$t" "$WORK/fresh.log" "${answers}y"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/fresh.log" >&2
fi
grep -q 'removed .*\.github/ \.template/' "$WORK/fresh.log" || fail "the summary leaves out .github/ or .template/"
# A paper at its repository's root owns that repository, so it keeps every
# file a repository needs, the engine's gitlink and .gitmodules included.
want=$(printf '%s\n' .gitignore .gitmodules CLAUDE.md Makefile README.md checklists/.gitkeep \
           engine figures/.gitkeep main.md paper.yml references.bib tables/.gitkeep | LC_ALL=C sort)
got=$(git -C "$t" ls-files | LC_ALL=C sort)
[[ "$got" == "$want" ]] || { fail "the paper does not hold exactly the files of a paper"; diff <(echo "$want") <(echo "$got") | sed 's/^/    /' >&2; }
carries_text "$t/README.md" "the paper's" "${paper_text[@]}"
grep -q PyYAML "$t/README.md" && fail "the paper's README asks for PyYAML"
grep -q 'split into its own document' "$t/README.md" && fail "the paper's README says the PDF splits the supplement"
grep -q 'tables/baseline.docx' "$t/README.md" || fail "the paper's README does not say how a table file is named"
grep -qx '  # results-file: results/results.json' "$t/paper.yml" \
    || fail "the paper's results-file example does not point inside the paper"
# The comments of paper.yml say what each setting does, and live in the
# template's file alone: init fills that file in.
same_comments "$SRC/paper.yml" "$t/paper.yml" \
    || fail "the paper.yml init writes does not carry the template's comments line for line"
# Every commented example in paper.yml is valid for the pinned engine: switched
# on, the paper still lints, builds both outputs, and reads as written.
e="$WORK/examples"
git clone -q --no-recurse-submodules "$t" "$e" && local_engine "$e"
sed -E 's/^( *)# ( *(- )?[a-z][a-z-]*:( .*)?)$/\1\2/' "$t/paper.yml" > "$e/paper.yml"
check "the paper.yml examples, switched on, do not lint cleanly" lint_clean "$e"
check "the paper.yml examples, switched on, stop make docx" make -C "$e" docx
check "the paper.yml examples, switched on, stop make pdf" make -C "$e" pdf
[[ "$(yq -r '[.build.line-spacing, .build.placement.tables, .zotero.client, (.author | length), (.institute | length)] | join(" ")' "$e/paper.yml")" == "double end jurism 2 2" ]] \
    || fail "paper.yml lacks an example: layout, placement, Zotero client, second author or affiliation"
# The default style is numeric, under which the build stops on an in-text @key.
grep -qF 'Name et al. [@key]' "$t/README.md" \
    || fail "the paper's README does not say how to name an author under a numeric style"
grep -qF 'Name et al. [@key]' "$t/paper.yml" \
    || fail "the paper.yml init writes does not say how to name an author under a numeric style"
# Opening Zotero's document preferences does not stop a style download, since
# Zotero checks the style before it shows them; installing the CSL file does.
grep -q 'Add from File' "$t/README.md" || fail "the paper's README does not say to install the CSL file in Zotero"
make -n -C "$t" docx-live 2>&1 | grep -F 'Add from File' >/dev/null \
    || fail "make docx-live does not say to install the CSL file in Zotero"
# The engine answers a second make init in a paper; the template's own init
# recipe must not shadow it once init has run.
if ! out=$(make -C "$t" init 2>&1) || ! grep -F 'is already a document' <<<"$out" >/dev/null; then
    fail "make init in an initialised paper does not say it is already a document"
fi
for tool in pdftotext unzip curl; do
    grep -q "$tool" "$t/README.md" || fail "the paper's README does not list $tool"
done
git -C "$t" cat-file -e "$old^{commit}" 2>/dev/null && fail "the template's commit survives"
[[ "$(git -C "$t" rev-list --all --count)" -eq 1 ]] || fail "more than one commit reachable"
[[ "$(git -C "$t" cat-file --batch-all-objects --batch-check='%(objecttype)' | grep -c '^commit$')" -eq 1 ]] \
    || fail "more than one commit object in the store"
git -C "$t" for-each-ref --format='%(refname)' refs | grep -vxF refs/heads/main >/dev/null \
    && fail "refs besides main survive"
[[ -z "$(git -C "$t" remote)" ]] || fail "the template's origin survives"
check "engine is no longer a gitlink" bash -c "git -C '$t' ls-tree HEAD engine | grep '^160000 commit '"
check ".gitmodules lost branch = release" bash -c "git -C '$t' cat-file -p HEAD:.gitmodules | grep 'branch = release'"
check "the engine pin moved" bash -c "git -C '$t' submodule status | grep '^ [0-9a-f]\{40\} engine'"
[[ "$(git -C "$t" ls-tree HEAD engine | awk '{ print $3 }')" == "$engine_under_test" ]] \
    || fail "the commit's engine pin is not the one the clone had"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "working tree not clean after init"
[[ "$(cat "$t/Makefile")" == "$(engine_makefile engine)" ]] \
    || fail "the paper's Makefile is not the one the engine's document.mk documents"
for gone in .claude CHANGELOG.md .github .template; do
    [[ -e "$t/$gone" ]] && fail "$gone survives init"
done
grep -q '^# Writing this paper' "$t/CLAUDE.md" 2>/dev/null || fail "init wrote no CLAUDE.md about the paper"
[[ "$(wc -l < "$t/CLAUDE.md")" -le 20 ]] || fail "the paper's CLAUDE.md runs past 20 lines"
grep -q 'paper.yml. is the only settings file' "$t/CLAUDE.md" || fail "the paper's CLAUDE.md does not name paper.yml as the only settings file"
grep -q 'Never edit, add or delete anything under it' "$t/CLAUDE.md" || fail "the paper's CLAUDE.md does not forbid editing the engine"
check "make docx fails on the initialised paper" make -C "$t" docx
check "make lint fails or warns on the initialised paper" lint_clean "$t"
c="$WORK/coauthor"
git clone -q --no-recurse-submodules "$t" "$c" && local_engine "$c"
check "a co-author's clone does not build" make -C "$c" docx

# Whether main.pdf prints a References heading, then the list, before the
# supplement, and main.docx has the heading.
refs_before_supp() {
    local heading entry supp
    pdftotext "$c/build/main.pdf" "$WORK/refs.txt"
    heading=$(grep -n -m1 -x 'References' "$WORK/refs.txt" | cut -d: -f1)
    entry=$(grep -n -m1 'Doe J\. A work' "$WORK/refs.txt" | cut -d: -f1)
    supp=$(grep -n -m1 -x 'Supplementary Material' "$WORK/refs.txt" | cut -d: -f1)
    [[ -n "$heading" && -n "$entry" && -n "$supp" && "$heading" -lt "$entry" && "$entry" -lt "$supp" ]] \
        || fail "main.pdf does not print a References heading, then the list, before the supplement"
    unzip -p "$c/build/main.docx" word/document.xml | grep '>References<' >/dev/null \
        || fail "main.docx has no References heading"
}

# The skeleton's References section ends the main text with the list, and the
# engine puts it there too when a paper deletes that section.
start "the reference list comes before the supplement"
printf '@article{k1, author = {Doe, Jane}, title = {A work}, journal = {J Test}, year = {2020}}\n' > "$c/references.bib"
awk '/^# Methods$/ { print "The introduction cites [@k1].\n" } { print }' "$c/main.md" > "$WORK/refs.md"
printf '\n## Supplementary methods\n\nSupplementary text.\n' >> "$WORK/refs.md"
cat "$WORK/refs.md" > "$c/main.md"
if make -C "$c" pdf docx >"$WORK/refs.log" 2>&1; then
    refs_before_supp
else
    fail "a paper citing one work does not build"; sed 's/^/    /' "$WORK/refs.log" >&2
fi

start "the reference list comes before the supplement without the skeleton's section"
grep -q 'build puts a References heading and the list before the supplement' "$WORK/fresh/README.md" \
    || fail "the paper's README does not say where the list goes without a {#refs} div"
awk '/^# References \{\.unnumbered\}$/ { skip = 1; next } skip && /^# / { skip = 0 } !skip' \
    "$WORK/refs.md" > "$c/main.md"
grep -q '{#refs}' "$c/main.md" && fail "the test did not remove the skeleton's {#refs} div"
if make -C "$c" pdf docx >"$WORK/refs-fallback.log" 2>&1; then
    refs_before_supp
else
    fail "a paper with no {#refs} div does not build"; sed 's/^/    /' "$WORK/refs-fallback.log" >&2
fi
cat "$WORK/refs.md" > "$c/main.md"

# A section reference prints the heading's title, since no heading is numbered.
start "a section reference prints the heading's title"
grep -qF '@sec:methods' "$WORK/fresh/README.md" \
    || fail "the paper's README does not say how to refer to a section"
awk '/^# Methods$/ { print "# Methods {#sec:methods}"; next } /^# Results$/ { print; print "\nAs described in @sec:methods.\n"; next } { print }' \
    "$WORK/refs.md" > "$c/main.md"
if make -C "$c" docx >"$WORK/secref.log" 2>&1; then
    pandoc -t plain --wrap=none "$c/build/main.docx" | grep 'As described in Methods\.' >/dev/null \
        || fail "main.docx does not print the referenced heading's title"
else
    fail "a paper with a section reference does not build"; sed 's/^/    /' "$WORK/secref.log" >&2
fi
cat "$WORK/refs.md" > "$c/main.md"

# What the syntax table says of the default numeric style holds for the
# pinned engine: a bare in-text @key stops the build, the written name builds.
start "an author named in the text under the default numeric style"
cp "$c/main.md" "$WORK/narrative.keep"
awk '/^# Methods$/ { print "@k1 described the method.\n" } { print }' "$WORK/narrative.keep" > "$c/main.md"
if make -C "$c" docx >"$WORK/narrative.log" 2>&1; then
    fail "make docx builds an in-text @key under vancouver"
fi
grep -q '@k1' "$WORK/narrative.log" || fail "the stop does not name the in-text key"
awk '/^# Methods$/ { print "Doe et al. [@k1] described the method.\n" } { print }' "$WORK/narrative.keep" > "$c/main.md"
check "Name et al. [@key] does not build under vancouver" make -C "$c" docx
cat "$WORK/narrative.keep" > "$c/main.md"

# The engine's suite compares with renderings recorded under one pandoc, so
# under another a paper can fail that comparison and nothing else. Anything
# beyond such failures, or a run that never reached its summary, is a failure.
suite_ran() {
    local out
    out=$(make -C "$1" check 2>&1) && return 0
    grep -q '^\[tests\] summary:' <<< "$out" || return 1
    ! grep '^\[tests\] FAIL' <<< "$out" | grep -v 'output differs from the recorded rendering' >/dev/null
}
# suite_reached <folder> <engine>: make check in the folder would run that
# engine's test suite. The suite takes minutes, and the gate's own make check
# runs it, so it runs once here, at a study's root, and elsewhere make -n shows
# the command it would run.
suite_reached() {
    local cmd
    cmd=$(make -n -C "$1" check 2>/dev/null | grep -E 'tests/run-tests\.sh"?$') || return 1
    cmd=${cmd//\"/}
    cmd=${cmd#"${cmd%%[![:space:]]*}"}
    (cd "$1" && [[ -x "$cmd" ]] \
        && [[ "$(cd "$(dirname "$cmd")/.." && pwd -P)" == "$(cd "$2" && pwd -P)" ]])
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
check "make -C manuscript check did not run the engine's suite" suite_reached "$L/manuscript" "$L/engine"

############  The syntax table comes from the template's README  ############

start "the paper's README carries the template README's syntax table and paragraphs"
t="$WORK/table"
fresh_clone "$t"
awk '/^\| a Word paragraph style \|/ { print "| a row only this test writes | x |" }
     /^Every build stops rather than print/ { $0 = $0 " A sentence only this test writes." } { print }' \
    "$t/README.md" > "$WORK/table.readme" && cat "$WORK/table.readme" > "$t/README.md"
git -C "$t" commit -qam 'a row in the syntax table, a sentence in a paragraph'
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$t/README.md" > "$WORK/table.want"
before=$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)
if ! run_init "$t" "$WORK/table.log" "${answers}n"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/table.log" >&2
fi
# Declining the history replacement keeps history, refs and remotes, leaves
# what init wrote uncommitted, and says what is still to do.
[[ "$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)" == "$before" ]] \
    || fail "declining changed the history, refs or remotes"
[[ -n "$(git -C "$t" status --porcelain)" ]] || fail "declining left nothing to commit"
grep -q 'git add -A && git commit' "$WORK/table.log" || fail "declining does not say to commit"
grep -q 'repoint origin' "$WORK/table.log" || fail "declining does not say origin is still the template's"
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$t/README.md" > "$WORK/table.got"
grep -q '^| a row only this test writes |' "$WORK/table.got" || fail "a row added to the template's table is missing"
cmp -s "$WORK/table.want" "$WORK/table.got" || fail "the paper's table differs from the template's"
grep -qF 'A sentence only this test writes.' "$t/README.md" \
    || fail "a sentence added to a paragraph of the template's README is missing"

############  Init at a terminal  #########################################

# At a terminal a wrong journal or style is asked again, keeping the answers
# before it; a blank journal is none, and none is written as an empty key.
start "a wrong answer at a terminal is asked again"
t="$WORK/tty"
fresh_clone "$t"
if ! run_init_tty "$t" "$WORK/tty.log" paper Title Short Name e o Aff nosuch '' nosuch ama collection y; then
    fail "init exited non-zero"; tr -d '\r' < "$WORK/tty.log" | sed 's/^/    /' >&2
fi
grep -q "There is no journal profile 'nosuch'" "$WORK/tty.log" || fail "a wrong journal is not asked again"
grep -q "There is no citation style 'nosuch'" "$WORK/tty.log" || fail "a wrong style is not asked again"
[[ "$(yq -r '.build.journal + "|" + .build.csl + "|" + .title' "$t/paper.yml")" == '|ama|Title' ]] \
    || fail "the paper.yml does not hold a blank journal, the style answered second and the title answered first"

############  A tag of the author's own is refused  #########################

start "a tag on a commit no remote holds is refused"
t="$WORK/owntag"
fresh_clone "$t"
git -C "$t" commit -q --allow-empty -m 'my own work'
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
    before=$(git -C "$t" status --porcelain; git -C "$t" stash list; git -C "$t" diff)
    if run_init "$t" "$t.log" "$input"; then
        fail "init did not refuse"
    fi
    grep -q "$expect" "$t.log" || { fail "the refusal does not say '$expect'"; sed 's/^/    /' "$t.log" >&2; }
    [[ "$(git -C "$t" status --porcelain; git -C "$t" stash list; git -C "$t" diff)" == "$before" ]] \
        || fail "a refused init changed the working tree"
}
refused "a branch of the author's" 'refs/heads/mine' "${answers}y" git branch mine
refused "a stash" 'refs/stash' "${answers}y" \
    bash -c 'echo x >> main.md && git stash -q'
refused "a dirty working tree" 'uncommitted changes' "${answers}y" \
    bash -c 'echo x >> main.md'
refused "a journal with no profile" "no journal profile 'nosuch'" \
    $'paper\nTitle\nShort\nName\ne\no\nAff\nnosuch\nvancouver\ncollection\ny\n' true
refused "a citation style with no file" "no citation style 'nosuch'" \
    $'paper\nTitle\nShort\nName\ne\no\nAff\naje\nnosuch\ncollection\ny\n' true
start "refuses: a yq that is not mikefarah's"
mkdir -p "$WORK/shims/pyyq"
printf '#!/bin/sh\necho "yq 3.4.3"\n' > "$WORK/shims/pyyq/yq"
chmod +x "$WORK/shims/pyyq/yq"
t="$WORK/refuse-pyyq"
fresh_clone "$t"
if run_init "$t" "$t.log" "${answers}y" "$WORK/shims/pyyq:$WORK/shims/nomktemp"; then
    fail "init did not refuse"
fi
grep -F "needs mikefarah's yq" "$t.log" >/dev/null || fail "the refusal does not name the yq init needs"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "a refused init changed the working tree"
refused "an existing __paper_init branch" '__paper_init already exists' "${answers}y" \
    git branch __paper_init
refused "a layout that is neither paper nor study" 'answer paper or study' \
    $'thesis\n'"${doc_answers}y" true
refused "a document named after a folder the study keeps" "'engine' is a folder the study's root keeps" \
    $'study\nprotocol engine\n'"${doc_answers}y" true
refused "a document named after a target of the study's Makefile" "'help' is a target of the study's Makefile" \
    $'study\nprotocol help\n'"${doc_answers}y" true
refused "a document named after a folder that exists" "'protocol' already exists at the root" \
    $'study\nprotocol\n'"${doc_answers}y" bash -c 'mkdir protocol && touch protocol/notes.txt'
refused "a document name make cannot list" "'My' is not a document folder name" \
    $'study\nMy Doc\n'"${doc_answers}y" true
refused "the template's own development checkout" 'development checkout' "${answers}y" \
    git config paper-template.develop true
refused "no Makefile at the root" 'does not look like the template' "${answers}y" \
    bash -c 'git rm -q Makefile && git commit -qm "no Makefile"'
refused "an engine/ that is not a submodule" 'not an initialised submodule' "${answers}y" \
    rm -f engine/.git
refused "an engine pinned to a commit no remote holds" 'on no branch or tag' "${answers}y" \
    git -C engine commit -q --allow-empty -m 'unpublished'

# With no identity in any configuration, git would make one up from the user
# and host names; init refuses to commit under it.
start "refuses: an identity git would make up"
t="$WORK/noidentity"
fresh_clone "$t"
mkdir -p "$WORK/nohome"
if HOME="$WORK/nohome" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
       run_init "$t" "$WORK/noidentity.log" "${answers}y"; then
    fail "init did not refuse"
fi
grep -q 'set user.name and user.email' "$WORK/noidentity.log" \
    || { fail "the refusal does not ask for an identity"; sed 's/^/    /' "$WORK/noidentity.log" >&2; }
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "a refused init changed the working tree"

refused "a document named twice" "'protocol' is named twice" \
    $'study\nprotocol protocol\n'"${doc_answers}y" true

############  Survived: a detached HEAD, and a git older than 2.42  #########

# With a default branch name other than the clone's, the clone's own branch,
# whose commits the remote holds, must not be refused as the author's.
start "a detached HEAD is survived"
t="$WORK/detached"
fresh_clone "$t"
git -C "$t" checkout -q --detach
if ! GIT_CONFIG_VALUE_2=master run_init "$t" "$WORK/detached.log" "${answers}y"; then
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

############  A commit that fails is recoverable  ##########################

# The commit is the last step the printed checkout can undo: a signing key that
# is not available, here a signing program that always fails, must leave the
# template's history, refs and origin as they were.
start "a failed commit leaves the template recoverable"
t="$WORK/nosign"
fresh_clone "$t"
before=$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)
if run_init_nosign "$t" "$WORK/nosign.log" "${answers}y"; then
    fail "init succeeded although its commit could not be signed"
fi
run_restore "$WORK/nosign.log"
[[ "$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)" == "$before" ]] \
    || fail "the template's history, refs or origin changed"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "the printed checkout does not restore every file"

# A clone of a release tag is detached on a commit no local branch holds, and
# undoing a failed init must return there rather than to the newest release.
start "a failed commit on a detached HEAD restores the detached commit"
t="$WORK/nosign-detached"
fresh_clone "$t"
git -C "$t" checkout -q --detach
git -C "$t" branch -q -D main
before=$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref)
if run_init_nosign "$t" "$WORK/nosign-detached.log" "${answers}y"; then
    fail "init succeeded although its commit could not be signed"
fi
run_restore "$WORK/nosign-detached.log"
[[ "$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref)" == "$before" ]] \
    || fail "the printed checkout does not return to the detached commit"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "the printed checkout does not restore every file"

# A file a global ignore rule hides never reaches the commit. Init stops while
# the commit can still be undone, and the command it prints must leave nothing
# that would stop the next run, the __paper_init branch included.
start "a file the commit lacks leaves the template recoverable"
t="$WORK/excluded"
fresh_clone "$t"
printf 'paper.yml\n' > "$WORK/excluded.ignore"
before=$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)
if GIT_CONFIG_COUNT=4 GIT_CONFIG_KEY_3=core.excludesFile GIT_CONFIG_VALUE_3="$WORK/excluded.ignore" \
       run_init "$t" "$WORK/excluded.log" $'study\nmanuscript\nT\nS\nN\ne\no\nA\n\nvancouver\nc\ny\n'; then
    fail "init succeeded although manuscript/paper.yml did not reach the commit"
fi
grep -q 'manuscript/paper.yml did not reach the commit' "$WORK/excluded.log" \
    || fail "the refusal does not name manuscript/paper.yml"
run_restore "$WORK/excluded.log"
[[ "$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref; git -C "$t" remote -v)" == "$before" ]] \
    || fail "the template's history, refs or origin changed"
if ! run_init "$t" "$WORK/excluded-again.log" "${answers}y"; then
    fail "init refuses to run again after the printed restore"; sed 's/^/    /' "$WORK/excluded-again.log" >&2
fi

# Only the remotes that point at the template go, in either URL form; one of
# the author's stays, and the branch tracks no ref init deleted.
start "a remote of the author's survives"
t="$WORK/remotes"
fresh_clone "$t"
git -C "$t" remote set-url origin git@github.com:lorenzoFabbri/paper-template.git
git -C "$t" remote add mine https://example.invalid/me/my-paper.git
if ! run_init "$t" "$WORK/remotes.log" "${answers}y"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/remotes.log" >&2
fi
[[ "$(git -C "$t" remote)" == mine ]] || fail "the remotes left are not exactly the author's"
grep -q 'removed  the remotes that point at the template: origin' "$WORK/remotes.log" \
    || fail "init does not say it removed origin"

start "an origin of the author's is kept, and the README names it"
t="$WORK/ownorigin"
fresh_clone "$t"
git -C "$t" remote set-url origin git@github.com:someone/my-paper.git
git -C "$t" branch -q --set-upstream-to=origin/main main
if ! run_init "$t" "$WORK/ownorigin.log" "${answers}y"; then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/ownorigin.log" >&2
fi
[[ "$(git -C "$t" remote get-url origin 2>/dev/null)" == git@github.com:someone/my-paper.git ]] \
    || fail "the author's origin did not survive"
grep -qF 'git clone --recurse-submodules git@github.com:someone/my-paper.git' "$t/README.md" \
    || fail "the README's clone line does not name the author's origin"
[[ -z "$(git -C "$t" config --get branch.main.remote)" ]] || fail "main still tracks a deleted ref"
grep -q 'needs --force' "$WORK/ownorigin.log" || fail "init does not say the first push needs --force"

# A failure while a study's files are written, here a study file missing from
# the template, must print a command that leaves the clone as it was, the new
# untracked folders included.
start "a failure while laying out a study leaves the template recoverable"
t="$WORK/damaged"
fresh_clone "$t"
git -C "$t" rm -q .template/study/AI-USE.md && git -C "$t" commit -qm 'a damaged template'
before=$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref)
if run_init "$t" "$WORK/damaged.log" $'study\n\nT\nS\nN\ne\no\nA\n\n\n\nvancouver\nc\ny\n'; then
    fail "init succeeded with a study file missing"
fi
restore=$(sed -n '/Restore them with:/{n;s/^\[init\] *//p;}' "$WORK/damaged.log")
if [[ -z "$restore" ]]; then
    fail "the failure prints no command to restore the files"; sed 's/^/    /' "$WORK/damaged.log" >&2
else
    (eval "$restore") >/dev/null 2>&1 || fail "the printed command does not run"
fi
[[ "$(git -C "$t" rev-parse HEAD; git -C "$t" for-each-ref)" == "$before" ]] || fail "the template's history or refs changed"
[[ -z "$(git -C "$t" status --porcelain --untracked-files=all)" ]] \
    || { fail "the printed command leaves the clone changed"; git -C "$t" status --porcelain --untracked-files=all | sed 's/^/    /' >&2; }

############  A clone without its engine  ##################################

start "every target that needs the engine names it when it is missing"
t="$WORK/noengine"
fresh_clone "$t" no-engine
for target in help docx pdf submit bib check lint clean init; do
    if out=$(make -C "$t" "$target" 2>&1 </dev/null); then
        fail "make $target succeeded with an empty engine/"
    elif ! grep -q 'engine/ is empty' <<< "$out"; then
        fail "make $target failed without naming the engine: $(head -1 <<< "$out")"
    fi
done
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "a refused target changed the working tree"

############  Study repositories  ##########################################

# A study repository: files of its own, a commit, and the one engine at its
# root, pinned to the engine source's current commit.
make_study() {
    local s="$1"
    git init -q -b main "$s"
    printf '# A study\n' > "$s/README.md"
    # No rule for build/ yet: the first document's init has to ask for it.
    printf '.DS_Store\n' > "$s/.gitignore"
    mkdir -p "$s/analysis" && printf 'x <- 1\n' > "$s/analysis/model.R"
    git -C "$s" add -A && git -C "$s" commit -qm 'Start the study'
    if [[ "${2:-}" != no-engine ]]; then
        git -C "$s" -c protocol.file.allow=always submodule add -q "$ENGINE_SRC" engine
        git -C "$s/engine" checkout -q "$(git -C "$ENGINE_SRC" rev-parse HEAD)"
        git -C "$s" add engine && git -C "$s" commit -qm 'Add the engine'
    fi
}

# The template as the README tells an author to fetch it into a study: a
# shallow clone with its .git removed, leaving an empty engine/ and the
# template's .gitmodules in the folder.
copy_template() {
    local s="$1" folder="$2"
    git clone -q --depth 1 --no-recurse-submodules "file://$WORK/fresh-src" "$s/$folder"
    rm -rf "${s:?}/$folder/.git"
}

# Everything that belongs to the study rather than to the document folders.
study_state() {
    local s="$1"
    git -C "$s" rev-parse HEAD
    git -C "$s" for-each-ref --format='%(refname) %(objectname)'
    git -C "$s" ls-files --stage
    git -C "$s" status --porcelain -- . ':!manuscript' ':!protocol'
    cat "$s/README.md" "$s/.gitignore" "$s/.gitmodules" "$s/analysis/model.R" 2>/dev/null
}

# What a document folder in a study holds after init: its own files and
# nothing the study keeps once at its root.
doc_want=$(printf '%s\n' Makefile checklists checklists/.gitkeep figures figures/.gitkeep \
               main.md paper.yml references.bib tables tables/.gitkeep | LC_ALL=C sort)
doc_files_are() {
    local got
    got=$(cd "$1" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort)
    [[ "$got" == "$doc_want" ]] && return 0
    fail "$(basename "$1")/ does not hold exactly a study document's files"
    diff <(echo "$doc_want") <(echo "$got") | sed 's/^/    /' >&2
}

# The release named by the CHANGELOG init was copied with, which the closing
# message links and a study's README copies a new document at.
version=$(awk '/^## [0-9]/ { print $2; exit }' "$SRC/CHANGELOG.md")

# closing_asks <log> <gitignore|readme|claude>...: the closing message asks the
# study's root for exactly these, and links the syntax table at v$version when
# it asks for a README. The README's own example link and its clone line for a
# new document name the same release.
closing_asks() {
    local log="$1" item; shift
    for item in gitignore readme claude; do
        local line
        case "$item" in
            gitignore) line="\.gitignore  a rule ignoring each document's build/ folder" ;;
            readme) line="README.md   a pointer to the authoring syntax" ;;
            claude) line="CLAUDE.md   instructions for Claude covering the documents" ;;
        esac
        if [[ " $* " == *" $item "* ]]; then
            grep -q "$line" "$log" || fail "the closing message does not ask for the root's $item"
        else
            grep -q "$line" "$log" && fail "the closing message asks for the root's $item, which it has"
        fi
    done
    if [[ " $* " == *" readme "* ]]; then
        grep -qF "https://github.com/lorenzoFabbri/paper-template/blob/v$version/README.md#write" "$log" \
            || fail "the closing message does not link the syntax table at v$version"
    fi
    grep -qF "https://github.com/lorenzoFabbri/paper-template/blob/v$version/README.md#write" "$SRC/README.md" \
        || fail "the README's example link to the syntax table does not name v$version"
    grep -qF "git clone --depth 1 --branch v$version " "$SRC/README.md" \
        || fail "the README's clone line for a new document does not name v$version"
}

study_answers="${doc_answers}y"
fresh_clone "$WORK/fresh-src"

start "a document in a study repository"
s="$WORK/study"
make_study "$s"
copy_template "$s" manuscript
before=$(study_state "$s")
if ! (PATH="$WORK/shims/nomktemp:$PATH" make -C "$s/manuscript" init <<< "$study_answers" >"$WORK/study.log" 2>&1); then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/study.log" >&2
fi
[[ "$(study_state "$s")" == "$before" ]] || fail "init changed the study's history, index or top-level files"
doc_files_are "$s/manuscript"
[[ "$(git -C "$s" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | wc -l)" -eq 1 ]] \
    || fail "the study does not have exactly one submodule"
[[ "$(cat "$s/manuscript/Makefile")" == "$(engine_makefile ../engine)" ]] \
    || fail "the Makefile is not the engine's, with ENGINE := ../engine"
closing_asks "$WORK/study.log" gitignore readme claude
grep -q "'/manuscript/build/' this one alone" "$WORK/study.log" || fail "the closing message does not name manuscript/build/"
grep -qx '  results-file: \.\./results/results\.json' "$s/manuscript/paper.yml" \
    || fail "a study document does not read the study's results file"
# What the closing message asked for, so the documents' builds stay out of git.
printf 'build/\n' >> "$s/.gitignore" && git -C "$s" commit -qam 'Ignore the documents builds' 
grep -q 'git add manuscript' "$WORK/study.log" || fail "init does not tell the author to commit the folder"
for target in docx pdf submit lint; do
    check "make -C manuscript $target fails from the study's root" make -C "$s/manuscript" "$target"
done
check "make -C manuscript check did not run the engine's suite" suite_reached "$s/manuscript" "$s/engine"

start "a second document shares the study's engine"
copy_template "$s" protocol
# A protocol goes to no journal.
protocol_answers=$'Title\nShort\nName\nname@example.org\n0000-0002-1825-0097\nAffiliation\nnone\nvancouver\ncollection\ny\n'
if ! (PATH="$WORK/shims/nomktemp:$PATH" make -C "$s/protocol" init <<< "$protocol_answers" >"$WORK/study2.log" 2>&1); then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/study2.log" >&2
fi
doc_files_are "$s/protocol"
grep -qx 'ENGINE := \.\./engine' "$s/protocol/Makefile" || fail "the Makefile's ENGINE is not ../engine"
closing_asks "$WORK/study2.log" readme claude
check "make -C protocol docx fails" make -C "$s/protocol" docx
[[ "$(git -C "$s" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | wc -l)" -eq 1 ]] \
    || fail "the study does not have exactly one submodule"

start "a document with no journal builds, and refuses only to package"
[[ "$(yq -r '.build.journal | tag + " " + .' "$s/protocol/paper.yml")" == '!!str ' ]] \
    || fail "answering none does not write an empty journal key"
for target in docx pdf lint clean; do
    check "make -C protocol $target fails without a journal" make -C "$s/protocol" "$target"
done
check "make -C protocol check did not run the engine's suite without a journal" suite_reached "$s/protocol" "$s/engine"
if make -C "$s/protocol" submit >"$WORK/nojournal.log" 2>&1; then
    fail "make submit packaged a document with no journal"
fi
grep -q 'names no journal' "$WORK/nojournal.log" || fail "make submit does not say the document names no journal"
compgen -G "$s/protocol/build/*.zip" >/dev/null && fail "make submit wrote a bundle with no journal"

start "a co-author's clone of the study builds every document"
git -C "$s" add manuscript protocol && git -C "$s" commit -qm 'Add the documents'
[[ -z "$(git -C "$s" status --porcelain)" ]] || fail "building left the study's tree dirty"
git -C "$s" ls-files | grep '/build/' >/dev/null && fail "a document's build/ was committed despite the study's ignore rule"
c="$WORK/study-coauthor"
git clone -q --no-recurse-submodules "$s" "$c" && local_engine "$c"
check "make -C manuscript docx fails in a co-author's clone" make -C "$c/manuscript" docx
check "make -C protocol pdf fails in a co-author's clone" make -C "$c/protocol" pdf

# The checklists setting init writes commented out must replace the journal
# profile's list once uncommented: AJE's profile names none.
start "a document names its own reporting checklists"
m="$c/manuscript"
sed 's|^  # checklists: |  checklists: |' "$m/paper.yml" > "$WORK/checklists.yml" && cat "$WORK/checklists.yml" > "$m/paper.yml"
grep -qx '  checklists: \[strobe, record\]' "$m/paper.yml" \
    || fail "the paper.yml init writes has no commented-out checklists to uncomment"
printf 'STROBE\n' > "$m/checklists/strobe.md"
printf 'RECORD\n' > "$m/checklists/record.md"
if make -C "$m" submit >"$WORK/checklists.log" 2>&1; then
    grep -q 'checklists from paper.yml: strobe, record' "$WORK/checklists.log" \
        || fail "make submit does not say it used the checklists from paper.yml"
    unzip -l "$m/build/submission-aje.zip" | grep 'record-checklist\.md' >/dev/null \
        || fail "the bundle does not hold the RECORD checklist paper.yml names"
else
    fail "make submit fails with checklists named in paper.yml"; sed 's/^/    /' "$WORK/checklists.log" >&2
fi
rm -rf "$m/build" "$m/checklists/strobe.md" "$m/checklists/record.md"

# The settings init writes commented out must work once uncommented, with the
# results beside the documents as the comment's own example path puts them.
start "a document fills its numbers from the study's results file"
m="$c/manuscript"
mkdir -p "$c/results"
printf '{"primary": {"rr": 0.87136, "n": 1234567}}\n' > "$c/results/results.json"
sed -e 's|^  # results-file: |  results-file: |' -e 's|^  # results-big-mark: |  results-big-mark: |' \
    "$m/paper.yml" > "$WORK/results.yml" && cat "$WORK/results.yml" > "$m/paper.yml"
grep -qx '  results-file: \.\./results/results\.json' "$m/paper.yml" \
    || fail "the paper.yml init writes does not name the study's results file"
grep -qx '  results-big-mark: ","' "$m/paper.yml" \
    || fail "the paper.yml init writes has no commented-out results-big-mark to uncomment"
awk '/\{#sec:supp\}/ { print "The risk ratio was [primary.rr]{.result digits=2} among [primary.n]{.result digits=0} people.\n" } { print }' \
    "$m/main.md" > "$WORK/results.md" && cat "$WORK/results.md" > "$m/main.md"
if make -C "$m" docx >"$WORK/results.log" 2>&1; then
    unzip -p "$m/build/main.docx" word/document.xml > "$WORK/results.xml"
    grep -q 'The risk ratio was 0\.87 among 1,234,567 people' "$WORK/results.xml" \
        || fail "main.docx does not carry the filled numbers"
else
    fail "make docx fails with a results file"; sed 's/^/    /' "$WORK/results.log" >&2
fi
printf '\n[primary.hr]{.result digits=2}\n' >> "$m/main.md"
if make -C "$m" docx >"$WORK/results-missing.log" 2>&1; then
    fail "make docx builds with a key the results file does not hold"
fi
grep -q 'primary.hr resolves to nothing' "$WORK/results-missing.log" || fail "the build does not name the key it cannot fill"

# A folder two levels below the study's root reaches the engine through
# ../../engine, and is told that the root's make docs does not find it.
start "a document two folders below the study's root"
s="$WORK/study-deep"
make_study "$s"
mkdir -p "$s/docs"
copy_template "$s" docs/manuscript
if ! (PATH="$WORK/shims/nomktemp:$PATH" make -C "$s/docs/manuscript" init <<< "$study_answers" >"$WORK/study-deep.log" 2>&1); then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/study-deep.log" >&2
fi
[[ "$(cat "$s/docs/manuscript/Makefile")" == "$(engine_makefile ../../engine)" ]] \
    || fail "the Makefile is not the engine's, with ENGINE := ../../engine"
grep -qx '  results-file: \.\./\.\./results/results\.json' "$s/docs/manuscript/paper.yml" \
    || fail "a document two folders down does not read the study's results file"
grep -q "make docs at the study's root builds only the folders directly under it" "$WORK/study-deep.log" \
    || fail "init does not say the root's make docs leaves this folder out"
check "make -C docs/manuscript docx fails" make -C "$s/docs/manuscript" docx

start "refuses: a document folder whose engine/ holds files"
s="$WORK/study-strayengine"
make_study "$s"
copy_template "$s" manuscript
touch "$s/manuscript/engine/notes.txt"
if (make -C "$s/manuscript" init <<< "$study_answers" >"$WORK/study-strayengine.log" 2>&1); then
    fail "init did not refuse"
fi
grep -q 'engine is not empty' "$WORK/study-strayengine.log" || fail "the refusal does not say engine/ is not empty"
[[ -f "$s/manuscript/engine/notes.txt" && -f "$s/manuscript/.template/init-paper.sh" ]] \
    || fail "a refused init removed files"

start "refuses: a study with no engine at its root"
s="$WORK/study-noengine"
make_study "$s" no-engine
copy_template "$s" manuscript
listing=$(cd "$s" && find . -path ./.git -prune -o -type f -print | sort | xargs cksum)
if (make -C "$s/manuscript" init <<< "$study_answers" >"$WORK/study-noengine.log" 2>&1); then
    fail "init did not refuse"
fi
grep -q 'git submodule add' "$WORK/study-noengine.log" || fail "the refusal does not say how to add the engine"
[[ "$(cd "$s" && find . -path ./.git -prune -o -type f -print | sort | xargs cksum)" == "$listing" ]] \
    || fail "a refused init changed files"

start "refuses: a clone of the template, with its .git, inside a study"
s="$WORK/study-nested"
make_study "$s"
git clone -q --no-recurse-submodules "$WORK/fresh-src" "$s/manuscript"
local_engine "$s/manuscript"
before=$(git -C "$s/manuscript" rev-parse HEAD; git -C "$s/manuscript" status --porcelain)
if (cd "$s/manuscript" && ./.template/init-paper.sh "$s/manuscript" <<< "$study_answers" >"$WORK/study-nested.log" 2>&1); then
    fail "init did not refuse"
fi
grep -q 'git repository of its own' "$WORK/study-nested.log" || fail "the refusal does not say why"

# A co-author's clone of the study made without --recurse-submodules records
# the engine but has not checked it out.
start "refuses: a clone of the template inside a study whose engine is not checked out"
git -C "$s" submodule deinit -q -f engine
if (cd "$s/manuscript" && ./.template/init-paper.sh "$s/manuscript" <<< "$study_answers" >"$WORK/study-nested2.log" 2>&1); then
    fail "init did not refuse"
fi
grep -q 'git repository of its own' "$WORK/study-nested2.log" || { fail "the refusal does not say why"; sed 's/^/    /' "$WORK/study-nested2.log" >&2; }
[[ "$(git -C "$s/manuscript" rev-parse HEAD; git -C "$s/manuscript" status --porcelain)" == "$before" ]] \
    || fail "a refused init changed the nested clone"

############  A whole study  ###############################################

# whole_study <dir> <answers>: a fresh clone laid out as a study by init.
whole_study() {
    fresh_clone "$1"
    if ! run_init "$1" "$1.log" "$2"; then
        fail "init exited non-zero"; sed 's/^/    /' "$1.log" >&2
    fi
}

# The default documents, one journal answer each (protocol and analysis plan
# none, the manuscript AJE, all three the defaults), and a title holding an &.
start "a whole study"
t="$WORK/whole"
whole_study "$t" $'study\n\nRisk & outcome\nShort\nName\nname@example.org\n0000-0002-1825-0097\nAffiliation\n\n\naje\nvancouver\ncollection\ny\n'
want=$( { printf '%s\n' .claude/settings.json .github/workflows/build.yml .gitignore .gitmodules \
              AI-USE.md CLAUDE.md Makefile README.md analysis/README.md engine results/README.md \
              tests/check-repository.sh
          for d in protocol analysis-plan manuscript; do
              printf "$d/%s\n" Makefile checklists/.gitkeep figures/.gitkeep main.md paper.yml \
                  references.bib tables/.gitkeep
          done; } | LC_ALL=C sort)
got=$(git -C "$t" ls-files | LC_ALL=C sort)
[[ "$got" == "$want" ]] || { fail "the study does not hold exactly a study's files"; diff <(echo "$want") <(echo "$got") | sed 's/^/    /' >&2; }
for d in protocol analysis-plan manuscript; do
    [[ "$(cat "$t/$d/Makefile")" == "$(engine_makefile ../engine)" ]] \
        || fail "$d/Makefile is not the engine's, with ENGINE := ../engine"
    cmp -s "$t/$d/main.md" "$SRC/main.md" || fail "$d/main.md is not the template's skeleton"
done
for f in Makefile AI-USE.md .gitignore tests/check-repository.sh analysis/README.md results/README.md \
         .github/workflows/build.yml; do
    cmp -s "$t/$f" "$SRC/.template/study/$f" || fail "the study's $f is not the template's"
done
cmp -s "$t/.claude/settings.json" "$SRC/.template/study/claude-settings.json" \
    || fail "the study's .claude/settings.json is not the template's"
[[ -x "$t/tests/check-repository.sh" ]] || fail "tests/check-repository.sh is not executable"
for d in protocol analysis-plan; do
    [[ "$(yq -r '.build.journal' "$t/$d/paper.yml")" == "" ]] || fail "$d/ names a journal by default"
done
[[ "$(yq -r '.build.journal' "$t/manuscript/paper.yml")" == aje ]] || fail "manuscript/ does not name the journal answered"
[[ "$(head -1 "$t/README.md")" == '# Risk & outcome' ]] || fail "the README's title is not the study's"
grep -qF "Start Claude Code at the study's root." "$t/CLAUDE.md" || fail "CLAUDE.md does not say to start at the study's root"
grep -qF "git clone --depth 1 --branch v$version " "$t/README.md" \
    || fail "the study's README does not copy a new document at v$version"
for d in protocol analysis-plan manuscript; do
    grep -qx '  results-file: \.\./results/results\.json' "$t/$d/paper.yml" || fail "$d/ does not read the study's results file"
    same_comments "$SRC/paper.yml" "$t/$d/paper.yml" \
        || fail "$d/paper.yml does not carry the template's comments line for line"
done
grep -q '{{' "$t/README.md" "$t/CLAUDE.md" && fail "a placeholder survives in the README or CLAUDE.md"
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$SRC/README.md" > "$WORK/whole.want"
awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$t/README.md" > "$WORK/whole.got"
cmp -s "$WORK/whole.want" "$WORK/whole.got" || fail "the study's README does not carry the template's syntax table"
carries_text "$t/README.md" "the study's" "${shared_text[@]}"
[[ "$(git -C "$t" rev-list --all --count)" -eq 1 ]] || fail "more than one commit reachable"
[[ "$(git -C "$t" for-each-ref --format='%(refname)' refs)" == refs/heads/main ]] || fail "refs besides main survive"
[[ -z "$(git -C "$t" remote)" ]] || fail "the template's origin survives"
[[ "$(git -C "$t" ls-tree HEAD engine | awk '{ print $3 }')" == "$engine_under_test" ]] \
    || fail "the study's engine pin is not the one the clone had"
check "make docs fails in the study" make -C "$t" docs
check "make lint fails or warns in the study" lint_clean "$t"
check "the study's repository check fails" make -C "$t" check-repository
# CI's step that names the engine pin runs where the engine has no tags and no
# remote it can fetch them from, as a checkout can leave it.
g="$WORK/notags"
mkdir -p "$g"
git clone -q --no-tags --no-checkout "$ENGINE_SRC" "$g/engine"
git -C "$g/engine" checkout -q "$engine_under_test"
git -C "$g/engine" tag -l | xargs git -C "$g/engine" tag -d >/dev/null 2>&1 || true
git -C "$g/engine" remote set-url origin "$WORK/nowhere"
pin_step=$(yq '.jobs.build.steps[] | select(.name == "Versions and engine pin") | .run' "$t/.github/workflows/build.yml")
[[ -n "$pin_step" ]] || fail "the study's CI has no step naming the engine pin"
(cd "$g" && bash -e -c "$pin_step") >"$WORK/notags.log" 2>&1 \
    || fail "the study's CI step naming the engine pin fails on an engine without tags"
# A home path on the first of many lines of a built document, far longer than
# a pipe's buffer: the check must find it, however early its grep sees the
# match.
mkdir -p "$t/manuscript/build/word"
{ printf '<w:t>/Users/someone/cohort.csv</w:t>\n'; yes '<w:t>x</w:t>' | head -n 2000000; } > "$t/manuscript/build/word/document.xml"
(cd "$t/manuscript/build" && zip -q -r leak.docx word)
make -C "$t" check-repository >/dev/null 2>&1 && fail "the repository check misses a home path in a long built DOCX"
rm -rf "$t/manuscript/build/word" "$t/manuscript/build/leak.docx"
check "make check at the study's root did not run the engine's suite" suite_ran "$t"
check "make -C manuscript submit fails" make -C "$t/manuscript" submit
if make -C "$t/protocol" submit >"$WORK/whole-submit.log" 2>&1; then
    fail "make -C protocol submit packaged a document with no journal"
fi
grep -q 'names no journal' "$WORK/whole-submit.log" || fail "make -C protocol submit does not say it names no journal"
[[ -z "$(git -C "$t" status --porcelain)" ]] || fail "building left the study's tree dirty"
c="$WORK/whole-coauthor"
git clone -q --no-recurse-submodules "$t" "$c" && local_engine "$c"
check "make docs fails in a co-author's clone of the study" make -C "$c" docs

start "a document added to a study init made"
copy_template "$t" letter
if ! (PATH="$WORK/shims/nomktemp:$PATH" make -C "$t/letter" init <<< $'Letter\nShort\nName\ne\no\nAff\nnone\nvancouver\ncollection\n' >"$WORK/letter.log" 2>&1); then
    fail "init exited non-zero"; sed 's/^/    /' "$WORK/letter.log" >&2
fi
doc_files_are "$t/letter"
closing_asks "$WORK/letter.log"
grep -q "already ignores letter/build/" "$WORK/letter.log" || fail "the closing message does not say the root has what it needs"
make -C "$t" help 2>&1 | grep 'analysis-plan letter manuscript protocol' >/dev/null \
    || fail "make help at the study's root does not list the new document"
check "make letter fails at the study's root" make -C "$t" letter

start "a study with documents of its own"
t="$WORK/whole-own"
whole_study "$t" $'study\nprotocol letter\nA {{draft}} title\nShort\nName\ne\no\nAff\n\n\nvancouver\ncollection\ny\n'
[[ "$(find "$t" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -exec basename {} \; | LC_ALL=C sort | tr '\n' ' ')" \
       == 'analysis engine letter protocol results tests ' ]] \
    || fail "the study's folders are not the documents named and the study's own"
[[ "$(head -1 "$t/README.md")" == '# A {{draft}} title' ]] || fail "a title holding braces is not the README's title"

echo
if [[ $failures -gt 0 ]]; then
    echo "[test-init] $failures check(s) failed" >&2
    exit 1
fi
echo "[test-init] every case passed"
