.PHONY: help build release test check bundle bundle-release release-dist stop run clean

TESTING_PLUGIN_DIR := $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing
TEST_FLAGS := $(if $(wildcard $(TESTING_PLUGIN_DIR)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGIN_DIR),)

help:
	@echo "Tei Makefile targets:"
	@echo "  make build           Build Debug binary"
	@echo "  make release         Build Release binary"
	@echo "  make test            Run full Swift Testing suite (93 tests)"
	@echo "  make check           Run unit tests + shellcheck lint"
	@echo "  make bundle          Assemble signed Debug build/Tei.app"
	@echo "  make bundle-release  Assemble signed Release build/Tei.app"
	@echo "  make release-dist    Package DMG, ZIP & SHA256SUMS into build/dist/"
	@echo "  make run             Stop running Tei, rebuild bundle & launch"
	@echo "  make stop            Terminate running Tei process"
	@echo "  make clean           Clean .build and build/ artifacts"

build:
	swift build

release:
	swift build -c release

test:
	swift test $(TEST_FLAGS)

check: test
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck scripts/*.sh; \
	fi

bundle:
	chmod +x scripts/bundle.sh
	./scripts/bundle.sh debug

bundle-release:
	chmod +x scripts/bundle.sh
	./scripts/bundle.sh release

release-dist:
	chmod +x scripts/package-release.sh
	./scripts/package-release.sh

stop:
	@pkill -x Tei 2>/dev/null || true

run: stop bundle
	open -n build/Tei.app

clean:
	swift package clean
	rm -rf build
