#!/usr/bin/env bash
# Checks what must hold for every commit to be publishable: the ignore rules
# keep data, unchecked output, credentials and builds out of git; nothing
# tracked is a file those rules exclude; Claude Code's deny rules are in place;
# and no tracked file or built document names a path on the author's machine.
#
# Run from the repository root by `make check`. Built documents are checked
# only when they exist, so run it after `make docs` to cover them.

set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1

# The repository's own rules alone: a global excludes file on the author's
# machine would hide a rule missing here, and on a case-insensitive file system
# git would match *.rds against fit.RDS where a Linux clone does not.
rules() { git -c core.excludesFile=/dev/null -c core.ignoreCase=false "$@"; }

failures=0
fail() { echo "[check] FAIL: $*" >&2; failures=$((failures + 1)); }

# A home directory or a macOS temporary directory. The brackets keep this file
# from matching itself.
machine_path='(/Users/[A-Za-z0-9._-]+/|/home/[A-Za-z0-9._-]+/|[A-Za-z]:\\Users\\|/var/fold[e]rs/|/private/va[r]/)'

# 1. Paths that must be ignored wherever they appear. check-ignore --no-index
#    asks the rules alone, so nothing needs to exist on disk.
must_ignore=(
  data/cohort.csv
  analysis/data/extract.csv
  cohort/data/x
  output/model.csv
  analysis/output/table.csv
  analysis/fit.rds analysis/fit.RDS analysis/session.RData analysis/x.rdata analysis/x.rda
  analysis/cohort.parquet analysis/cdm.duckdb analysis/x.qs2 analysis/x.sas7bdat
  .Renviron analysis/.Renviron .env .env.local
  analysis/server.pem analysis/server.key
  manuscript/build/main.pdf
  .claude/settings.local.json
)
for p in "${must_ignore[@]}"; do
  rules check-ignore -q --no-index -- "$p" || fail "$p is not ignored"
done

# What the documents read and what the analysis writes as code must stay
# trackable.
must_track=(
  results/results.json
  results/table-1.csv
  analysis/model.R
  manuscript/main.md
  manuscript/figures/figure-1.png
)
for p in "${must_track[@]}"; do
  rules check-ignore -q --no-index -- "$p" && fail "$p is ignored but must be trackable"
done

# 2. Nothing already tracked is a file the rules exclude. A file added before
#    a rule, or with `git add -f`, would otherwise stay in every later commit.
tracked_ignored=$(rules ls-files -ci --exclude-standard)
[ -z "$tracked_ignored" ] || fail "tracked files that the ignore rules exclude:
$tracked_ignored"

# 3. Claude Code's deny rules. A leading / anchors a rule at the repository's
#    root; without it a rule covers only the folder Claude Code is in.
for rule in 'Read(/**/data/**)' 'Read(/**/output/**)' 'Edit(/**/data/**)' 'Edit(/**/output/**)' 'Edit(/engine/**)' \
            'Read(/**/.Renviron)' 'Read(/**/.env)' 'Read(/**/.env.*)' 'Read(/**/*.pem)' 'Read(/**/*.key)' \
            'Read(/**/*.p12)' 'Read(/**/*.pfx)'; do
  python3 - "$rule" <<'PY' || fail ".claude/settings.json does not deny $rule"
import json, sys
deny = json.load(open(".claude/settings.json")).get("permissions", {}).get("deny", [])
sys.exit(0 if sys.argv[1] in deny else 1)
PY
done

# 4. No machine path in a tracked file. The engine is a submodule with its own
#    checks, so git grep does not descend into it.
hits=$(git grep -nIE "$machine_path" -- . ':!engine')
[ -z "$hits" ] || fail "machine paths in tracked files:
$hits"

# 5. No machine path in a built document, in its text or its metadata. grep
#    reads to the end instead of stopping at a match with -q: under pipefail,
#    unzip or pdftotext killed by SIGPIPE would make a match look like none.
shopt -s nullglob
for f in */build/*.docx; do
  unzip -p "$f" | LC_ALL=C grep -aE "$machine_path" >/dev/null && fail "$f names a machine path"
done
for f in */build/*.pdf; do
  LC_ALL=C grep -aqE "$machine_path" "$f" && fail "$f names a machine path"
  if command -v pdftotext >/dev/null; then
    pdftotext -q "$f" - | grep -E "$machine_path" >/dev/null && fail "the text of $f names a machine path"
  fi
done

if [ "$failures" -gt 0 ]; then
  echo "[check] $failures check(s) failed" >&2
  exit 1
fi
echo "[check] repository clean"
