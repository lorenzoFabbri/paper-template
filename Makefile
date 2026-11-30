# Build targets for a paper. Run `make help` for the list.
#
# The targets live in the engine, a git submodule pinned to a tagged release,
# in its document.mk; every setting comes from paper.yml. Init replaces this
# file with the five lines the engine's document.mk documents, with ENGINE set
# to where the engine sits relative to the document.
ENGINE := engine

# `make init` is exempt, because a copy of the template in a study's folder has
# an empty engine/ of its own and uses the study's, which init finds itself.
ifeq ($(wildcard $(ENGINE)/document.mk),)
ifneq ($(MAKECMDGOALS),init)
$(error $(ENGINE)/ is empty: the engine is a git submodule. Run: git submodule update --init)
endif
else
include $(ENGINE)/document.mk
endif

# >>> template-init
# The template's own targets. Init writes a new Makefile without them.
.PHONY: init lint-init test-init
help::
	@echo "make init       turn this template into your paper (run once, first)"
	@echo "make test-init  run init on throwaway clones and check what it leaves"
lint: lint-init
# The workflows and scripts are linted here, not in `lint`, because init
# deletes .github/ and .template/.
lint-init:
	@uvx --quiet --from "$(SHELLCHECK)" shellcheck --shell=bash \
		"$(ROOT)/.template/init-paper.sh" "$(ROOT)/.template/test-init.sh" \
		"$(ROOT)/.template/study/tests/check-repository.sh"
	@uvx --quiet "$(YAMLLINT)" -c "$(ENGINE_DIR)/.yamllint" \
		"$(ROOT)/.github/workflows/" "$(ROOT)/.template/study/.github/workflows/"
	@python3 -m json.tool "$(ROOT)/.template/study/claude-settings.json" >/dev/null
# Runs init on throwaway clones of the working tree and checks the result.
test-init:
	@"$(ROOT)/.template/test-init.sh"
init:
	@"$(CURDIR)/.template/init-paper.sh" "$(CURDIR)"
# <<< template-init
