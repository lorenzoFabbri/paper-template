# Build targets for a paper. Run `make help` for the list.
#
# Every setting comes from paper.yml. There are no variables to pass on the
# command line, and the one line here that names a path, ENGINE, is written
# by init.
#
# The engine is a git submodule pinned to a tagged release. It is not part of
# this repository's history beyond the commit it points at, so a paper builds
# the same way in five years as it does today.

# CURDIR rather than $(abspath $(MAKEFILE_LIST)): make's path functions split
# their argument on whitespace, so a paper kept under "My Papers/" would
# otherwise resolve to nothing. It is also why `make -C <folder>` works from
# anywhere.
ROOT := $(CURDIR)

# Where the engine sits, relative to this folder. A paper at the root of its
# own repository has it at engine; a document in a study repository shares the
# study's single engine, one level up at ../engine.
ENGINE := engine
ENGINE_DIR := $(ROOT)/$(ENGINE)
BUILD := $(ROOT)/build

PAPER_YML := $(ROOT)/paper.yml
MAIN_MD := $(ROOT)/main.md
REFERENCES_BIB := $(ROOT)/references.bib

DRIVER := $(ENGINE_DIR)/run-pipeline.sh
PACKAGER := $(ENGINE_DIR)/rename_for_submission.py
PIPELINE_YML := $(ENGINE_DIR)/pipeline.yml

# Read once, with := rather than =, so yq runs a fixed number of times instead
# of once per expansion.
JOURNAL := $(shell yq -r '.build.journal // ""' "$(PAPER_YML)" 2>/dev/null)
CSL_NAME := $(shell yq -r '.build.csl // ""' "$(PAPER_YML)" 2>/dev/null)
TYPST_THEME := $(shell yq -r '.build.typst-theme // ""' "$(PAPER_YML)" 2>/dev/null)
ZOTERO_COLLECTION := $(shell yq -r '.build.zotero-collection // ""' "$(PAPER_YML)" 2>/dev/null)

CSL_FILE := $(ENGINE_DIR)/styles/$(CSL_NAME).csl

# A reference-doc.docx beside paper.yml overrides the engine's; without either,
# pandoc's built-in DOCX styles are used. Which of the three applies is decided
# by the driver, which can test a path containing spaces and make cannot.
REFERENCE_DOCX := $(ROOT)/reference-doc.docx

# Pinned: unpinned, uvx resolves to whatever is newest, so the same tree
# passes on one machine and fails on another as default rule sets grow.
SHELLCHECK := shellcheck-py==0.11.0.1
YAMLLINT := yamllint@1.38.0

DOCX_MAIN := $(BUILD)/main.docx
DOCX_SUPP := $(BUILD)/supplement.docx
PDF := $(BUILD)/main.pdf

.PHONY: help docx docx-live pdf bib submit check lint clean precheck engine-present

help:
	@echo "make docx       build main.docx + supplement.docx"
	@echo "make docx-live  same, with live Zotero citations you can refresh in Word"
	@echo "make pdf        build main.pdf via Typst (main text and supplement in one file)"
	@echo "make bib        refresh references.bib from your Zotero collection"
	@echo "make submit     package a journal-ready bundle for build.journal"
	@echo "make check      build the engine's test papers and check them against their manuscripts"
	@echo "make lint       yamllint over paper.yml"
	@echo "make clean      remove build/"
	@test -f "$(ROOT)/.template/init-paper.sh" \
		&& echo "make init       turn this template into your paper (run once, first)" \
		|| true

# Cloning without --recurse-submodules leaves the engine an empty directory,
# and every target below would otherwise fail with a bare "No such file or
# directory" from the shell.
engine-present:
	@test -f "$(DRIVER)" || { \
		echo "[paper] ERROR: $(ENGINE)/ is empty — the engine is a git submodule." >&2; \
		echo "[paper]        Run: git submodule update --init" >&2; exit 1; }

# yq reads build.journal and build.csl, so a missing yq surfaces as an empty
# setting and an error blaming paper.yml. Every target that reads it says so.
have-yq:
	@command -v yq >/dev/null || { \
		echo "[paper] ERROR: yq not on PATH; paper.yml cannot be read." >&2; \
		echo "[paper]        Install mikefarah/yq v4: https://github.com/mikefarah/yq" >&2; exit 1; }

precheck: engine-present have-yq
	@test -f "$(PAPER_YML)" || { echo "[paper] ERROR: paper.yml missing" >&2; exit 1; }
	@test -f "$(MAIN_MD)" || { echo "[paper] ERROR: main.md missing" >&2; exit 1; }
	@yq -e '.build' "$(PAPER_YML)" >/dev/null 2>&1 || { echo "[paper] ERROR: paper.yml has no build: block, or is not valid YAML" >&2; exit 1; }
	@mkdir -p "$(BUILD)"

# An empty setting in paper.yml must not reach the driver as a bare flag.
# Paths are passed whether or not they exist; the driver resolves them.
_DOCX_OPTS = $(if $(CSL_NAME),--csl-name "$(CSL_NAME)" --csl "$(CSL_FILE)",)
_DOCX_OPTS += --reference-doc "$(REFERENCE_DOCX)"

docx: precheck
	@test -f "$(REFERENCES_BIB)" || { echo "[paper] ERROR: references.bib missing; run 'make bib'" >&2; exit 1; }
	@"$(DRIVER)" --input "$(MAIN_MD)" --metadata-file "$(PAPER_YML)" \
		--pipeline "$(PIPELINE_YML)" --format docx --bib-mode static \
		$(_DOCX_OPTS) --bibliography "$(REFERENCES_BIB)" \
		--out-main "$(DOCX_MAIN)" --out-supplement "$(DOCX_SUPP)"
	@echo "[paper] $(DOCX_MAIN)"
	@echo "[paper] $(DOCX_SUPP)"

# Citations become Zotero fields rather than formatted text, so co-authors can
# add and refresh references in Word during revision.
docx-live: precheck
	@"$(DRIVER)" --input "$(MAIN_MD)" --metadata-file "$(PAPER_YML)" \
		--pipeline "$(PIPELINE_YML)" --format docx --bib-mode live \
		$(_DOCX_OPTS) --bibliography "$(REFERENCES_BIB)" \
		--out-main "$(DOCX_MAIN)" --out-supplement "$(DOCX_SUPP)"
	@echo "[paper] $(DOCX_MAIN)"
	@echo "[paper] Before the first Refresh, install $(ENGINE)/styles/$(CSL_NAME).csl in Zotero once"
	@echo "[paper] (Settings, Cite, Add from File…), or Zotero downloads a style of its id from zotero.org."

pdf: precheck
	@test -f "$(REFERENCES_BIB)" || { echo "[paper] ERROR: references.bib missing; run 'make bib'" >&2; exit 1; }
	@"$(DRIVER)" --input "$(MAIN_MD)" --metadata-file "$(PAPER_YML)" \
		--pipeline "$(PIPELINE_YML)" --format typst --bib-mode static \
		$(if $(TYPST_THEME),--theme "$(TYPST_THEME)",) \
		$(if $(CSL_NAME),--csl-name "$(CSL_NAME)" --csl "$(CSL_FILE)",) \
		--bibliography "$(REFERENCES_BIB)" --out "$(PDF)"
	@echo "[paper] $(PDF)"

bib: engine-present have-yq
	@test -n "$(ZOTERO_COLLECTION)" || { echo "[paper] ERROR: set build.zotero-collection in paper.yml" >&2; exit 1; }
	@"$(ENGINE_DIR)/refresh-bib.sh" "$(ZOTERO_COLLECTION)" "$(REFERENCES_BIB)"

# The journal is checked before the build, so a missing key fails in a second
# rather than after two pandoc runs. An empty key is a document no journal
# receives, a protocol or an analysis plan, and only this target needs one.
submit: engine-present have-yq
	@test -n "$(JOURNAL)" || { \
		echo "[paper] ERROR: paper.yml names no journal (build.journal is empty), so there is nothing to package." >&2; \
		echo "[paper]        Every other target builds without one. To package for a journal, set" >&2; \
		echo "[paper]        build.journal to a file name in $(ENGINE)/styles/submission-rules/." >&2; exit 1; }
	@test -f "$(ENGINE_DIR)/styles/submission-rules/$(JOURNAL).yml" || { echo "[paper] ERROR: no profile for journal '$(JOURNAL)'" >&2; exit 1; }
	@$(MAKE) --no-print-directory docx
	@python3 "$(PACKAGER)" --paper-root "$(ROOT)" --journal "$(JOURNAL)" \
		--out "$(BUILD)/submission-$(JOURNAL).zip"

# The engine's own suite: it builds its test papers with this same driver,
# compares each with its recorded rendering and checks it against its
# manuscript. Run it after a pandoc upgrade, or
# after moving to a newer engine, to see whether your output would change.
#
# Recording the goldens again is `make check-regenerate` in the engine's own
# repository. It rewrites files this paper does not own.
check: engine-present
	@"$(ENGINE_DIR)/tests/run-tests.sh"

lint: engine-present
	@uvx --quiet "$(YAMLLINT)" -c "$(ENGINE_DIR)/.yamllint" "$(PAPER_YML)"
	@echo "[paper] lint clean"

clean:
	@rm -rf "$(BUILD)"
	@echo "[paper] removed $(BUILD)"

# >>> template-init
# Turns the template into your paper: writes paper.yml, replaces the README,
# and removes the template's own scaffolding along with this whole block. The
# block is self-contained, so deleting it leaves no target and no .PHONY entry
# behind — which is why `init` is absent from the .PHONY line above.
.PHONY: init lint-init test-init
lint: lint-init
# The workflow is linted here, not in `lint`, because init deletes .github/.
lint-init: engine-present
	@uvx --quiet --from "$(SHELLCHECK)" shellcheck --shell=bash \
		"$(ROOT)/.template/init-paper.sh" "$(ROOT)/.template/test-init.sh"
	@uvx --quiet "$(YAMLLINT)" -c "$(ENGINE_DIR)/.yamllint" "$(ROOT)/.github/workflows/"
# Runs init on throwaway clones of the working tree and checks the result.
test-init: engine-present
	@"$(ROOT)/.template/test-init.sh"
# No engine-present: in a study repository the engine is the study's, which
# init finds and checks itself, and an empty engine/ beside it is expected.
init:
	@"$(ROOT)/.template/init-paper.sh" "$(ROOT)"
# <<< template-init
