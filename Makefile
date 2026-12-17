SWIFTC = xcrun swiftc -swift-version 5 -parse-as-library
PREFIX ?= $(HOME)/.local
BIN = $(PREFIX)/bin/badgefold

.PHONY: all test test-picker install uninstall
all: .build/badgefold

.build/badgefold: Sources/badgefold.swift
	mkdir -p .build
	$(SWIFTC) -O $< -o $@

test: .build/badgefold
	$(SWIFTC) -D TESTING Sources/badgefold.swift Tests/Tests.swift -o .build/tests
	.build/tests
	.build/badgefold --help

test-picker:
	mkdir -p .build
	$(SWIFTC) -D TESTING Sources/badgefold.swift Tests/Picker.swift -o .build/picker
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
