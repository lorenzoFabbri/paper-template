#!/usr/bin/env bash
# init-paper.sh — turn a fresh clone of the template into a paper or a study,
# or a copy of it inside a study into one more document.
#
# Writes paper.yml from the answers given, replaces the template's README and
# CLAUDE.md with ones about the paper or the study, writes the Makefile a
# document keeps, and removes the scaffolding that exists only to develop the
# template: .claude/, CHANGELOG.md, .github/, LICENSE and this directory.
# engine/ stays: it is a submodule, and a paper owns nothing inside it.
#
# In a document folder of a study repository it writes only the document's own
# files and removes the README, CLAUDE.md, LICENSE and .gitignore as well: the
# study keeps one of each at its root for all its documents, and copies in
# every folder would drift apart. Its closing message says what that root must
# carry.
#
# Answers are read from stdin in the order prompted, so the script can be
# driven by a heredoc as well as by hand.
#
# Five phases, in this order, because the failure that matters is not any one
# command failing — it is one failing after the filesystem has been rewritten
# and this script deleted:
#
#   0. every check that can fail, before the first mutation
#   1. the prompts, and validation of the answers
#   2. every file init writes, composed in memory
#   3. the filesystem, which only writes what phase 2 composed and deletes
#   4. git
#
# Phase 3 calls nothing that can fail for a reason of its own (no mktemp, no
# yq), so only the filesystem itself can stop it; its ERR trap prints the
# checkout that restores the tree if it does. Within phase 4
# the commit is still recoverable; the first ref deletion is not. The ERR trap
# prints the one command that undoes everything up to there.

set -euo pipefail

ROOT="${1:?paper root required}"

# Set once phase 4 has made a commit that a command would undo: the command.
recover_hint=""
die() {
    echo "[init] ERROR: $*" >&2
    if [[ -n "$recover_hint" ]]; then
        echo "[init]        Nothing is lost — restore with:" >&2
        echo "[init]        $recover_hint" >&2
    fi
    exit 2
}

############################  Phase 0 — checks  ###############################

cd "$ROOT"
# Physical, so it compares equal to what git reports for the same directory
# when the path runs through a symlink (/tmp on macOS).
ROOT=$(pwd -P)

[[ -f "$ROOT/Makefile" ]] || die "$ROOT does not look like the template (no Makefile)."

# The template's own development checkout carries this key in its local
# configuration, which no clone copies; on that checkout init would rewrite
# the template itself. A check in the script holds however init is started.
if [[ "$(git -C "$ROOT" config --local --bool --get paper-template.develop 2>/dev/null)" == true ]]; then
    die "this is the template's own development checkout (git config paper-template.develop).
       Init is tested with 'make test-init', on throwaway clones."
fi

# Two locations. A clone at the root of its own repository, laid out below as
# a paper or a study, owns that repository, its engine at engine/, and may
# have its history replaced. A document in a subdirectory of an existing
# repository (a study repository holding protocol/, analysis-plan/ and
# manuscript/) owns only its folder: the history, the index, the top-level
# files and the one engine at the study's root belong to the study, and init
# touches none of them. study=1 marks that second location, a document inside
# a study, not the whole-study layout that layout=study names.
_top=$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null || true)
study=0
if [[ -n "$_top" && "$_top" != "$ROOT" ]]; then
    study=1
elif [[ -n "$_top" ]]; then
    # A clone of the template inside a study is a repository of its own, which
    # the study would carry as an embedded repository rather than as files. The
    # study is known by its engine, checked out or only recorded, as in a
    # co-author's clone made without --recurse-submodules.
    _outer=$(git -C "$ROOT/.." rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n "$_outer" ]] && { [[ -f "$_outer/engine/run-pipeline.sh" ]] ||
           git -C "$_outer" ls-files --stage -- engine | grep '^160000 ' >/dev/null; }; then
        die "$ROOT is a git repository of its own, inside the study repository $_outer.
       Copy the template into the study without its .git (README.md, 'Start a document in
       a study repository'), then run init again."
    fi
fi

if [[ $study -eq 1 ]]; then
    engine_dir="$_top/engine"
    rel=${ROOT#"$_top"/}
    # One ../ per directory between this folder and the study's root.
    engine_rel="$(printf '%s' "$rel" | sed 's|[^/][^/]*|..|g')/engine"
    engine_name="the study's engine/ (at $engine_dir)"
    # A copy of the template brings an empty engine/ of its own, and its own
    # .gitmodules naming it. Both go; anything else in that engine/ is not the
    # template's to delete.
    if [[ -d "$ROOT/engine" && -n "$(ls -A "$ROOT/engine")" ]]; then
        die "$ROOT/engine is not empty. A document in a study repository uses the study's
       engine at $engine_dir; move $ROOT/engine out of the way, then run init again."
    fi
else
    engine_dir="$ROOT/engine"
    engine_rel=engine
    engine_name="engine/"
fi

# An empty engine is the usual case, a clone without --recurse-submodules,
# and the message names it as such.
if [[ ! -f "$engine_dir/run-pipeline.sh" ]]; then
    if [[ $study -eq 1 ]]; then
        die "$engine_name is missing or empty. A document shares the engine at the study's
       root. Add it there once, from $_top:
         git submodule add -b release https://github.com/lorenzoFabbri/manuscript-engine.git engine
         git -C engine checkout <release tag>
         git add .gitmodules engine && git commit -m 'Add manuscript-engine'
       or, if it is already recorded, run 'git submodule update --init'."
    fi
    die "engine/ is empty — the engine is a git submodule. Run 'git submodule update --init' first."
fi

# Not `git -C engine rev-parse --git-dir`: that exits 0 whether engine/ is a
# real submodule, an ordinary directory whose .git was removed, or an empty
# one, because it walks up and finds the superproject's. Every later
# `git -C engine ...` would then answer about the paper, and the pin check
# below would read the paper's own HEAD and pass. Asking which working tree the
# engine considers its superproject distinguishes all three.
_sup=$(git -C "$engine_dir" rev-parse --show-superproject-working-tree 2>/dev/null || true)
if [[ -z "$_sup" || "$_sup" != "$_top" ]]; then
    [[ -n "$_top" ]] || die "$ROOT is not in a git repository, so engine/ cannot be its submodule.
       Clone the template with git (README.md, 'Start a paper'), then run init again."
    die "$engine_name is not an initialised submodule of $_top. Run 'git submodule update --init' first."
fi

# The pin has to be reachable from a ref the engine's remote advertises, or
# `git clone --recurse-submodules` of this paper fails for everyone except
# this machine — and it will keep building here, so nobody notices. Answered
# from refs already on disk, so this needs no network.
sha=$(git -C "$engine_dir" rev-parse HEAD)
if [[ -z "$(git -C "$engine_dir" branch -r --contains "$sha" 2>/dev/null)" ]] &&
   [[ -z "$(git -C "$engine_dir" tag --points-at "$sha" 2>/dev/null)" ]]; then
    echo "[init] ERROR: $engine_name is pinned to $sha," >&2
    echo "[init]        which is on no branch or tag of the engine's remote." >&2
    echo "[init]        Nobody else could clone this paper. Run" >&2
    echo "[init]        'git submodule update --init' to return to the recorded pin." >&2
    exit 2
fi

in_git=0
branch=""
drop_origin=0
skip_gc=0
origin_url=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)

if [[ $study -eq 0 ]] &&
   git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 && git -C "$ROOT" rev-parse HEAD >/dev/null 2>&1; then
    in_git=1

    # --quiet, or a detached HEAD makes this assignment fail and set -e kills
    # the script. Reachable from `git clone --branch <tag>` or a bisect. The
    # paper's branch then takes the default name, and undoing init means
    # returning to the detached commit, which may be on no branch at all.
    branch=$(git -C "$ROOT" symbolic-ref --quiet --short HEAD || true)
    # Printed for the author to run, so the path is quoted for the shell.
    restore="git -C $(printf '%q' "$ROOT") checkout -f $branch"
    detached=0
    if [[ -z "$branch" ]]; then
        detached=1
        branch=$(git -C "$ROOT" config --get init.defaultBranch || echo main)
        restore="git -C $(printf '%q' "$ROOT") checkout -f --detach $(git -C "$ROOT" rev-parse HEAD)"
    fi

    # useConfigOnly, or git synthesises an identity from $USER@$HOSTNAME and
    # this check passes while the commit is authored by someone who does not
    # exist.
    git -C "$ROOT" -c user.useConfigOnly=true var GIT_COMMITTER_IDENT >/dev/null 2>&1 \
        || die "set user.name and user.email before running init."

    if git -C "$ROOT" show-ref --verify --quiet refs/heads/__paper_init; then
        die "a branch named __paper_init already exists; delete it and try again."
    fi

    # Replacing the history deletes every ref, so anything the author made
    # themselves would go with the template's. A fresh clone has one branch
    # and the template's release tags. A tag whose commit a remote-tracking
    # branch contains marks a commit the remote still holds, so deleting it
    # loses nothing; that is how the template's own tags are told apart, using
    # only refs already on disk. On a detached HEAD the clone's own branch is
    # told apart the same way, since the paper's branch takes a default name
    # that need not be the clone's. Any other ref (a branch, a stash, a tag on
    # a commit no remote has) means work only the author can judge, and this
    # script is not entitled to weigh it.
    own_refs=$(git -C "$ROOT" for-each-ref --format='%(refname)' \
                   refs/heads refs/tags refs/stash \
                 | { grep -vxF "refs/heads/$branch" || true; } \
                 | while IFS= read -r r; do
                       if [[ "$r" == refs/tags/* || ( $detached -eq 1 && "$r" == refs/heads/* ) ]] &&
                          [[ -n "$(git -C "$ROOT" branch -r --contains "$r^{commit}" 2>/dev/null)" ]]; then
                           continue
                       fi
                       printf '%s\n' "$r"
                   done)
    if [[ -n "$own_refs" ]]; then
        echo "[init] ERROR: this repository holds refs of your own besides '$branch':" >&2
        while IFS= read -r r; do echo "[init]          $r" >&2; done <<< "$own_refs"
        echo "[init]        Replacing the history would delete them, and a stash, a" >&2
        echo "[init]        branch or a tag of your own is not the template's to remove." >&2
        echo "[init]        Delete or merge them yourself, then run init again." >&2
        exit 2
    fi

    if [[ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]]; then
        die "the working tree has uncommitted changes; commit or discard them first.
       To keep them, commit them (git add -A && git commit) and run init again."
    fi

    # If THIS repository borrows objects from another, `gc --prune=now` can
    # delete objects the lender's other borrowers still need; git does not
    # protect them. The engine's own alternates file is irrelevant here:
    # superproject gc never touches the submodule's object database.
    alternates="$(git -C "$ROOT" rev-parse --absolute-git-dir)/objects/info/alternates"
    [[ -e "$alternates" ]] && skip_gc=1

    # Whether a remote belongs to the template or to the author decides
    # whether dropping it is a favour or a theft. The URL says; the commit count
    # does not. Matched on the exact upstream path, not the word anywhere in
    # the URL, so a fork under another owner is the author's own. Both
    # separators: HTTPS puts a slash before the owner, SSH a colon.
    template_remotes=()
    for r in $(git -C "$ROOT" remote); do
        case "$(git -C "$ROOT" remote get-url "$r" | sed 's/\.git$//')" in
            *[:/]lorenzoFabbri/paper-template) template_remotes+=("$r") ;;
        esac
    done
    case "${origin_url%.git}" in
        *[:/]lorenzoFabbri/paper-template) drop_origin=1 ;;
    esac
fi

############################  Phase 1 — answers  ##############################

ask() {
    local prompt="$1" default="${2:-}" reply
    if [[ -t 0 ]]; then
        read -r -p "  $prompt${default:+ [$default]}: " reply || reply=""
    else
        read -r reply || reply=""
    fi
    printf '%s' "${reply:-$default}"
}

# Filenames without their extension, for an error message that says what the
# valid answers are instead of only that this one was not.
keys_of() {
    local f out=""
    for f in "$@"; do
        [[ -e "$f" ]] && out+="$(basename "${f%.*}") "
    done
    printf '%s' "${out% }"
}

# A journal answer is a profile in the engine or `none`. A protocol or an
# analysis plan goes to a data holder and an ethics committee, not to a
# journal: its key is written empty, every target but `make submit` builds
# without one, and `make submit` says why it refuses. Unchecked, a wrong key
# surfaces two builds later as a packaging error.
journals_available="$(keys_of "$engine_dir"/styles/submission-rules/*.yml), or none"
styles_available="$(keys_of "$engine_dir"/styles/*.csl)"
is_journal() { [[ "$1" == none || -f "$engine_dir/styles/submission-rules/$1.yml" ]]; }
is_style() { [[ -f "$engine_dir/styles/$1.csl" ]]; }

# ask_valid <prompt> <default> <test> <what> <available>: an answer the test
# accepts. At a terminal a wrong answer is asked again, so the answers before
# it are kept; read from a file or a pipe, init stops instead, since the next
# line was meant for the next question.
ask_valid() {
    local reply
    while :; do
        reply=$(ask "$1" "$2")
        if "$3" "$reply"; then
            printf '%s' "$reply"
            return 0
        fi
        [[ -t 0 ]] || die "no $4 '$reply'.
       Available: $5"
        echo "  There is no $4 '$reply'. Available: $5" >&2
    done
}

echo "Setting up your paper. Press enter to accept a default."
echo

# At the root of its own repository, the clone becomes either one paper or a
# whole study: a folder per document, each with its own paper.yml and main.md,
# sharing the engine at the root, beside the study's code and checked results.
# A document folder inside a study is neither question's business.
layout=paper
docs=()
if [[ $study -eq 0 ]]; then
    layout=$(ask "Lay out a paper or a study" "paper")
    [[ "$layout" == paper || "$layout" == study ]] || die "answer paper or study, not '$layout'."
fi
if [[ "$layout" == study ]]; then
    # read -a rather than an unquoted expansion, so a name cannot glob.
    read -r -a docs <<< "$(ask "Documents, one folder each" "protocol analysis-plan manuscript")"
    for d in "${docs[@]}"; do
        # A name make can list (study.mk splits the folders on whitespace),
        # none the study's root already uses for a folder, and none that is a
        # target of the study's Makefile, since study.mk makes each document
        # folder a target of its own.
        [[ "$d" =~ ^[a-z0-9][a-z0-9_-]*$ ]] \
            || die "'$d' is not a document folder name: lower-case letters, digits, - and _ only."
        case "$d" in
            engine|analysis|results|tests|figures|tables|checklists|build|data|output)
                die "'$d' is a folder the study's root keeps for something else." ;;
            help|docs|check|check-repository|lint|clean)
                die "'$d' is a target of the study's Makefile, so it cannot also name a document." ;;
        esac
        [[ ! -e "$ROOT/$d" ]] || die "'$d' already exists at the root; name another folder, or move it away."
        [[ "$(printf '%s\n' "${docs[@]}" | grep -cxF "$d")" -eq 1 ]] || die "'$d' is named twice."
    done
    # The study's own folders and files are new too, and undoing a failed
    # layout deletes them, so none may hold anything of the author's yet.
    for p in analysis results tests AI-USE.md .github/workflows/build.yml; do
        [[ ! -e "$ROOT/$p" ]] || die "$p already exists at the root, where a study keeps its own."
    done
fi

title=$(ask "Title" "Untitled manuscript")
short_title=$(ask "Short title" "Untitled")
author_name=$(ask "First author")
author_email=$(ask "First author email")
author_orcid=$(ask "First author ORCID")
institute=$(ask "Affiliation")
# One journal per document, none by default: a template has no journal of its
# own to offer. `none` is written as an empty key.
echo "  Journal keys name the engine's journal profiles: $journals_available."
echo "  Answer none for a journal that has no profile; make submit is then the one target that refuses."
journals=()
if [[ "$layout" == study ]]; then
    for d in "${docs[@]}"; do
        # Assigned first, so that set -e sees a refusal inside ask_valid.
        key=$(ask_valid "Target journal key for $d/" none is_journal "journal profile" "$journals_available")
        [[ "$key" == none ]] && key=""
        journals+=("$key")
    done
else
    journal=$(ask_valid "Target journal key" none is_journal "journal profile" "$journals_available")
    [[ "$journal" == none ]] && journal=""
fi
# The style names a file in the engine; unchecked, a wrong one would silently
# reformat the bibliography.
csl=$(ask_valid "Citation style ($styles_available)" vancouver is_style "citation style" "$styles_available")
collection=$(ask "Zotero collection path, such as Projects/My study (blank if you keep references.bib by hand)")

#######################  Phase 2 — files, in memory  ##########################

# Every answer is written as a double-quoted YAML scalar, so an affiliation
# containing a colon, or a title containing a quote, stays valid YAML.
yq_quote() { printf '"%s"' "$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"; }

# Each file is printed by a function and captured, because bash 3.2, which
# macOS ships, misparses a here-document written inside $( ).
# A paper keeps its analysis's output in its own repository, so its example is
# commented out and points inside it. A study document reads the study's
# results/ beside the documents, and gets the line switched on: a results file
# that no span reads yet stops nothing.
print_results_file() {
    if [[ -n "$1" ]]; then
        printf '  results-file: %s' "$1"
    else
        printf '  # results-file: results/results.json'
    fi
}

print_paper_yml() {
    cat <<YAML
# The only file this paper needs you to edit.
#
# Read twice: Pandoc consumes the whole file as --metadata-file, and the
# engine's document.mk reads the \`build:\` block with yq.

title: $(yq_quote "$title")
short-title: $(yq_quote "$short_title")

# Author keys, all rendered: name, institute (ids from the block below),
# correspondence, email, equal_contributor, orcid.
author:
  - name: $(yq_quote "$author_name")
    institute: [inst1]
    correspondence: true
    email: $(yq_quote "$author_email")
    orcid: $(yq_quote "$author_orcid")
# A second author: copy, uncomment, and add as many as the paper has.
#   - name: ""
#     institute: [inst1, inst2]
#     email: ""
#     orcid: ""

institute:
  - id: inst1
    name: $(yq_quote "$institute")
# A second affiliation, for an author who lists it.
#   - id: inst2
#     name: ""

keywords: []

build:
  # A file in engine/styles/submission-rules/, which \`make submit\` packages
  # for. Empty for a document no journal receives; \`make submit\` then refuses.
  journal: $(yq_quote "$1")

  # Reporting checklists \`make submit\` puts in the bundle, each a file in
  # checklists/ named after it, such as checklists/strobe.pdf. Replaces the
  # journal profile's list, because which apply depends on the study's design.
  # checklists: [strobe, record]

  # A file in engine/styles/. Under a numeric style, such as vancouver, ama or
  # nature, an author named in the text is written \`Name et al. [@key]\`, and
  # the build stops on \`@key\` in running text, which only an author-date
  # style such as apa prints with the author's name.
  csl: $(yq_quote "$csl")
  typst-theme: "default"
  zotero-collection: $(yq_quote "$collection")

  # The analysis's exported JSON, relative to this file; [key]{.result digits=N} reads it.
$(print_results_file "$2")

  # Thousands separator for those numbers, as R's big.mark; none when unset.
  # results-big-mark: ","

  # Limits for the journal above, copied from its author instructions when you
  # choose it. \`make submit\` checks the manuscript against them and refuses to
  # package a paper that exceeds one. Leave a limit as ~ to skip that check.
  #
  # They live here rather than in the journal profile because a limit read from
  # a publisher's page goes stale, and the person who can tell whether it is
  # still right is the one about to submit.
  limits:
    abstract: ~
    main_text: ~
    references: ~
YAML
}
# A paper's paper.yml, or one per document of a study, in the order of docs.
paper_ymls=()
if [[ "$layout" == study ]]; then
    for i in "${!docs[@]}"; do
        paper_ymls+=("$(print_paper_yml "${journals[$i]}" ../results/results.json)")
    done
else
    results_rel=""
    # In a study's folder, the study's results/ is as many levels up as its
    # engine.
    [[ $study -eq 1 ]] && results_rel="${engine_rel%engine}results/results.json"
    new_paper_yml=$(print_paper_yml "$journal" "$results_rel")
fi

# carry paragraph <opening words> prints the template README's paragraph that
# begins with those words. carry section <heading> prints the body of the
# section under that heading: every line up to the next heading of the same or
# a higher level, not counting a # inside a code block, with blank lines
# trimmed from both ends. Either refuses when the README holds no such text.
carry() {
    local out=""
    case "$1" in
        paragraph)
            out=$(awk -v p="$2" 'index($0, p) == 1 { print; exit }' "$ROOT/README.md") ;;
        section)
            out=$(awk -v h="$2" '
                BEGIN { level = index(h, " ") - 1 }
                !on { if ($0 == h) on = 1; next }
                /^```/ { fence = !fence }
                !fence && /^#+ / && index($0, " ") - 1 <= level { exit }
                { line[++n] = $0 }
                END {
                    first = 1; while (first <= n && line[first] == "") first++
                    last = n; while (last >= first && line[last] == "") last--
                    for (i = first; i <= last; i++) print line[i]
                }' "$ROOT/README.md") ;;
    esac
    [[ -n "$out" ]] || die "README.md holds no $1 '$2' to carry into the new README."
    printf '%s\n' "$out"
}

# The release this copy of the template comes from, which a document added to
# a study is copied at, and whose README a study document's closing message
# links. CHANGELOG.md is still here to say which; its first numbered heading is
# the newest release.
version=""
if [[ -f "$ROOT/CHANGELOG.md" ]]; then
    version=$(awk '/^## [0-9]/ { print $2; exit }' "$ROOT/CHANGELOG.md")
fi
template_release=main
[[ -n "$version" ]] && template_release="v$version"
syntax_url="https://github.com/lorenzoFabbri/paper-template/blob/$template_release/README.md#write"

if [[ $study -eq 0 ]]; then
    # The clone line names a real repository when one is known. When init has
    # just dropped the template's remote, this paper has no URL yet, and
    # inventing one would be worse than saying so. Each branch carries its own
    # lead-in, so neither leaves a colon introducing the wrong kind of thing.
    if [[ $drop_origin -eq 0 && -n "${origin_url:-}" ]]; then
        clone_block="Co-authors clone the paper with:

\`\`\`sh
git clone --recurse-submodules $origin_url
\`\`\`"
    else
        clone_block="This paper has no remote yet. Once it has one, co-authors clone it with \`git clone --recurse-submodules\`, giving that URL."
    fi

    # The README sections a paper and a study share have one home, the
    # template's README, and are carried from there into the README init
    # writes. The syntax table is the rows from the `| To write |` header to
    # the first line that is not a table row. Each paragraph in the README is
    # one line, so a paragraph is taken by its opening words and a section by
    # its heading.
    syntax_table=$(awk '/^\| To write \| Use \|$/ { f = 1 } f && !/^\|/ { exit } f' "$ROOT/README.md")
    [[ -n "$syntax_table" ]] || die "README.md holds no '| To write | Use |' table to carry into the new README."
    readme_prose=$(carry paragraph 'Prose lives in ')
    readme_settings=$(carry paragraph 'Metadata and settings live in ')
    readme_figures=$(carry paragraph 'Figures are files you drop in ')
    readme_numbering=$(carry paragraph 'Numbering is automatic')
    readme_numbers=$(carry section '### Numbers from the analysis')
    readme_authors=$(carry section '### Authors and affiliations')
    readme_stops=$(carry paragraph 'Every build stops rather than print a number')
    readme_revision=$(carry section '## Revision, and the Word problem')
    readme_requirements=$(carry section '## Requirements')
fi

# The README sections a paper and a study share, each printed by a function so
# that both READMEs carry the template README's text.
print_writing() {
    printf '%s\n\n%s\n\n%s\n\n### Authors and affiliations\n\n%s\n\n### Numbers from the analysis\n\n%s\n' \
        "$syntax_table" "$readme_figures" "$readme_numbering" "$readme_authors" "$readme_numbers"
}
print_stops() { printf '%s\n' "$readme_stops"; }
print_revision() { printf '%s\n' "$readme_revision"; }
print_requirements() { printf '%s\n' "$readme_requirements"; }

# The title is printed, not interpolated: an unquoted heredoc would execute a
# backtick and substitute a $ in someone's title.
print_readme() {
    printf '# %s\n\n## Writing\n\n%s\n\n%s\n\n' "$title" "$readme_prose" "$readme_settings"
    print_writing
    cat <<'MARKDOWN'

## Building

```sh
make docx       # main.docx, and supplement.docx once the supplement has text
make pdf        # main.pdf via Typst
make bib        # refresh references.bib from Zotero
make submit     # journal-ready bundle
make check      # build the engine's test papers and compare them with its recorded renderings
make lint       # yamllint over paper.yml
make clean      # remove build/
```

Outputs land in `build/`, which is not tracked.

MARKDOWN
    print_stops
    printf '\n## Revision\n\n'
    print_revision
    cat <<'MARKDOWN'

## The engine

`engine/` is a git submodule holding the build machinery, pinned to one tagged release. It is not part of this repository beyond the commit it points at, so the build machinery stays as it is until you move the pin. Pandoc, pandoc-crossref and typst are not pinned; `make check` tells you when an upgrade of them has changed what the engine produces.

Co-authors clone with submodules, or `engine/` arrives empty and every target that needs it refuses to run. Someone who has already cloned without it can run `git submodule update --init`, and after any `git pull` that moves the pin, `git submodule update --init --recursive` — a plain pull leaves the old engine in place and the paper still builds, silently, against it.

MARKDOWN
    printf '%s\n' "$clone_block"
    cat <<'MARKDOWN'

To move this paper to a newer engine — a deliberate act, never something a build does:

```sh
git submodule update --remote engine
git -C engine describe --tags        # what you moved to
git add engine && git commit -m "Engine $(git -C engine describe --tags)"
```

`engine/CHANGELOG.md` says what changed. `make check` builds the engine's own test papers and tells you whether your output would move with it.

## Requirements

MARKDOWN
    print_requirements
}

# A study's README and CLAUDE.md are files in .template/study/ with
# placeholders: a line that is only {{WRITING}}, {{STOPS}}, {{REVISION}} or
# {{REQUIREMENTS}} becomes that shared section, and {{TITLE}} and
# {{TEMPLATE_RELEASE}} are replaced where they stand. The replacement is quoted, so an & in a title
# is printed as itself.
fill_study_file() {
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            '{{WRITING}}') print_writing ;;
            '{{STOPS}}') print_stops ;;
            '{{REVISION}}') print_revision ;;
            '{{REQUIREMENTS}}') print_requirements ;;
            *)
                line=${line//'{{TITLE}}'/"$title"}
                line=${line//'{{TEMPLATE_RELEASE}}'/"$template_release"}
                printf '%s\n' "$line" ;;
        esac
    done < "$1"
}

# A document's Makefile is the five lines the engine's document.mk documents:
# the engine's folder, a guard for an engine that was never checked out, and
# the include. The template's own targets are not carried over. ENGINE must
# hold no space, since make splits `include` on whitespace; a relative path
# from a folder of the study to its root is only ../ segments.
print_makefile() {
    printf 'ENGINE := %s\n' "$1"
    cat <<'MAKE'
ifeq ($(wildcard $(ENGINE)/document.mk),)
$(error $(ENGINE)/ is empty: the engine is a git submodule. Run: git submodule update --init)
endif
include $(ENGINE)/document.mk
MAKE
}
new_makefile=$(print_makefile "$engine_rel")

# The template's CLAUDE.md is about developing the template. The paper gets a
# short one about writing it, and no .claude/settings.json, because the
# template's allow-list covers developing the template, not writing a paper.
# A study document gets neither: a session started at the study's root reads
# the study's CLAUDE.md and settings, which cover all its documents.
print_claude_md() {
    cat <<'MARKDOWN'
# Writing this paper

This repository is one paper, written in Markdown and built by manuscript-engine. `README.md` is its documentation.

- Prose is in `main.md`. Everything after the `# Supplementary Material {#sec:supp}` heading is the supplement.
- The authoring syntax (citations, figures, tables, section references, the reference list, the supplement boundary, checklist anchors, Word styles, notes to co-authors, numbers read from the analysis's results file) is the table under "Writing" in `README.md`. The build understands what that table lists and nothing else.
- `paper.yml` is the only settings file: title, authors, affiliations, journal, citation style, Zotero collection, results file and the journal's limits. A new setting goes there, never into a Make variable, an environment variable or a second config file.
- A number the analysis produced is a result span, `[key]{.result digits=N}`, read from the results file `paper.yml` names. Never type one.
- `engine/` is a git submodule pinned to a tagged release of manuscript-engine. Never edit, add or delete anything under it. A change to the build is made in manuscript-engine, released there, and pinned with the commands in `README.md`.
- `make docx` builds `build/main.docx`, and `build/supplement.docx` once the supplement has text, `make pdf` builds `build/main.pdf`, and `make submit` packages the bundle for the journal in `paper.yml`. `make check` runs the engine's test suite, `make lint` checks `paper.yml`, and `make clean` removes `build/`, which is not tracked.
- `make bib` rewrites `references.bib` from Zotero, and `make docx-live` needs Zotero running. Both reach Zotero on 127.0.0.1:23119, and `make lint` fetches its pinned linter with uvx; no other target uses the network.
MARKDOWN
}
study_src="$ROOT/.template/study"
if [[ "$layout" == study ]]; then
    # Checked in the template's files rather than in the filled text, so a
    # title holding braces is not mistaken for a placeholder.
    unknown=$(grep -ohE '\{\{[A-Z_]+\}\}' "$study_src/README.md" "$study_src/CLAUDE.md" |
                  grep -vxE '\{\{(TITLE|TEMPLATE_RELEASE|WRITING|STOPS|REVISION|REQUIREMENTS)\}\}' || true)
    [[ -z "$unknown" ]] || die ".template/study/ holds placeholders init does not fill: $(tr '\n' ' ' <<< "$unknown")"
    new_readme=$(fill_study_file "$study_src/README.md")
    new_claude_md=$(fill_study_file "$study_src/CLAUDE.md")
    # Every document's Makefile names the engine one level up.
    doc_makefile=$(print_makefile ../engine)
elif [[ $study -eq 0 ]]; then
    new_readme=$(print_readme)
    new_claude_md=$(print_claude_md)
fi

##########################  Phase 3 — filesystem  #############################

# The checkout restores every file the template tracks; a study's layout also
# adds folders and files the template does not track, which phase 1 made sure
# did not exist, so the command deletes them as well.
restore_files="git -C $(printf '%q' "$ROOT") checkout HEAD -- ."
if [[ "$layout" == study ]]; then
    restore_files="cd $(printf '%q' "$ROOT") && git checkout HEAD -- . && rm -rf -- ${docs[*]} analysis results tests AI-USE.md .github/workflows/build.yml"
fi
trap 'echo "[init] FAILED while rewriting the files. Restore them with:" >&2
      echo "[init]        $restore_files" >&2
      [[ $study -eq 1 ]] && echo "[init]        or, if the template was never committed here, copy it in again." >&2' ERR

if [[ "$layout" == study ]]; then
    # Each document starts from the template's own skeleton: its main.md, an
    # empty references.bib and the empty figures/, tables/ and checklists/.
    for i in "${!docs[@]}"; do
        d="$ROOT/${docs[$i]}"
        mkdir -p "$d/figures" "$d/tables" "$d/checklists"
        printf '%s\n' "${paper_ymls[$i]}" > "$d/paper.yml"
        printf '%s\n' "$doc_makefile" > "$d/Makefile"
        cp "$ROOT/main.md" "$ROOT/references.bib" "$d/"
        for f in figures tables checklists; do
            cp "$ROOT/$f/.gitkeep" "$d/$f/.gitkeep"
        done
    done
    # The paper's files at the root move into the documents, and the root
    # keeps no LICENSE: the study's own work is not the template's to license.
    rm -rf "$ROOT/paper.yml" "$ROOT/main.md" "$ROOT/references.bib" "$ROOT/LICENSE" \
        "$ROOT/figures" "$ROOT/tables" "$ROOT/checklists" \
        "$ROOT/.claude" "$ROOT/CHANGELOG.md" "$ROOT/.github"
    printf '%s\n' "$new_readme" > "$ROOT/README.md"
    printf '%s\n' "$new_claude_md" > "$ROOT/CLAUDE.md"
    mkdir -p "$ROOT/.claude" "$ROOT/.github/workflows" "$ROOT/tests" "$ROOT/analysis" "$ROOT/results"
    # -p keeps check-repository.sh executable.
    for f in Makefile AI-USE.md .gitignore tests/check-repository.sh \
             analysis/README.md results/README.md .github/workflows/build.yml; do
        cp -p "$study_src/$f" "$ROOT/$f"
    done
    cp -p "$study_src/claude-settings.json" "$ROOT/.claude/settings.json"
else
    # Written in place rather than moved over, so each file keeps its mode.
    printf '%s\n' "$new_paper_yml" > "$ROOT/paper.yml"
    printf '%s\n' "$new_makefile" > "$ROOT/Makefile"

    if [[ $study -eq 1 ]]; then
        # The study keeps one README, CLAUDE.md, LICENSE and .gitignore at its
        # root for every document; a copy in each folder would drift from the
        # others. Its .gitmodules records its one engine, while the template's
        # names a submodule at <folder>/engine that a study document never has,
        # and the template's empty engine/ is what phase 0 found nothing in.
        rm -f "$ROOT/README.md" "$ROOT/CLAUDE.md" "$ROOT/LICENSE" "$ROOT/.gitignore" "$ROOT/.gitmodules"
        if [[ -d "$ROOT/engine" ]]; then
            rmdir "$ROOT/engine"
        fi
    else
        printf '%s\n' "$new_readme" > "$ROOT/README.md"
        printf '%s\n' "$new_claude_md" > "$ROOT/CLAUDE.md"
    fi

    # .github goes too: its workflow tests the template (it runs make
    # test-init and expects make init to exist), so in a paper it would fail
    # on the first push. A paper that wants CI needs a different workflow.
    rm -rf "$ROOT/.claude" "$ROOT/CHANGELOG.md" "$ROOT/.github"

    # LICENSE dedicates the template's scaffolding to the public domain. Left
    # in a paper, it would read as the licence of the paper's own text, which
    # is its authors' to choose.
    rm -f "$ROOT/LICENSE"
fi

# Last, and never anything under engine/: deleting a file the engine tracks
# would leave the submodule permanently modified in every clone. Bash keeps
# reading this script through its open descriptor after the unlink.
rm -rf "$ROOT/.template"
trap - ERR

echo
if [[ "$layout" == study ]]; then
    for d in "${docs[@]}"; do
        echo "  wrote    $d/: paper.yml, main.md, Makefile, references.bib, figures/ tables/ checklists/"
    done
    echo "  wrote    README.md CLAUDE.md AI-USE.md Makefile .gitignore .claude/settings.json"
    echo "  wrote    tests/check-repository.sh analysis/ results/ .github/workflows/build.yml"
    echo "  removed  the paper's files at the root, LICENSE CHANGELOG.md .template/"
else
    echo "  wrote    paper.yml"
    if [[ $study -eq 0 ]]; then
        echo "  wrote    README.md"
        echo "  wrote    CLAUDE.md, about writing this paper"
    fi
    echo "  removed  .claude/ CHANGELOG.md .github/ .template/ LICENSE"
    echo "  wrote    Makefile, which includes the engine's document.mk"
    if [[ $study -eq 1 ]]; then
        echo "  removed  README.md CLAUDE.md .gitignore, which the study keeps once at its root"
        echo "  removed  this folder's .gitmodules and empty engine/"
        echo "  set      ENGINE := $engine_rel in the Makefile"
    fi
fi
echo "  kept     $engine_name at $(git -C "$engine_dir" describe --tags 2>/dev/null || echo 'its pinned commit')"

##############################  Phase 4 — git  ################################

# A clone carries the template's commit history, and with it the record of how
# the template was written. That belongs to the template, not to the paper.
#
# Phase 0 has already refused if any ref of the author's exists besides the
# current branch, so what this offers to delete is that branch, the template's
# tags and their commits, and nothing else.
if [[ $in_git -eq 1 ]]; then
    commits=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)
    echo
    printf '  Branch %s has %s commit(s), all of them the clone'"'"'s history.\n' "$branch" "$commits"
    printf '  Replace with a single commit for this paper? This cannot be undone. [y/N]: '
    read -r answer || answer=""

    if [[ "${answer:-n}" =~ ^[Yy] ]]; then
        trap 'echo "[init] FAILED before the history was replaced. Nothing is lost — restore with:" >&2
              echo "[init]        $restore" >&2' ERR

        # --orphan leaves the index and working tree exactly as they are, so the
        # engine gitlink is inherited rather than rebuilt, and .git/modules/ is
        # never touched. submodule.recurse=false in case the user set it globally.
        git -C "$ROOT" -c submodule.recurse=false checkout -q --orphan __paper_init
        git -C "$ROOT" add -A
        # --no-verify: this keeps the template clone's .git, so its hooks and any
        # global core.hooksPath came with it, and they belong to the template.
        git -C "$ROOT" commit -q --no-verify -m "Start $title"
        # The commit made __paper_init a branch, which a later run would
        # refuse, so undoing it deletes the branch as well.
        recover_hint="$restore && git -C $(printf '%q' "$ROOT") branch -D __paper_init"

        # A newly added, globally ignored paper file would be missing from the
        # paper's only commit and say nothing. Checked while that commit is
        # still undoable.
        must_commit=(Makefile .gitmodules)
        if [[ "$layout" == study ]]; then
            must_commit+=(.gitignore .claude/settings.json tests/check-repository.sh)
            for d in "${docs[@]}"; do
                must_commit+=("$d/paper.yml" "$d/main.md" "$d/references.bib" "$d/Makefile")
            done
        else
            must_commit+=(paper.yml main.md references.bib)
        fi
        for f in "${must_commit[@]}"; do
            git -C "$ROOT" ls-files --error-unmatch "$f" >/dev/null 2>&1 \
                || die "$f did not reach the commit. Check core.excludesfile."
        done

        # Everything above this line is undoable by the command the trap prints,
        # and nothing below it is. The message has to change with the fact.
        trap 'echo "[init] FAILED while replacing the history." >&2
              echo "[init]        Your paper is committed on __paper_init and the working tree is intact." >&2
              echo "[init]        The template refs may be partly deleted; finish with:" >&2
              echo "[init]        git -C \"$ROOT\" branch -M '"'"'$branch'"'"'" >&2' ERR

        ############ point of no return: the first ref deletion ############
        for r in ${template_remotes[@]+"${template_remotes[@]}"}; do
            git -C "$ROOT" remote remove "$r"
        done
        # Every ref except the one being kept: refs/stash, notes, refs/original
        # and refs/bisect each hold the old history alive on their own.
        #
        # Filtered with grep -vxF rather than for-each-ref --exclude, which
        # needs git 2.42 — newer than Debian 12 or Ubuntu 22.04 ship. -x -F
        # matches the whole line literally, so a branch name containing regex
        # metacharacters is compared as text; `|| true` covers grep's exit 1
        # when it filters everything out.
        git -C "$ROOT" for-each-ref --format='%(refname)' refs \
          | { grep -vxF "refs/heads/__paper_init" || true; } \
          | awk '{ print "option no-deref"; print "delete " $0 }' \
          | git -C "$ROOT" update-ref --stdin

        # The refs were deleted while HEAD was still __paper_init, so the rename
        # is the last step and cannot leave the branch pointing at deleted refs.
        git -C "$ROOT" branch -q -M "$branch"
        # A remote the author kept still holds the old history, and the branch
        # would track a remote-tracking ref that was just deleted.
        git -C "$ROOT" branch -q --unset-upstream "$branch" 2>/dev/null || true

        # Not reachability roots — gc prunes the old history with these in place.
        # Removed so none is left printing a sha that no longer resolves.
        gitdir=$(git -C "$ROOT" rev-parse --absolute-git-dir)
        rm -f "$gitdir/ORIG_HEAD" "$gitdir/FETCH_HEAD" "$gitdir/MERGE_HEAD" "$gitdir/AUTO_MERGE"
        trap - ERR

        # Hygiene, not the mechanism: the refs are already gone, so a push sends
        # only reachable objects whether or not this succeeds.
        git -C "$ROOT" reflog expire --expire=now --all || true
        if [[ $skip_gc -eq 0 ]]; then
            git -C "$ROOT" gc --prune=now --quiet || true
        fi

        echo "  replaced the template's history with one commit"
        if [[ ${#template_remotes[@]} -gt 0 ]]; then
            echo "  removed  the remotes that point at the template: ${template_remotes[*]}"
        fi
        kept=$(git -C "$ROOT" remote | tr '\n' ' ')
        if [[ -n "$kept" ]]; then
            echo "  kept     your remotes: ${kept% }. The first push of $branch to one of them"
            echo "           replaces the history it holds, so it needs --force."
        fi
    else
        echo "  kept the existing history"
        echo
        # No title in the suggested command: an apostrophe in it would end the
        # quoting and hand the reader something that does not run.
        echo "  Still to do: commit the files this just wrote,"
        echo "               git add -A && git commit"
        [[ $drop_origin -eq 1 ]] && echo "               and repoint origin, which is still the template's."
    fi
fi

# The study's history and index are the study's: init has written files in
# this folder and nothing else, and committing them is the author's act. What
# the folder no longer carries the study's root carries once, and init only
# says so: those files are the study's to write.
if [[ $study -eq 1 ]]; then
    echo
    echo "  left the study's history, index and top-level files as they were"
    echo
    # Only what the root lacks: a study init laid out, or one already set up
    # by hand, carries all three.
    missing=()
    git -C "$_top" check-ignore -q --no-index "$rel/build/main.docx" || missing+=(gitignore)
    grep -qE '^\| To write \| Use \|$|paper-template/blob/.*README\.md#write' "$_top/README.md" 2>/dev/null \
        || missing+=(readme)
    [[ -f "$_top/CLAUDE.md" ]] || missing+=(claude)
    if [[ ${#missing[@]} -eq 0 ]]; then
        echo "  The study's root already ignores $rel/build/ and carries the README"
        echo "  and CLAUDE.md its documents rely on."
    else
        echo "  For $rel/ to be complete, the study's root must carry, once for all"
        echo "  its documents:"
    fi
    for m in ${missing[@]+"${missing[@]}"}; do
        case "$m" in
            gitignore)
                echo "    .gitignore  a rule ignoring each document's build/ folder: 'build/'"
                echo "                covers every folder, '/$rel/build/' this one alone" ;;
            readme)
                echo "    README.md   a pointer to the authoring syntax, the table under \"Write\" in"
                echo "                $syntax_url" ;;
            claude)
                echo "    CLAUDE.md   instructions for Claude covering the documents: prose goes in"
                echo "                each folder's main.md and settings only in its paper.yml; the"
                echo "                syntax is that table, and the build understands nothing else;"
                echo "                nothing under engine/ is ever edited; each target runs from"
                echo "                the root as 'make -C <folder> <target>'" ;;
        esac
    done
    echo
    # make -C and git add take the folder as one argument, quoted for the shell.
    qrel=$(printf '%q' "$rel")
    if [[ "$rel" == */* ]]; then
        echo "  make docs at the study's root builds only the folders directly under it,"
        echo "  so build this document with 'make -C $qrel <target>'."
        echo
    fi
    echo "  Still to do, from $_top:"
    echo "               git add $qrel && git commit"
    echo
    echo "Next: write $rel/main.md, then 'make -C $qrel docx'."
elif [[ "$layout" == study ]]; then
    echo
    echo "Next: write each document's main.md, then 'make docs'."
else
    echo
    echo "Next: write main.md, then 'make docx'."
fi
