SWIFTC = xcrun swiftc -swift-version 5 -parse-as-library
.PHONY: all test
all: .build/badgefold

.build/badgefold: Sources/badgefold.swift
	mkdir -p .build
	$(SWIFTC) -O $< -o $@

test: .build/badgefold
	$(SWIFTC) -D TESTING Sources/badgefold.swift Tests/Tests.swift -o .build/tests
	.build/tests
	.build/badgefold --help
