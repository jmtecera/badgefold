# The app gates preference access at runtime on macOS 27.3. Build on any 27.x host.
SWIFTC = xcrun swiftc -target arm64-apple-macosx27.0 -swift-version 5 -parse-as-library
SOURCES = $(wildcard Sources/*.swift)
PREFIX ?= $(HOME)/.local
BIN = $(PREFIX)/bin/badgefold

.PHONY: all test test-picker test-terminal install uninstall archive bundle release
all: .build/badgefold

.build/badgefold: $(SOURCES) Makefile
	mkdir -p .build
	$(SWIFTC) -O $(SOURCES) -o $@

test: .build/badgefold
	$(SWIFTC) -D TESTING $(SOURCES) Tests/Tests.swift -o .build/tests
	.build/tests
	.build/badgefold --help

test-picker:
	mkdir -p .build
	$(SWIFTC) -D TESTING $(SOURCES) Tests/Picker.swift -o .build/picker
	.build/picker

install: .build/badgefold
	@mkdir -p "$(PREFIX)/bin"
	@test ! -L "$(BIN)" || { echo "Existing symlink at $(BIN). Use its package manager to update."; exit 1; }
	install -m 755 .build/badgefold "$(BIN)"
	@echo "Installed $(BIN)"
	@if [ "$$(command -v badgefold)" != "$(BIN)" ]; then echo 'To use this copy in your shell, run export PATH="$(PREFIX)/bin:$$PATH"'; fi

uninstall:
	@test ! -L "$(BIN)" || { echo "Refusing to remove a symlink. Use its package manager to remove it."; exit 1; }
	rm -f "$(BIN)"

test-terminal:
	mkdir -p .build
	$(SWIFTC) -D TESTING $(SOURCES) Tests/TerminalHarness.swift -o .build/terminal-test
	python3 Tests/Terminal.py .build/terminal-test

release: test test-terminal
	bash scripts/release.sh

archive: test
	sh scripts/archive.sh

bundle:
	sh scripts/bundle.sh
