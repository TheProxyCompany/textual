IOS_VERSION = 26.0
TVOS_VERSION = 26.0
WATCHOS_VERSION = 26.0
VISIONOS_VERSION = 26.0

PLATFORM_IOS = iOS Simulator,id=$(call udid_for,iOS $(IOS_VERSION),iPhone \d\+ Pro [^M])
PLATFORM_MACOS = macOS
PLATFORM_TVOS = tvOS Simulator,id=$(call udid_for,tvOS $(TVOS_VERSION),TV)
PLATFORM_WATCHOS = watchOS Simulator,id=$(call udid_for,watchOS $(WATCHOS_VERSION),Watch)
PLATFORM_VISIONOS = visionOS Simulator,id=$(call udid_for,visionOS $(VISIONOS_VERSION),Vision)

default: test

test: test-macos test-ios test-tvos test-watchos test-visionos

test-macos:
	@echo "Testing macOS..."
	xcodebuild test -scheme Textual -destination platform="$(PLATFORM_MACOS)"

test-ios:
	@UDID="$(call udid_for,iOS $(IOS_VERSION),iPhone \d\+ Pro [^M])"; \
	echo "Booting iOS $(IOS_VERSION) simulator ($$UDID)..."; \
	xcrun simctl boot "$$UDID" 2>/dev/null || true; \
	xcrun simctl bootstatus "$$UDID" -b; \
	echo "Testing iOS $(IOS_VERSION) ($$UDID)..."; \
	xcodebuild test -scheme Textual -destination "platform=iOS Simulator,id=$$UDID" -parallel-testing-enabled NO

test-tvos:
	@UDID="$(call udid_for,tvOS $(TVOS_VERSION),TV)"; \
	if [ -z "$$UDID" ]; then UDID="$(call latest_udid_for,TV)"; fi; \
	if [ -z "$$UDID" ]; then \
		echo "Skipping tvOS tests: no available tvOS Simulator on this host"; \
	else \
		echo "Testing tvOS ($$UDID)..."; \
		xcodebuild test -scheme Textual -destination "platform=tvOS Simulator,id=$$UDID"; \
	fi

test-watchos:
	@UDID="$(call udid_for,watchOS $(WATCHOS_VERSION),Watch)"; \
	if [ -z "$$UDID" ]; then UDID="$(call latest_udid_for,Watch)"; fi; \
	if [ -z "$$UDID" ]; then \
		echo "Skipping watchOS tests: no available watchOS Simulator on this host"; \
	else \
		echo "Testing watchOS ($$UDID)..."; \
		xcodebuild test -scheme Textual -destination "platform=watchOS Simulator,id=$$UDID"; \
	fi

test-visionos:
	@UDID="$(call udid_for,visionOS $(VISIONOS_VERSION),Vision)"; \
	if [ -z "$$UDID" ]; then UDID="$(call latest_udid_for,Vision)"; fi; \
	if [ -z "$$UDID" ]; then \
		echo "Skipping visionOS tests: no available visionOS Simulator on this host"; \
	else \
		echo "Testing visionOS ($$UDID)..."; \
		xcodebuild test -scheme Textual -destination "platform=visionOS Simulator,id=$$UDID"; \
	fi

format:
	swift format \
		--ignore-unparsable-files \
		--in-place \
		--parallel \
		--recursive \
		./Package.swift ./Sources ./Tests ./Examples

bundle-prism:
	@echo "Bundling Prism.js..."
	./Scripts/bundle-prism.sh

build-demo:
	@echo "Building TextualDemo for iOS..."
	xcodebuild build -workspace Textual.xcworkspace -scheme TextualDemo -destination platform="$(PLATFORM_IOS)" CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO
	@echo "Building TextualDemo for macOS..."
	xcodebuild build -workspace Textual.xcworkspace -scheme TextualDemo -destination platform="$(PLATFORM_MACOS)" CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO

.PHONY: format test bundle-prism build-demo

define udid_for
$(shell xcrun simctl list devices available '$(1)' | grep '$(2)' | sort -r | head -1 | awk -F '[()]' '{ print $$(NF-3) }')
endef

define latest_udid_for
$(shell xcrun simctl list --json devices available '$(1)' | jq -r '[.devices | to_entries | sort_by(.key) | reverse | .[].value | select(length > 0) | .[0]][0].udid // empty')
endef
