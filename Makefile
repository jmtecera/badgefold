# macOS 27.3 is required before opening live settings. CI can build on any 27.x host.
SWIFTC = xcrun swiftc -target arm64-apple-macosx27.0 -swift-version 5 -parse-as-library -j$(shell sysctl -n hw.activecpu)
SOURCES = $(wildcard Sources/*.swift)
PREFIX ?= $(HOME)/.local
TEST = $(SWIFTC) -D TESTING $(filter %.swift,$^) -o $@

.PHONY: all test test-picker test-terminal test-ui test-package install uninstall archive bundle release
all: .build/badgefold

.build:
	mkdir -p $@

.build/badgefold-bin: $(SOURCES) Makefile | .build
	$(SWIFTC) -O $(SOURCES) -o $@

.build/badgefold: .build/badgefold-bin Sources/Info.plist LICENSE NOTICES.txt docs/assets/badgefold.png scripts/package-app.sh Makefile
	sh scripts/package-app.sh build

.build/tests: Tests/Tests.swift $(SOURCES) Makefile | .build
	$(TEST)

.build/menu-bar-tests: Tests/MenuBarTests.swift Sources/MenuBar.swift Sources/Common.swift Makefile | .build
	$(TEST)

.build/legacy-tests: Tests/LegacyTests.swift Sources/Legacy.swift Sources/Settings.swift Sources/Common.swift Makefile | .build
	$(TEST)

.build/window-tests: Tests/WindowTests.swift Sources/BadgeFoldWindow.swift Sources/WindowModel.swift Sources/Views.swift Sources/Common.swift Makefile | .build
	$(TEST)

.build/picker-tests: Tests/Picker.swift $(SOURCES) Makefile | .build
	$(TEST)

.build/terminal-tests: Tests/TerminalHarness.swift Sources/Terminal.swift Sources/Command.swift Sources/Common.swift Makefile | .build
	$(TEST)

test: .build/badgefold .build/tests .build/menu-bar-tests .build/legacy-tests
	.build/menu-bar-tests
	.build/legacy-tests
	.build/tests
	.build/badgefold --help

test-picker: .build/picker-tests
	.build/picker-tests

test-terminal: .build/terminal-tests
	python3 Tests/Terminal.py .build/terminal-tests

test-ui: .build/window-tests
	.build/window-tests

test-package: .build/badgefold
	sh Tests/Package.sh

install: .build/badgefold
	sh scripts/package-app.sh install "$(PREFIX)"

uninstall:
	sh scripts/package-app.sh uninstall "$(PREFIX)"

release: test test-terminal test-package
	bash scripts/release.sh

archive: test
	sh scripts/archive.sh

bundle:
	sh scripts/bundle.sh
