SHELL := /bin/bash
# GNU Make 3.81, the make macOS ships, ignores .SHELLFLAGS; a newer make applies it. No recipe depends on it: each
# one checks its own steps, and xcodebuild's status comes from scripts/run_redacted.sh.
.SHELLFLAGS := -euo pipefail -c
export DEVELOPER_DIR ?= /Applications/Xcode.app
# The Xcode that CI and the Release workflow build with, the one the owner builds and ships Clarify with
# (ADR-CLARIFY-2026-11-30-005). make xcode-check holds lint and test to it.
XCODE_VERSION = $(shell cat .xcode-version)

APP_NAME := Clarify
BUNDLE_ID := com.lucasvu-labs.clarify
HELPER_NAME := com.lucasvu-labs.clarify.helper
PROJECT := Clarify.xcodeproj
SCHEME := Clarify
CONFIG ?= Debug
BUILD_DIR := build
DERIVED := $(BUILD_DIR)/DerivedData
DEBUG_APP := $(DERIVED)/Build/Products/Debug/$(APP_NAME).app
RELEASE_APP := $(DERIVED)/Build/Products/Release/$(APP_NAME).app
SIGN_APP := $(DERIVED)/Build/Products/$(CONFIG)/$(APP_NAME).app
SIGN_HELPER := $(SIGN_APP)/Contents/MacOS/$(HELPER_NAME)
# Every xcodebuild run goes through scripts/run_redacted.sh, which filters its output with redact_build_log.sh (no
# terminal or log keeps the owner's signing identity, certificate hash or team ID) and exits with xcodebuild's own
# status. A plain `| filter` would not: the make macOS ships (GNU Make 3.81) ignores .SHELLFLAGS, so pipefail never
# applies to these recipes and the filter's 0 would hide a failed build or test run.
REDACTED := scripts/run_redacted.sh
XCODEBUILD := $(REDACTED) xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED)
# This Mac's own architecture: on Apple silicon `platform=macOS` alone matches arm64 and x86_64 (Rosetta), and
# xcodebuild warns that it picked the first.
DESTINATION := platform=macOS,arch=$(shell uname -m)
SWIFT_SOURCES := Clarify ClarifyHelper ClarifyKit/Package.swift ClarifyKit/Sources ClarifyKit/Tests
# The String Catalog of the app and the package (ADR-CLARIFY-2026-10-26-004). Xcode syncs it after every build it runs
# itself, with string extraction off in the project, so every key is manual, which that sync leaves alone. A build of
# its own extracts the strings, since a setting given on the command line reaches the package's targets too, and
# scripts/strings_catalog.py syncs the catalog with them.
CATALOG := Clarify/Localizable.xcstrings
STRINGS_DIR := $(BUILD_DIR)/strings
STRINGS_DERIVED := $(STRINGS_DIR)/DerivedData
STRINGS_DATA = $$(find $(STRINGS_DERIVED)/Build/Intermediates.noindex/Clarify.build/Debug/Clarify.build \
	$(STRINGS_DERIVED)/Build/Intermediates.noindex/ClarifyKit.build/Debug -name '*.stringsdata' \
	! -name ExtractedAppShortcutsMetadata.stringsdata ! -path '*Tests*' ! -path '*TestSupport*')

.PHONY: help build release sign-check run watch dmg dist test package-test xcode-check lint format snapshots \
	snapshots-vi showcase-videos strings-extract strings strings-in-sync strings-review strings-check \
	release-scripts-check ai-config-check check clean

help:
	@echo "make build            Debug build of Clarify.app ($(DEBUG_APP))"
	@echo "make release          Release build, universal ($(RELEASE_APP))"
	@echo "make sign-check       Check app and helper signatures without printing PII (CONFIG=Debug or Release)"
	@echo "make run              Debug build, then open it (APP_LANGUAGE=vi opens it in Vietnamese)"
	@echo "make watch            Rebuild and reopen the Debug app on every save, until Ctrl-C"
	@echo "make dmg              Release build packed as $(BUILD_DIR)/$(APP_NAME).dmg"
	@echo "make dist             The files of a GitHub release in a new folder of $(BUILD_DIR)/dist (VERSION=X.Y.Z)"
	@echo "make test             Swift Testing suites of ClarifyKit through the Clarify scheme"
	@echo "make package-test     The same suites with SwiftPM only"
	@echo "make xcode-check      Check that Xcode is the version .xcode-version names, the one CI runs; lint and test"
	@echo "                      run it first"
	@echo "make lint             swift-format lint --strict across Clarify and ClarifyKit"
	@echo "make format           swift-format in place across Clarify and ClarifyKit"
	@echo "make snapshots        Draw every screen, Settings tab, modal and menu bar panel into build/snapshots/en"
	@echo "make snapshots-vi     Draw the screens in Vietnamese into build/snapshots/vi"
	@echo "make showcase-videos  Render 22 offscreen Retina showcase MP4s + posters (en & vi) into ../web/public/videos"
	@echo "make strings          Add the code's new interface strings to $(CATALOG), then translate them"
	@echo "make strings-review   Every interface string and its Vietnamese, by file (build/strings/review.md)"
	@echo "make strings-check    Check that the String Catalogs match the code and have Vietnamese for every string"
	@echo "make release-scripts-check  The release scripts, the workflows and the user guide, without a build"
	@echo "make ai-config-check  Check the agent configuration"
	@echo "make check            lint + test + strings-check + release-scripts-check + ai-config-check"
	@echo "make clean            Remove build output"

# BUILD_FLAGS: more xcodebuild options; make watch passes -quiet, so a build shows only its warnings and errors.
build:
	$(XCODEBUILD) -configuration Debug -destination '$(DESTINATION)' $(BUILD_FLAGS) build

release:
	rm -f "$(RELEASE_APP)/Contents/MacOS/$(HELPER_NAME)"
	$(XCODEBUILD) -configuration Release -destination 'generic/platform=macOS' $(BUILD_FLAGS) build

# One line per value for Clarify.app and com.lucasvu-labs.clarify.helper: the kind of identity that signed it, never
# its personal name, email or team ID (Authority= up to its first colon for an identity with a team, such as Apple
# Development or Developer ID Application; Authority=other for any other identity; Signature=adhoc), whether a team is
# set, its signature flags and LSMinimumSystemVersion. The embedded helper must carry the exact same signer and team as
# the app. CONFIG=Release also requires the Hardened Runtime, no com.apple.security.get-task-allow entitlement (the
# helper refuses callers that carry it; PlistBuddy reads the key, since plutil takes its dots for a key path) and both
# arm64 and x86_64 architectures on both binaries, and requires a team signature from Config/Local.xcconfig; it fails
# when it cannot read a binary's entitlements, or reads some that plutil does not take as a property list, so a
# get-task-allow PlistBuddy could not read never passes; it reads them into a temporary file it removes. codesign's
# output goes into a variable before grep reads it, so grep -q never closes a pipe codesign still writes to and the
# check does not depend on how a shell reports a broken pipe.
sign-check:
	@signer=""; for part in "app=$(SIGN_APP)" "helper=$(SIGN_HELPER)"; do \
		label="$${part%%=*}"; path="$${part#*=}"; \
		if [ ! -e "$$path" ]; then echo "$$label: missing: $$path (run make build or make release first)" >&2; exit 1; fi; \
		info="$$(codesign --display --verbose=2 "$$path" 2>&1 || true)"; \
		authority="$$(sed -n 's/^Authority=//p' <<<"$$info" | head -n 1)"; \
		team="$$(sed -n 's/^TeamIdentifier=//p' <<<"$$info" | head -n 1)"; \
		[ "$$team" != "not set" ] || team=""; \
		if [ -n "$$authority" ] && [ -n "$$team" ] && [ "$${authority#*:}" != "$$authority" ]; then \
			echo "$$label: Authority=$${authority%%:*}"; \
		elif [ -n "$$authority" ]; then echo "$$label: Authority=other"; \
		elif grep -q '^Signature=adhoc' <<<"$$info"; then echo "$$label: Signature=adhoc"; \
		else echo "$$label: not signed: $$path" >&2; exit 1; fi; \
		if [ -n "$$team" ]; then echo "$$label: TeamIdentifier set"; else echo "$$label: TeamIdentifier not set"; fi; \
		echo "$$label: $$(grep -o 'flags=0x[0-9a-f]*([^)]*)' <<<"$$info" | head -n 1)"; \
		if [ "$$label" = app ]; then \
			echo "app: LSMinimumSystemVersion=$$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$$path/Contents/Info.plist")"; \
			signer="$$authority|$$team"; \
		elif [ "$$authority|$$team" = "$$signer" ]; then echo "helper: signed as the app is"; \
		else echo "$(HELPER_NAME) is not signed as the app is: both targets take Config/Signing.xcconfig" >&2; exit 1; fi; \
	done
	@codesign --verify --deep --strict "$(SIGN_APP)"
	@if [ "$(CONFIG)" = Release ]; then \
		entitlements="$$(mktemp "$(BUILD_DIR)/sign-check.XXXXXX")" || exit 1; \
		trap 'rm -f "$$entitlements"' EXIT; \
		for bin in "$(SIGN_APP)" "$(SIGN_HELPER)"; do \
			info="$$(codesign --display --verbose=2 "$$bin" 2>&1)"; \
			grep -q '^CodeDirectory.*flags=.*runtime' <<<"$$info" \
				|| { echo "Release binary lacks Hardened Runtime: $$bin" >&2; exit 1; }; \
			codesign --display --entitlements - --xml "$$bin" > "$$entitlements" 2>/dev/null \
				|| { echo "Cannot read the entitlements of $$bin" >&2; exit 1; }; \
			[ ! -s "$$entitlements" ] || plutil -lint -s "$$entitlements" >/dev/null 2>&1 \
				|| { echo "Cannot read the entitlements of $$bin" >&2; exit 1; }; \
			allow="$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$$entitlements" 2>/dev/null || true)"; \
			[ "$$allow" != true ] || { echo "Release binary carries com.apple.security.get-task-allow, which the helper refuses: $$bin" >&2; exit 1; }; \
		done; \
		for mach in "$(SIGN_APP)/Contents/MacOS/$(APP_NAME)" "$(SIGN_HELPER)"; do \
			archs="$$(lipo -archs "$$mach")"; \
			for arch in arm64 x86_64; do \
				grep -qw "$$arch" <<<"$$archs" || { echo "Release binary lacks $$arch ($$archs): $$mach" >&2; exit 1; }; \
			done; \
		done; \
		echo "release: Hardened Runtime, arm64 x86_64, no get-task-allow (app + helper)"; \
		info="$$(codesign --display --verbose=2 "$(SIGN_APP)" 2>&1)"; \
		team="$$(sed -n 's/^TeamIdentifier=//p' <<<"$$info" | head -n 1)"; \
		if [ -z "$$team" ] || [ "$$team" = "not set" ]; then \
			echo "The Release app has no team: Config/Local.xcconfig names no Apple Development identity and team" \
				"(in a worktree, copy it from the main checkout)" >&2; exit 1; \
		fi; \
		echo "release: signed with a team"; \
	fi

# APP_LANGUAGE=vi (or en) gives this launch a language through -AppleLanguages and saves nothing; with Clarify
# already open, open only brings it forward.
run: build
	open "$(DEBUG_APP)" $(if $(APP_LANGUAGE),--args -AppleLanguages "($(APP_LANGUAGE))")

# Rebuilds the Debug app whenever a file it is built from changes and opens it again, with its errors and crashes in
# the terminal. Run it instead of ⌘R in Xcode, not beside it. Ctrl-C stops the app and the watch.
watch:
	WATCH_APP="$(DEBUG_APP)/Contents/MacOS/$(APP_NAME)" scripts/watch.sh

# The disk image carries an ad hoc copy of the Release app (scripts/dmg_adhoc_sign.sh), never the owner's signing
# identity; the Release app in build/ keeps it.
dmg: release
	@rm -rf "$(BUILD_DIR)/dmg-staging" "$(BUILD_DIR)/$(APP_NAME).dmg"
	@mkdir -p "$(BUILD_DIR)/dmg-staging"
	cp -R "$(RELEASE_APP)" "$(BUILD_DIR)/dmg-staging/"
	scripts/dmg_adhoc_sign.sh "$(BUILD_DIR)/dmg-staging/$(APP_NAME).app" "$(HELPER_NAME)"
	ln -s /Applications "$(BUILD_DIR)/dmg-staging/Applications"
	hdiutil create -volname "$(APP_NAME)" -srcfolder "$(BUILD_DIR)/dmg-staging" -ov -format UDZO "$(BUILD_DIR)/$(APP_NAME).dmg"
	@rm -rf "$(BUILD_DIR)/dmg-staging"

# The files of a GitHub release, built as the Release workflow builds them (scripts/package-release.sh): the universal
# Release app signed ad hoc whatever Config/Local.xcconfig names, checked and packed as Clarify_X.Y.Z_universal.dmg and
# .zip, with SHA256SUMS.txt, in a new folder of build/dist named for the time it started, so no run overwrites another.
# VERSION=X.Y.Z fails the run when the app carries another version (ADR-CLARIFY-2026-11-30-005).
dist: xcode-check
	scripts/package-release.sh --source . --out "$(BUILD_DIR)/dist/$$(date +%Y%m%d-%H%M%S)" \
		$(if $(VERSION),--version $(VERSION))

test: xcode-check
	$(XCODEBUILD) -configuration Debug -destination '$(DESTINATION)' test

package-test:
	cd ClarifyKit && swift test

# Also fails when a change puts a declaration between a doc comment and the declaration that doc comment describes
# (scripts/check_doc_comments.py, which tests itself first): the uncommitted changes, or on a tree with none the last
# commit, or with LINT_BASE every change since that base, such as develop for a branch.
LINT_BASE ?=
lint: xcode-check
	xcrun swift-format lint --strict --recursive --configuration .swift-format $(SWIFT_SOURCES)
	python3 -I scripts/check_doc_comments.py --self-test
	python3 -I scripts/check_doc_comments.py $(LINT_BASE)

# CI runs the Xcode that .xcode-version names: lint and test, whose results depend on swift-format, the compiler and the
# SDK, stop first when the Xcode that DEVELOPER_DIR selects is another one.
xcode-check:
	@found="$$(xcodebuild -version 2>/dev/null | sed -n '1s/^Xcode //p')"; \
	if [[ -z "$$found" || "$$found" != "$(XCODE_VERSION)" ]]; then \
		echo "CI runs Xcode $(XCODE_VERSION), the version .xcode-version names, but $(DEVELOPER_DIR) holds Xcode" \
			"$${found:-none}: select Xcode $(XCODE_VERSION), or change .xcode-version and CI's runner together." >&2; \
		exit 1; \
	fi; \
	echo "Xcode $$found, the version CI runs."

format:
	xcrun swift-format format --in-place --recursive --configuration .swift-format $(SWIFT_SOURCES)

snapshots:
	scripts/snapshots.sh

snapshots-vi:
	scripts/snapshots.sh --vi

showcase-videos:
	scripts/showcase_videos.sh

strings-extract:
	$(REDACTED) xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(STRINGS_DERIVED) -configuration Debug \
		-destination '$(DESTINATION)' -quiet SWIFT_EMIT_LOC_STRINGS=YES build

# Adds the strings the code gained to the catalog as manual keys and marks stale the keys it lost; translate the new
# keys and delete the stale ones after.
strings: strings-extract
	python3 scripts/strings_catalog.py update $(CATALOG) $(STRINGS_DATA)

# Every string in the code is in the catalog, and every key in the catalog is still in the code.
strings-in-sync: strings-extract
	@python3 scripts/strings_catalog.py check $(CATALOG) $(STRINGS_DATA)

# Every interface string and its Vietnamese, by the file that shows it, for reading the translations.
strings-review: strings-extract
	python3 scripts/strings_review.py

# The catalog matches the code, and StringCatalogTests finds a Vietnamese translation for every entry.
strings-check: strings-in-sync
	cd ClarifyKit && swift test --filter StringCatalogTests

# The machine's agent kit checks the project identity (ADR-CLARIFY-2026-10-28-002).
AGK ?= $(HOME)/.agent-kit/bin/agk

ai-config-check:
	@if [ -x "$(AGK)" ]; then $(AGK) check .; else echo "agent kit not installed: skipping agk check"; fi
	python3 scripts/check_ai_config.py

# The release scripts, the workflows and the user guide's layout and links, checked without a build or a call to GitHub
# (scripts/check_release_scripts.py; CASES="notes publish app workflow readme" picks some).
release-scripts-check:
	python3 -I scripts/check_release_scripts.py $(CASES)

check: lint test strings-check release-scripts-check ai-config-check

clean:
	rm -rf $(BUILD_DIR) DerivedData .tmp ClarifyKit/.build
