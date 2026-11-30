# Working in this study

`README.md` describes the layout and the build.

## The study

- Start Claude Code at the study's root. A session started inside a document folder does not load `.claude/settings.json`, so its deny rules are off: if your working directory is not the study's root, stop and ask to be restarted there.
- Never read delivered data or the analysis's unchecked output: any `data/` or `output/` folder, or a file copied from either, nor a credential such as `.Renviron`, `.env` or a key. `.claude/settings.json` denies them to Claude Code's file tools and to the shell commands it recognises, such as `cat`; this rule covers every other way of reading them, a script included.
- Every number reported in a document is a result span, `[key]{.result digits=N}`, read from `results/results.json`. Never type one.
- An analysis plan is fixed and dated before the data are prepared.
- Every commit is written to be publishable: no credentials, personal data or machine-specific paths. Run `make docs` and then `make check` before committing; the check fails on what it can detect of these.

## The documents

Every folder at the root that holds a `paper.yml` is one document, written in Markdown and built by manuscript-engine.

- Prose is in the folder's `main.md`. Everything after the `# Supplementary Material {#sec:supp}` heading is the supplement.
- The authoring syntax (citations, figures, tables, section references, the reference list, the supplement boundary, checklist anchors, Word styles, notes to co-authors, result spans) is the table under "Writing" in `README.md`. The build understands what that table lists and nothing else.
- The folder's `paper.yml` is its only settings file: title, authors, affiliations, journal, citation style, Zotero collection, results file and the journal's limits. A new setting goes there, never into a Make variable, an environment variable or a second config file.
- `engine/` is a git submodule of manuscript-engine pinned to a tagged release and shared by every document. Never edit, add or delete anything under it; a change to the build is made in manuscript-engine, released there, and pinned with the commands in `README.md`.
- Run a document's targets from the root as `make -C <folder> <target>`: `docx`, `pdf`, `submit`, `lint` and `clean`; `make docs` builds every document. Outputs go to the folder's `build/`, which is not tracked.
- `make bib` rewrites the folder's `references.bib` from Zotero, and `make docx-live` needs Zotero running. Both reach Zotero on 127.0.0.1:23119, and `make lint` fetches its pinned linter with uvx; no other target uses the network.
