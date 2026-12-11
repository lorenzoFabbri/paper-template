# paper-template

A template for writing a paper, or the protocol, analysis plan and manuscript of a whole study. Clone it, run `make init`, write Markdown, and get a submission-ready DOCX, a Typst PDF, and a journal-shaped bundle.

It exists because the alternatives all lose something. Word loses reproducibility and version control. LaTeX loses your co-authors. Google Docs loses the bibliography. Writing in Markdown and building the rest keeps the source in git, keeps the citations in Zotero, and still hands your co-authors a Word file they can track-change.

## Requirements

`pandoc`, `pandoc-crossref`, [`yq`](https://github.com/mikefarah/yq) (mikefarah's, v4; Debian and Ubuntu ship a different program under that name), `typst` for `make pdf`, `pdftotext` from poppler, `unzip`, `curl`, and `python3`. Nothing needs installing with pip. On macOS, Homebrew installs every one that the system lacks, and `uv`, whose `uvx` runs the linters:

```sh
brew install pandoc pandoc-crossref yq typst poppler uv
```

The engine is tested with pandoc 3.14, pandoc-crossref 0.3.26 and typst 0.15.1, the versions `engine/tests/papers/TOOLING` records, and `make check` says when yours differ. On Linux, take pandoc, pandoc-crossref, yq and typst from their GitHub releases at those versions, since distributions ship an older pandoc and a different `yq`; pandoc-crossref has to be the build made for the pandoc you install. `make lint` fetches its pinned linters from PyPI through `uvx`, the one command here that reaches the network. `make docx-live` and `make bib` need Zotero with Better BibTeX.

## Start a paper

```sh
git clone --recurse-submodules https://github.com/lorenzoFabbri/paper-template.git my-paper
cd my-paper
make init
```

`--recurse-submodules` matters: the build machinery is a submodule, and without it `engine/` arrives empty. Every target then stops with a message saying so, and `git submodule update --init` fixes it.

`make init` first asks whether to lay out a paper or a study; answer `paper`, the default. It then asks nine questions: title, short title, first author with email and ORCID, affiliation, target journal, citation style and Zotero collection. It lists the journal keys and styles the engine has before asking for them; `none`, the default journal, suits a journal with no profile, and only `make submit` then refuses. At a terminal a wrong key or style is asked again. Init then writes `paper.yml`, replaces this README with one about your paper, writes a short `CLAUDE.md` telling Claude Code how the paper is built, and removes the scaffolding that exists only to develop the template, along with `LICENSE`. It then offers to replace the template's commit history with a single commit for your paper. From then on the repo is your paper.

## Write

Prose lives in `main.md`. Everything after the `{#sec:supp}` heading is supplementary material: `make docx` builds it as its own document, and `make pdf` puts it after the main text in the same PDF.

Metadata and settings live in `paper.yml` and nowhere else: title, authors, affiliations, ORCIDs, target journal, reporting checklists, citation style, Zotero collection, and the results file reported numbers are read from. Change the title there and every output follows.

`main.md` starts as an empty abstract block, the section headings, a References heading over the empty div the reference list fills, and the supplement marker, and nothing else — no worked example to delete, and no invented numbers that could reach a submission bundle by being forgotten. This table is where the syntax lives. `make init` copies it into the README it writes for your paper, together with the two paragraphs before this one, the paragraphs on figures and numbering and the "Numbers from the analysis" subsection below the table, the paragraph under Build on numbers a build cannot trace, and the sections on revision and requirements:

| To write | Use |
|---|---|
| a citation | `[@key]` or `[@one; @two]` |
| an author named in the sentence | `Name et al. [@key]` under a numeric style, the default Vancouver, AMA and Nature among them; `@key` in running text only under an author-date style such as APA, because under a numeric style the build stops on it |
| a figure | `![Caption.](figures/flow.png){#fig:flow}`, referenced as `@fig:flow` |
| a figure in panels | a `::: {#fig:exposure}` div holding each panel, `![Men.](figures/men.png){#fig:exposure-men}`, and ending with the figure's caption; `@fig:exposure-men` prints "Figure 2a" |
| a table | a `::: {#tbl:baseline}` div holding the caption, referenced as `@tbl:baseline` |
| a reference to a section | `{#sec:methods}` on its heading, referenced as `@sec:methods`, which prints the heading's title, "Methods", because no heading is numbered |
| the reference list | an empty `::: {#refs}` div where the list goes; the skeleton has one under `# References {.unnumbered}`, before the supplement boundary. Without a div, the build puts a References heading and the list before the supplement boundary, and `reference-section-title` in `paper.yml` changes the heading's words |
| the supplement boundary | `# Supplementary Material {#sec:supp}` |
| a checklist anchor | `{.checklist-strobe-4}` on a heading, or a `::: {.checklist-record-6}` div; any instrument |
| a Word paragraph style | `::: {.style-abstract}` |
| a note to a co-author | `[the note]{.coauthor-comment author="AL" date="2026-08-12"}` at a point, or `[the passage]{.coauthor-comment author="AL" note="the note"}` about a passage: a Word comment in the DOCX, highlighted in the PDF, and `make submit` stops while one remains |
| a number from the analysis | `[primary.rr]{.result digits=2}`, the value the results file holds under `primary.rr`, rounded to two decimal places |

Figures are files you drop in `figures/` and reference by path, in the format the journal profile asks for (several ask for PDF), which `make submit` checks. A table is a file in `tables/`, produced by whatever makes your tables and named after its placeholder: `tables/baseline.docx` for `{#tbl:baseline}`, in the format the journal profile asks for. `make docx` and `make pdf` show each table in place, under its numbered caption, read from that file, and warn while a placeholder has no file yet. A figure kept as PDF, EPS or TIFF is shown in the DOCX and the PDF through the PNG of the same name beside it, which you add, and `make submit` sends whichever of the two the profile accepts. Neither figures nor tables are authored inline, and both directories start empty.

Numbering is automatic and consistent across the main document and the supplement: main items are `Figure 1`, supplementary items are `Figure S1`, and a reference from the main text to a supplementary figure resolves correctly because both builds see the whole manuscript.

### Authors and affiliations

Every author is an entry under `author:` in `paper.yml`, and every affiliation an entry under `institute:` with an `id` that authors list under their own `institute:`. Affiliations are numbered in the order of the `institute:` block, and `correspondence: true` and `equal_contributor: true` mark the corresponding and the shared authors. Init writes the first author and affiliation from its answers, with a second of each commented out to copy:

```yaml
author:
  - name: "First Author"
    institute: [inst1]
    correspondence: true
    email: "first.author@example.org"
  - name: "Second Author"
    institute: [inst1, inst2]
institute:
  - id: inst1
    name: "First affiliation"
  - id: inst2
    name: "Second affiliation"
```

### Numbers from the analysis

A number the analysis produced is written as a pointer into the file the analysis exports, never typed: `[primary.rr]{.result digits=2}` prints the value that file holds under `primary.rr`, rounded to two decimal places. The file is one JSON object of unrounded numbers, and a key is a dotted path into nested objects, so `primary.rr` reads `{"primary": {"rr": 0.87136}}`. `paper.yml` names the file, relative to the folder `paper.yml` is in. A paper keeps it in its own repository, as `results/results.json`; a study keeps it in `results/` beside the documents, and init writes each document's `paper.yml` with `../results/results.json` already set:

```yaml
build:
  results-file: results/results.json
  results-big-mark: ","      # optional; without it, no thousands separator
```

Rounding is the one R's `formatC(x, format = "f", digits = d)` and `sprintf` use, so a table the analysis formats with either prints the same digits as the text. A negative value carries the minus sign, U+2212, rather than a hyphen. In the DOCX the number is ordinary text, so a correction made there changes nothing in the source; it belongs in the analysis. How to write the file from R, and the rounding rule in full, are in `engine/README.md` under "Numbers from the analysis".

## Build

```sh
make docx       # build/main.docx, and build/supplement.docx once the supplement has text
make pdf        # build/main.pdf, the main text and then the supplement
make bib        # refresh references.bib from your Zotero collection
make submit     # a journal-ready bundle for the journal in paper.yml
make check      # build the engine's test papers, compare each with its recorded rendering and check it against its source
make lint       # yamllint over paper.yml; before init, also yamllint over both CI workflows, shellcheck over the scripts in .template/ and a JSON check of the study's Claude Code settings
make clean      # remove build/
```

The DOCX and the PDF are laid out for review, with every line and page numbered and the text double-spaced, until `paper.yml` sets `line-numbers`, `line-spacing` or `page-numbers`; `engine/README.md` under "Page layout" gives their values. Each `make docx` also writes `build/numbering.tsv`, the number each figure, table and equation label printed, so comparing it with an earlier build's shows what a revision renumbered.

Everything in `build/` is reproducible from `main.md`, `paper.yml` and the files they name, the results file among them, so none of it is tracked.

Every build stops rather than print a number it cannot trace: when a result span's key resolves to nothing in the results file, when its `digits` is missing or is not a whole number from 0 to 99, when the value is not a number, when the results file cannot be read or is not a JSON object, and when `main.md` holds result spans but `paper.yml` names no results file. Every problem is reported before the build stops, each with its line in `main.md` when that line can be found. A document that names a results file but holds no result span builds whether or not the file exists yet, so a protocol can carry the setting before the analysis has run.

## Citations

`make docx` renders citations with citeproc from the committed `references.bib`. It needs no Zotero and no network, so a co-author who clones the repo can build it.

`build.csl` in `paper.yml` names the citation style: `ama`, `apa`, `nature` or `vancouver`, which the engine ships, or the path to a `.csl` file of your own from the folder `paper.yml` is in, such as `styles/my-journal.csl`. Left empty, the paper cites in APA.

`make bib` refreshes `references.bib` from the Zotero collection named in `paper.yml`. Give the collection's path from the library root, with a slash between a collection and the one nested inside it:

```yaml
build:
  zotero-collection: "Projects/My study"
```

With Juris-M in place of Zotero, set `client: jurism` under a top-level `zotero:` in `paper.yml`, and `make bib` and `make docx-live` ask Juris-M instead.

## Revision, and the Word problem

Once reviews come back, the document usually stops being Markdown and becomes a `.docx` passed between co-authors. That is fine, but citations added in Word during that phase have to be real Zotero citations, or the numbering and the bibliography come apart.

`make docx-live` builds for that handoff. Its citations are Zotero field codes rather than formatted text, so anyone with Zotero and the Word plugin can insert, refresh and restyle references inside the document. It needs Zotero running with Better BibTeX, and it is the one build that is not reproducible offline.

Before the first Refresh, install the engine's copy of the document's citation style in Zotero, once: in Zotero's Settings, Cite, choose Add from File… and pick the file `build.csl` names, `engine/styles/vancouver.csl` for the template's default or your own `.csl` file; every later document in that style then refreshes directly. The live DOCX names its style by the id that file declares, and a Zotero with no installed style of that id downloads one from zotero.org on the first Refresh, without asking, which may be a different revision from the one `make docx` used. Opening the document preferences in Word first does not prevent the download, because Zotero checks the style before it shows them. Until the first Refresh, each citation shows as `<Do Zotero Refresh: …>`, the placeholder the Refresh replaces; `engine/README.md`, under "Live citations in Word", has the details.

A bracketed `[@key]` becomes a field. Under an author-date style, an in-text `@key` becomes the author's name followed by a field; under a numeric style `make docx-live` stops on it, as `make docx` and `make pdf` do, and the name is written by hand before a bracketed citation. A key that is not in your library fails the build rather than passing quietly, because a citation that looks finished and cannot be refreshed is worse than no build at all.

Use `make docx` for everything else: it is faster, needs nothing running, and produces the plain formatted citations a journal expects.

## Submission

`make submit` reads the journal key from `paper.yml`, checks the manuscript against the limits you recorded there, renames every artefact to the journal's required filenames, and writes a ZIP.

Limits are checked before anything is copied, and all violations are reported at once:

```
[packager] ERROR: abstract is 341 words, limit 200
[packager] ERROR: 63 references cited, limit 50
```

A cover letter, as `cover-letter.docx`, `.pdf` or `.md` beside `paper.yml`, goes into the bundle under the journal's name for it; `make submit` warns when there is none.

The manuscript is measured from the parsed document rather than from the Markdown, so a cross-reference is never counted as a citation, and figures are numbered in the order they appear in the manuscript rather than by how their filenames sort.

The limits themselves live in `paper.yml`, under `build.limits`, because a number copied from a publisher's page goes stale and the person who can tell whether it is still right is the one about to submit:

```yaml
build:
  journal: aje
  limits:
    abstract: 200
    main_text: 4000
    references: ~
```

`engine/styles/submission-rules/` holds one file per journal, describing what the journal wants each file called and what it requires alongside the manuscript. Each carries a `verified` flag and the URL it was read from; packaging against an unverified profile warns. For a journal the engine has no profile for, or to read one differently, keep a profile of your own in `submission-rules/<journal>.yml` beside `paper.yml`, in the schema `engine/styles/submission-rules/README.md` gives: `make submit` uses it before the engine's of the same name and prints which file it used.

`make submit` builds the manuscript the journal receives into `build/submission/` and leaves `build/main.docx` as co-authors read it. Tables and figures go in place, at the end, or as captions with the files sent separately, as `build.placement` in `paper.yml` says, else the journal's profile, else separately.

A profile also names the reporting checklists the journal's usual article needs, but which apply depends on the study's design, so `paper.yml` can name them instead, and its list replaces the profile's. `make submit` then says which list it used beside the profile's, and expects each checklist as a file in `checklists/` named after it, such as `checklists/strobe.pdf`:

```yaml
build:
  checklists: [strobe, record]
```

## Start a study

A study repository holds several documents, one folder each, beside the study's own code and its checked results, and all of them share one engine at the root. Clone the template as for a paper, run `make init`, and answer `study`:

```sh
git clone --recurse-submodules https://github.com/lorenzoFabbri/paper-template.git my-study
cd my-study
make init
```

Init asks for the document folders, `protocol analysis-plan manuscript` unless you name others, then the paper's questions once for all of them, except the target journal, which it asks for each folder: `none`, the default, suits the protocol and the analysis plan, which go to a data holder and an ethics committee, and the manuscript takes its journal's key. Each folder gets its own `paper.yml`, the skeleton `main.md`, an empty `references.bib`, empty `figures/`, `tables/` and `checklists/`, and a Makefile with `ENGINE := ../engine`. A folder name is lower-case letters, digits, `-` and `_`, and cannot be one the study's root uses for something else, such as `analysis` or `results`.

The study's root gets the rest:

```
Makefile                 make docs, check, lint and clean for every document, from the engine's study.mk
README.md                the layout, the build, the authoring syntax, and what never enters git
CLAUDE.md                instructions for Claude Code covering every document
AI-USE.md                what Claude Code did in the study, completed by you
.gitignore               data/, output/, record-level formats, credentials and build/ at any depth
.claude/settings.json    denies Claude Code reading or editing data/ and output/, and editing engine/
tests/                   check-repository.sh, which make check runs before the engine's suite
analysis/ results/       the analysis code, and the aggregate results the documents read
.github/workflows/       a build of every document with no network
engine/                  the one engine, as a pinned submodule
```

The paper's own files at the root and `LICENSE` go, since the study's work is not the template's to license, and init then offers to replace the template's history with a single commit, as for a paper. Every folder at the root that holds a `paper.yml` is a document, so `make docs` builds a document added later without any change to the Makefile.

## Start a document in a study repository

To add a document to a study that already exists, whether init made it or not, copy the template into a folder of its own and run init there. A study made by hand also needs the engine at its root; add it once, from the study's root, pinned to a release tag:

```sh
git submodule add -b release https://github.com/lorenzoFabbri/manuscript-engine.git engine
git -C engine checkout v3.9.0
git add .gitmodules engine && git commit -m "Add manuscript-engine"
```

Then, for each document, copy the template into its folder without the template's git history, and run init there:

```sh
git clone --depth 1 --branch v1.3.1 https://github.com/lorenzoFabbri/paper-template.git letter
rm -rf letter/.git
make -C letter init
git add letter && git commit -m "Start the letter"
```

Clone the release the study's other documents came from, so the new document expects the engine the study pins; a study init made names it in its own README, under "Add a document". Init sees that `letter/` is a subdirectory of an existing repository and acts on that folder alone. It asks the same nine questions, writes `paper.yml`, and points the Makefile's `ENGINE` line at `../engine`. The folder then holds only what belongs to this one document: `paper.yml`, `main.md`, the `Makefile`, `references.bib`, and the `figures/`, `tables/` and `checklists/` folders. Init deletes the template's `README.md`, `CLAUDE.md`, `LICENSE`, `.gitignore` and `.gitmodules` from the folder, and its empty `engine/`, because the study keeps one of each for all its documents and a copy in every folder would drift from the others. It never touches the study's history, index or top-level files, never adds a submodule, and leaves the commit to you. It refuses, before writing anything, when the study has no initialised `engine/` at its root, and when `letter/` still holds the template's `.git`.

A protocol or an analysis plan goes to a data holder and an ethics committee rather than to a journal, so answer the journal question with `none`. Init then writes `journal: ""` in its `paper.yml`. Every target builds as usual except `make submit`, which refuses with a message saying the document names no journal; set `build.journal` later if the document is ever submitted.

Because init writes nothing at the study's root, the root has to provide three files that every document relies on. A study made by `make init` has all three already. When init finishes it lists whichever the root lacks; in a study made by hand, write each once, and they cover every document you add later:

- `.gitignore`, with a rule that keeps each document's `build/` folder out of git. The line `build/` ignores a folder of that name anywhere in the study; `/manuscript/build/`, one line per document, ignores only those. Add it before the first build, or `git add manuscript` takes the built files along.
- `README.md`, with a pointer to the authoring syntax, which is the table under "Write" in this README. Link it at the template release your documents came from, as `https://github.com/lorenzoFabbri/paper-template/blob/v1.3.1/README.md#write`, so the link keeps describing the syntax your engine understands.
- `CLAUDE.md`, with instructions for Claude Code that cover every document: prose goes in each folder's `main.md`; the folder's `paper.yml` is its only settings file; the authoring syntax is the table the README links, and the build understands nothing else; nothing under `engine/` is ever edited, because a change to the build is made in manuscript-engine and reaches the study by moving the pin; and each target runs from the study's root as `make -C <folder> <target>`.

Every target then runs from the study's root as `make -C manuscript <target>`, or as plain `make <target>` inside the folder. The commands that move the engine to a newer release, under "The engine" below, are run from the study's root and move every document at once.

The engine's own suite, which `make check` runs, builds a protocol and a manuscript from an engine one level up and fails any build that reads or writes outside its own folder other than reading the engine, so every engine release is tested in this layout. Each document can fill the numbers it reports from the file the study's analysis exports, declared in its `paper.yml` as `build.results-file`, usually `../results/results.json` beside the documents; "Numbers from the analysis" below says how.

## The engine

`engine/` is [manuscript-engine](https://github.com/lorenzoFabbri/manuscript-engine), carried as a git submodule and pinned to one tagged release. Pinning is the point: a change to the engine cannot reach a paper that did not ask for it. It pins the engine, not the pandoc that runs it: `make check` tells you whether an upgrade of pandoc or typst has changed what the engine produces. The targets themselves live in the engine's `document.mk`, so moving the pin moves them too. A paper's Makefile is five lines: an `ENGINE :=` line naming the engine's directory relative to the paper, a check that the submodule is not empty, and the include. Every target works from anywhere as `make -C <paper> <target>`.

To ask for it:

```sh
git submodule update --remote engine
git -C engine describe --tags        # what you moved to
git add engine && git commit -m "Engine $(git -C engine describe --tags)"
```

That follows the engine's `release` branch, which only ever points at a tagged release, so a bump never lands on unreleased work. `engine/CHANGELOG.md` says what changed, and `make check` builds the engine's own test papers, compares each with its recorded rendering and checks it against its manuscript, which is how you find out whether your output would move.

On the receiving end, a plain `git pull` leaves the old engine checked out and the paper still builds against it, silently. After any pull that moves the pin, run `git submodule update --init --recursive`. A later `git add -A` with a stale engine would quietly commit the pin backwards.

No build reaches the network or checks for updates. `make docx-live` and `make bib` talk to Zotero on `127.0.0.1:23119` and are the only exceptions; both fail with a clear message when it is not running.

## Layout

```
paper.yml          the only file you edit for a new paper
main.md            prose, main text and supplement
references.bib     empty until `make bib`, or maintained by hand
figures/ tables/ checklists/   empty; drop your files in
build/             outputs, untracked
engine/            the machinery, as a pinned submodule
LICENSE            CC0, for the scaffolding only; init removes it
```

## Licence

The scaffolding — `main.md`, `paper.yml`, the `Makefile`, `.template/` — is CC0: public domain, no attribution, yours to relicense or delete. See `LICENSE`, which init removes, so that a paper or a study carries no licence until its authors choose one. What you write with it was never covered by anything. `engine/` is a separate repository under its own licence; see `engine/LICENSE`.

This template was built with [Claude Code](https://claude.com/claude-code), which wrote much of it under review. That applies to the tool, not to anything you write with it: nothing in a built manuscript, a PDF or a submission bundle records how the tool was made, and `make init` replaces this file with one about your paper.
