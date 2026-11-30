# Working on this repository

This file is for developing the template. `make init` replaces it with a short `CLAUDE.md` about writing the paper, composed in `.template/init-paper.sh`, and deletes `.claude/`, so a paper carries neither these rules nor this allow-list. A document folder in a study repository gets no settings file because a session started at the study's root does not read a `.claude/settings.json` inside a folder; a paper at its own root gets none either, because the allow-list here covers developing the template, not writing a paper. A document folder in a study repository gets no `CLAUDE.md` at all: the study's own, at its root, covers all its documents, and init's closing message says so.

Init refuses to run where the repository's local git configuration sets `paper-template.develop` to true, because on the template's own checkout it would rewrite the template. No clone copies that setting, so set it once in each checkout used to develop the template, with `git config paper-template.develop true`. `.claude/settings.json` also denies `make init` in the forms Claude Code usually writes it. Init is exercised through `make test-init`, on throwaway clones.

## What this is

A paper template. The repository root is the paper — `main.md`, `paper.yml`, `references.bib`, `figures/`, `tables/` — and `engine/` is [manuscript-engine](https://github.com/lorenzoFabbri/manuscript-engine) as a git submodule, pinned to a tagged release. Someone clones this with `--recurse-submodules`, runs `make init`, and writes.

What ships is a skeleton, not a worked example: `main.md` is headings, a References heading over an empty `::: {#refs}` div, and the supplement marker, `figures/`, `tables/` and `checklists/` are empty, and `references.bib` has no entries. Nothing invented, so nothing invented can survive into a submission bundle. The authoring syntax is documented in the table in `README.md`, and `.template/init-paper.sh` copies that table into the README it writes, which is the only reason a paper still has it after init. The table has no other copy, so a change to the syntax is made there.

Two properties are the point of the whole thing, and changes that weaken either are not worth making:

**`paper.yml` is the only file a paper edits.** If a new setting appears, it goes in `paper.yml`, read with `yq` by the targets in the engine's `document.mk` and handed to pandoc as `--metadata-file`. Do not add a Make variable, an environment variable or a second config file. The Makefile's `ENGINE` line is not a setting: it names where the engine sits relative to the document folder, `engine` for a paper at its repository's root, and init writes it. The template's Makefile adds the template's own targets (`init`, `test-init`, `lint-init`) after the include, and init replaces it with the five lines `engine/document.mk` documents, which `make test-init` compares it with.

**A build touches nothing but the local machine.** No fetching styles, no checking for updates, no network. `make docx-live` and `make bib` talk to Zotero on `127.0.0.1:23119` and are the only exceptions; both fail with a clear message when it is not running. `git submodule update --remote` is an act the author takes deliberately, never something a target does.

## The submodule boundary

Everything under `engine/` belongs to the other repository. This one cannot commit a change there, so:

- Never write to `engine/`. A build writing an unignored file inside it leaves the submodule dirty in every paper. `make check` writes only to `engine/tests/papers/*/build/`, which the engine's own `.gitignore` covers.
- Never delete a file the engine tracks. That is why `init-paper.sh` lives here, in `.template/`, and deletes itself rather than something in `engine/`.
- `make check-regenerate` is not a target here. Recording goldens rewrites files the engine owns; it belongs in the engine's own Makefile, where the filter change and the regenerated golden land in one commit.
- Nothing in this repository may need a pip install. The engine reads YAML through `yq` and imports only the standard library, so a paper survives an interpreter upgrade that empties site-packages. Do not add a dependency that would undo that.
- A pipeline or filter change belongs in the engine, followed by a release there and a submodule bump here.

Bumping the pin is three commands, and the tag it lands on must exist on the engine's remote — a pin nobody can fetch is a paper nobody can clone:

```sh
git submodule update --remote engine
git -C engine describe --tags
git add engine && git commit -m "Engine $(git -C engine describe --tags)"
```

## Before committing

```sh
make lint    # shellcheck over the scripts in .template/, yamllint over paper.yml and both workflows, and a JSON check of .template/study/claude-settings.json
make check   # build the engine's test papers and check them against their sources
make test-init   # run init on throwaway clones of the working tree, when init or the files it reads changed
```

Both linters are pinned. Unpinned, `uvx` resolves to whatever is newest, and the same tree starts passing here and failing in CI as default rule sets grow.

`make check` took 38 seconds on this machine at engine 3.6.0. It builds each of the engine's test papers, and a protocol and a manuscript laid out as in a study repository with the engine at the study's root, each as a main DOCX, a supplementary DOCX and a PDF. It also runs the engine's other cases: documents that must stop on a number they cannot trace, one that must stop on an in-text citation under a numeric style, and a live-citation document built without Zotero. It is the engine's suite, run through the pinned engine, so it also tells you whether a bump changed anything. Its recorded renderings were made with the pandoc and pandoc-crossref versions in `engine/tests/papers/TOOLING`, and under other versions a paper can fail that comparison although its output is still faithful to its source. The run then prints a note naming the recorded versions, and the change belongs in the engine, where the renderings are recorded again.

## Testing a change to init

`make init` is destructive, removes itself, and can rewrite git history, so it is tested on throwaway clones and never on this checkout. `make test-init` does that: each case clones this repository, overlays the working tree on the clone and commits it there, so an uncommitted change is what gets tested while the clone stays clean, as init requires. The clone keeps the template's release tags, as a clone from GitHub does, its origin is set to the template's GitHub URL, and its engine comes from the local `engine/`. Init reads its answers from stdin in the order it prompts, and the last answer decides whether the template's history is replaced.

Running init proves nothing on its own, so each case asserts what init leaves behind. After a history replacement that means exactly one commit object in the whole store (the engine's commits live in `.git/modules/engine/objects`, a separate store, so they do not count), no ref but the branch, no remote, the engine still a gitlink at the recorded pin with `branch = release` in `.gitmodules`, a clean working tree, the Makefile the engine documents, the scaffolding gone, and `make docx` working both in the paper and in a co-author's clone of it. A change to init adds a case to `.template/test-init.sh` for each path it adds or alters, and the case is seen to fail with the change reverted.

Init refuses, before touching anything, on: no `Makefile` at the root, an uninitialised `engine/`, an `engine/` that is populated but not a repository, an engine pinned to a commit on no remote branch or tag, a `user.email` that only exists because git synthesised one from the hostname, a branch named `__paper_init` already existing, any ref of the author's besides the current branch (another branch, a stash, or a tag on a commit no remote-tracking branch contains), a dirty working tree, and a journal key or citation style that names no file in the engine. The journal answer `none` is not a refusal: it writes an empty key for a document no journal receives, and `make submit` is then the one target that refuses. Each has its own case in `.template/test-init.sh`, which checks the refusal's message and that nothing changed.

At the root of its repository, init's first question is whether to lay out a paper or a study. A study gets one folder per document named at the next prompt, each with the files a study document holds and its own journal answer, and the study's top-level files, which live in `.template/study/` as real files, so that `make lint` can shellcheck `tests/check-repository.sh`, yamllint the study's workflow and parse `claude-settings.json`: `README.md` and `CLAUDE.md` carry placeholders init fills (the title, the document list, and the README sections a paper's README shares, the syntax table among them), and `claude-settings.json` becomes `.claude/settings.json`, because a `.claude/` folder in the template would be read as the template's own configuration. The paper's files at the root and `LICENSE` go, and the history is offered for replacement as for a paper. `make test-init` checks the exact files of a study, that each copied file is byte for byte the template's, that `make docs`, `make check` and the study's repository check pass, and that a document added later with the folder layout below is built from the root.

Before it asks anything, init checks whether the folder it runs in is the root of its git repository, because a document in a subdirectory has a layout of its own. In a subdirectory of an existing repository, a study repository with `protocol/`, `analysis-plan/` and `manuscript/` sharing one engine at its root, init acts on the folder alone. It skips every check that guards the history replacement, because it replaces nothing; it sets the Makefile's `ENGINE` line to the relative path of the study's `engine/`, writes no file outside the folder and runs no git command that writes. It leaves the folder holding only the document's own files, `paper.yml`, `main.md`, the `Makefile`, `references.bib`, `figures/`, `tables/` and `checklists/`, and deletes the README, `CLAUDE.md`, `LICENSE`, `.gitignore`, `.gitmodules` and empty `engine/`: the study keeps one README, `CLAUDE.md`, `LICENSE` and `.gitignore` for all its documents, and a copy in each folder would drift from the others. Its closing message lists what the study's root must carry instead (an ignore rule for each document's `build/`, a link to the syntax table at the template's release, read from the first numbered heading of `CHANGELOG.md`, and Claude instructions covering the documents), because writing those files is the study's act, not init's. It refuses when the study's root has no initialised engine, when the folder's `engine/` holds anything, and when the folder is a clone of the template with its own `.git` inside a study. The cases in `test-init.sh` that add a document to an existing study check that the study's HEAD, refs, index and top-level files are byte for byte what they were, that each document folder holds exactly its own files, that the closing message names the three root files, and build two documents from the study's root with `make -C`; the fresh-clone case checks that a paper at its own root keeps every file.

The ref check is the one that matters most. Replacing the history deletes every ref, so a stash or a branch the author made would go with the template's, and this script has no way to weigh what that work is worth. It refuses instead. The exception is a tag whose commit a remote-tracking branch contains: the remote still holds that commit, and a fresh clone carries the template's release tags, so refusing them would refuse every clone.

The sweep uses `grep -vxF`, not `for-each-ref --exclude`, which needs git 2.42 — newer than Debian 12 or Ubuntu 22.04 ship. `make test-init` runs init under a `git` shim that exits 129 for `--exclude`, as an old git does; init must still finish, leaving one commit and no stray refs.

A detached HEAD is not a refusal. `symbolic-ref --quiet` with a fallback branch name keeps `set -e` from killing the script there, and `git branch -M` then creates the branch that did not exist. Test it too, because a failure on this path comes after the filesystem has been rewritten.

The commit itself is the last recoverable point. If it fails, because a signing key is not available or a prepare-commit-msg hook (which `--no-verify` does not skip) exits non-zero, the ERR trap prints `git checkout -f <branch>`, which restores every file init wrote or deleted, `.template/` included. `make test-init` makes that commit fail with a signing program that always fails and runs the printed checkout. Every other commit in the tests is unsigned and skips hooks, through `GIT_CONFIG_COUNT`, so the developer's own signing set-up cannot fail a case.
