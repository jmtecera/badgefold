SWIFTC = xcrun swiftc -swift-version 5 -parse-as-library

.PHONY: all test test-picker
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
