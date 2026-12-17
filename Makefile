SWIFTC = xcrun swiftc -swift-version 5 -parse-as-library
.PHONY: all
all: .build/badgefold

.build/badgefold: Sources/badgefold.swift
	mkdir -p .build
	$(SWIFTC) -O $< -o $@
