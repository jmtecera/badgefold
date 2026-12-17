# The app gates preference access at runtime on macOS 27.3. Build on any 27.x host.
SWIFTC = xcrun swiftc -target arm64-apple-macosx27.0 -swift-version 5 -parse-as-library
SOURCES = $(wildcard Sources/*.swift)
PREFIX ?= $(HOME)/.local

.PHONY: all test test-picker test-terminal test-ui install uninstall archive bundle release
all: .build/badgefold

.build/badgefold: $(SOURCES) Sources/com.github.jmtecera.badgefold.reapply.plist Sources/Info.plist docs/assets/badgefold.png scripts/package-app.sh Makefile
	mkdir -p .build
	$(SWIFTC) -O $(SOURCES) -o .build/badgefold-bin
	sh scripts/package-app.sh build

test: .build/badgefold
	$(SWIFTC) -D TESTING $(SOURCES) Tests/Tests.swift -o .build/tests
	.build/tests
	.build/badgefold --help

test-picker:
	mkdir -p .build
	$(SWIFTC) -D TESTING $(SOURCES) Tests/Picker.swift -o .build/picker
	.build/picker

install: .build/badgefold
	sh scripts/package-app.sh install "$(PREFIX)"

uninstall:
	sh scripts/package-app.sh uninstall "$(PREFIX)"

test-terminal:
	mkdir -p .build
	$(SWIFTC) -D TESTING $(SOURCES) Tests/TerminalHarness.swift -o .build/terminal-test
	python3 Tests/Terminal.py .build/terminal-test

test-ui: .build/badgefold
	.build/BadgeFold.app/Contents/MacOS/badgefold --test-ui

release: test test-terminal
	bash scripts/release.sh

archive: test
	sh scripts/archive.sh

bundle:
	sh scripts/bundle.sh

.PHONY: test-helper
test-helper:
	mkdir -p .build
	@set -eu; dir=$$(mktemp -d "$$PWD/.build/badgefold-test-XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	$(SWIFTC) -D TESTING $(SOURCES) Tests/IconHelper.swift -o "$$dir/test-helper"; \
	"$$dir/test-helper"
