# {{TITLE}}

One repository per study: its documents, its code and its checked results. It is private while the study runs and public once the paper is published, so every commit is written to be publishable.

## Layout

| Path | Holds |
|---|---|
| a folder per document, such as `protocol/` or `manuscript/` | one document each, with its own `paper.yml` and `main.md`; every folder at the root that holds a `paper.yml` is one |
| `engine/` | manuscript-engine, a git submodule pinned to a tagged release and shared by every document |
| `analysis/` | the analysis code, which reads the data from outside the repository |
| `results/` | aggregate results that passed disclosure control, and `results.json`, which the documents read |
| `tests/` | the check that the repository is publishable, run by `make check` |
| `AI-USE.md` | what Claude Code did in the study |

## Writing

Each document's prose lives in its folder's `main.md`. Everything after the `{#sec:supp}` heading is supplementary material: `make -C <folder> docx` builds it as its own document, and `make -C <folder> pdf` puts it after the main text in the same PDF. Metadata and settings (title, authors, affiliations, target journal, citation style, and the results file reported numbers are read from) live in the folder's `paper.yml`, and nowhere else.

{{WRITING}}

## Building

Clone with `git clone --recurse-submodules`, or `engine/` arrives empty. Then, from the root:

```sh
make docs                     # the DOCX and the PDF of every document
make check                    # the repository check, then the engine's test suite once
make lint                     # yamllint over every document's paper.yml
make -C <folder> submit       # the journal bundle named in that folder's paper.yml
```

Every folder at the root that holds a `paper.yml` is a document, and `make <folder>` builds its DOCX and PDF. Any target of one document runs as `make -C <folder> <target>`: `docx`, `pdf`, `submit`, `bib`, `docx-live`, `lint` and `clean`. `make submit` refuses for a document whose `paper.yml` names no journal, as a protocol's and an analysis plan's usually do. Outputs go to each folder's `build/`, which is not tracked.

Start Claude Code from the root as well: a session started inside a document folder does not load the root's `.claude/settings.json`, which denies it the data.

### Add a document

Copy the template into a folder of its own, at the release this study was made from, and run init there; init sees the study around the folder, writes only the document's own files, and points its Makefile at the study's engine:

```sh
git clone --depth 1 --branch {{TEMPLATE_RELEASE}} https://github.com/lorenzoFabbri/paper-template.git letter
rm -rf letter/.git
make -C letter init
git add letter && git commit -m "Start the letter"
```

`make docs` builds the new folder with the others. Authors, affiliations and every other setting are per document, in each folder's `paper.yml`, so a change to an author list is made in each document that lists them.

{{STOPS}}

## Revision

{{REVISION}}

## The engine

`engine/` is a git submodule holding the build machinery, pinned to one tagged release and shared by every document. It is not part of this repository beyond the commit it points at, so the build machinery stays as it is until you move the pin. Pandoc, pandoc-crossref and typst are not pinned; `make check` tells you when an upgrade of them has changed what the engine produces. Someone who cloned without `--recurse-submodules` runs `git submodule update --init`, and after any `git pull` that moves the pin, `git submodule update --init --recursive`: a plain pull leaves the old engine in place and the documents still build, silently, against it.

To move every document to a newer engine, a deliberate act that no build takes, run from the root:

```sh
git submodule update --remote engine
git -C engine describe --tags        # what you moved to
git add engine && git commit -m "Engine $(git -C engine describe --tags)"
```

`engine/CHANGELOG.md` says what changed, and `make check` builds the engine's own test papers and tells you whether the documents' output would move with it.

## What never enters the repository

The delivered data and the analysis's unchecked output stay where the analysis runs; `.gitignore` keeps any `data/` or `output/` folder out of git, along with record-level and database formats, credentials and built documents. `make check` fails if one of those rules is missing, if a tracked file is one they exclude, if Claude Code's deny rules for data, output and credentials in `.claude/settings.json` are gone, or if a tracked file or a built document names a path on the author's machine; run it after `make docs` so that it covers the built documents.

The study master file holds the dated versions of the protocol and the analysis plan, what was filed with the data holder and the ethics committee, declarations, signed commitments, correspondence, reviewer reports and the co-authors' Word rounds. It is kept outside git.

## Going public

At publication the whole history is scanned for credentials and personal data before the repository is opened. If the scan finds anything, a single-commit snapshot of the current tree is published in its place.

## Requirements

{{REQUIREMENTS}}
