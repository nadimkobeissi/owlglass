# SPDX-FileCopyrightText: 2026 Nadim Kobeissi
# SPDX-License-Identifier: GPL-3.0-only

DERIVED_DATA ?= .build
XCODE = xcodebuild -project OwlGlass.xcodeproj -scheme OwlGlass -destination 'platform=macOS' -derivedDataPath "$(DERIVED_DATA)"
APP = dist/OwlGlass.app
CHECK_APP = .build/PlacementCheck.app

# Give local releases a consistent identity for macOS Accessibility.
# Multiple signing identities require an explicit DEVELOPMENT_TEAM.
DEVELOPMENT_TEAM ?= $(shell if [ "$$(security find-identity -v -p codesigning | grep -c 'Apple Development:')" = 1 ]; then security find-certificate -c 'Apple Development:' -p | openssl x509 -subject -nameopt multiline -noout | awk '$$1 == "organizationalUnitName" { print $$NF }'; fi)
ifneq ($(strip $(DEVELOPMENT_TEAM)),)
SIGNING = CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)"
endif

.PHONY: build run test release-check icons check-placement check-controls check-desktop check-drag check-launcher benchmark benchmark-titles lint
build:
	$(XCODE) -configuration Release $(SIGNING) CONFIGURATION_BUILD_DIR="$(CURDIR)/dist" build

run: build
	open "$(APP)"

test:
	$(XCODE) -configuration Debug test

release-check:
	python3 Tools/release.py --dry-run

icons:
	mkdir -p .build
	xcrun --sdk macosx swiftc -swift-version 6 OwlGlass/Interface/OwlGlassIcon.swift Tools/GenerateIcon.swift -o .build/GenerateIcon
	.build/GenerateIcon

check-placement:
	mkdir -p "$(CHECK_APP)/Contents/MacOS"
	cp Tools/PlacementCheck.plist "$(CHECK_APP)/Contents/Info.plist"
	xcrun --sdk macosx swiftc -swift-version 6 Tools/PlacementCheck.swift -o "$(CHECK_APP)/Contents/MacOS/PlacementCheck"
	codesign --force --sign - "$(CHECK_APP)"
	"$(CHECK_APP)/Contents/MacOS/PlacementCheck"

check-controls:
	mkdir -p .build
	xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library OwlGlass/Core/*.swift OwlGlass/Tracking/WindowProbe.swift Tools/WindowControlsCheck.swift -o .build/WindowControlsCheck
	.build/WindowControlsCheck

check-desktop:
	mkdir -p .build
	xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library OwlGlass/Core/*.swift OwlGlass/Tracking/DesktopSession.swift Tools/DesktopCheck.swift -o .build/DesktopCheck
	.build/DesktopCheck

check-drag:
	mkdir -p .build
	xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library OwlGlass/Core/*.swift OwlGlass/Tracking/*.swift OwlGlass/Interface/*.swift OwlGlass/Preferences.swift OwlGlass/DockSession.swift OwlGlass/OwlGlassController.swift Tools/TaskbarCheck.swift -o .build/TaskbarCheck
	.build/TaskbarCheck

check-launcher:
	mkdir -p .build
	xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library OwlGlass/Core/*.swift OwlGlass/Tracking/SpotlightSearch.swift Tools/LauncherCheck.swift -o .build/LauncherCheck
	.build/LauncherCheck

lint:
	xcrun swift-format lint --strict --recursive OwlGlass Tests Tools

benchmark-titles: BENCHMARK_ARGS = --titles
benchmark benchmark-titles:
	mkdir -p .build/MovementCheck.app/Contents/MacOS
	sed -e 's/PlacementCheck/MovementCheck/g' -e 's/placement-check/movement-check/g' -e 's/Placement Check/Movement Check/g' Tools/PlacementCheck.plist > .build/MovementCheck.app/Contents/Info.plist
	xcrun --sdk macosx swiftc -swift-version 6 Tools/MovementCheck.swift -o .build/MovementCheck.app/Contents/MacOS/MovementCheck
	codesign --force --sign - .build/MovementCheck.app
	.build/MovementCheck.app/Contents/MacOS/MovementCheck $(BENCHMARK_ARGS)
