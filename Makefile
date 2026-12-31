.PHONY: build release test bundle bundle-release release-dist stop run clean

TESTING_PLUGIN_DIR := $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing
TEST_FLAGS := $(if $(wildcard $(TESTING_PLUGIN_DIR)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGIN_DIR),)

build:
	swift build

release:
	swift build -c release

test:
	swift test $(TEST_FLAGS)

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
