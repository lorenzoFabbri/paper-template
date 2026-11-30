ENGINE := engine
ifeq ($(wildcard $(ENGINE)/study.mk),)
$(error $(ENGINE)/ is empty: the engine is a git submodule. Run: git submodule update --init)
endif
include $(ENGINE)/study.mk

# The study's own check runs before the engine's suite, and covers the built
# documents only when they exist, so run `make docs` first to include them.
.PHONY: check-repository
check: check-repository
check-repository:
	@tests/check-repository.sh

help::
	@echo "make check   also checks first that the repository is publishable (make check-repository)"
