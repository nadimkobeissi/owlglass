# SPDX-FileCopyrightText: 2026 Nadim Kobeissi
# SPDX-License-Identifier: GPL-3.0-only

DERIVED_DATA ?= .build
XCODE = xcodebuild -project OwlGlass.xcodeproj -scheme OwlGlass -destination 'platform=macOS' -derivedDataPath "$(DERIVED_DATA)"
APP = dist/OwlGlass.app

# Give local releases a consistent identity for macOS Accessibility.
# Multiple signing identities require an explicit DEVELOPMENT_TEAM.
DEVELOPMENT_TEAM ?= $(shell if [ "$$(security find-identity -v -p codesigning | grep -c 'Apple Development:')" = 1 ]; then \
    security find-certificate -c 'Apple Development:' -p | openssl x509 -subject -nameopt multiline -noout | \
    awk '$$1 == "organizationalUnitName" { print $$NF }'; fi)
ifneq ($(strip $(DEVELOPMENT_TEAM)),)
SIGNING = CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)"
endif

.PHONY: build run test lint release-check icons check-controls check-drag
build:
	$(XCODE) -configuration Release $(SIGNING) CONFIGURATION_BUILD_DIR="$(CURDIR)/dist" build

run: build
	open "$(APP)"

test:
	$(XCODE) -configuration Debug test

lint:
	xcrun swift-format lint --strict --recursive OwlGlass Tests Tools

release-check:
	python3 -B Tools/test_release.py
	python3 Tools/release.py --dry-run

SWIFTC = xcrun --sdk macosx swiftc -swift-version 6
icons check-controls check-drag:
	mkdir -p "$(DERIVED_DATA)"
	$(SWIFTC) -parse-as-library $(SOURCES) Tools/$(TOOL).swift -o "$(DERIVED_DATA)/$(TOOL)"
	"$(DERIVED_DATA)/$(TOOL)"

icons: TOOL = GenerateIcon
icons: SOURCES = OwlGlass/Interface/OwlGlassIcon.swift

check-controls: TOOL = WindowControlsCheck
check-controls: SOURCES = OwlGlass/Core/*.swift OwlGlass/Tracking/WindowProbe.swift

check-drag: TOOL = TaskbarCheck
check-drag: SOURCES = OwlGlass/Core/*.swift OwlGlass/Tracking/*.swift OwlGlass/Interface/*.swift \
    OwlGlass/Preferences.swift OwlGlass/DockSession.swift OwlGlass/OwlGlassController.swift
