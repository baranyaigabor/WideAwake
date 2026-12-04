PROJECT := WideAwake.xcodeproj
SCHEME := WideAwake
CONFIGURATION ?= Debug
DERIVED_DATA ?= build
SHAREDKIT_PACKAGE := Packages/SharedKit

SIGNING_IDENTITY ?= -
CODE_SIGNING_ALLOWED ?= NO
DEVELOPMENT_TEAM ?=

SIGNING_FLAGS := CODE_SIGN_IDENTITY="$(SIGNING_IDENTITY)" CODE_SIGNING_ALLOWED=$(CODE_SIGNING_ALLOWED)
ifneq ($(strip $(DEVELOPMENT_TEAM)),)
SIGNING_FLAGS += DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM)
endif

XCODEBUILD := xcodebuild \
	-project $(PROJECT) \
	-scheme $(SCHEME) \
	-configuration $(CONFIGURATION) \
	-derivedDataPath $(DERIVED_DATA) \
	$(SIGNING_FLAGS)

.PHONY: generate build test test-package test-app clean

generate:
	xcodegen generate --spec project.yml

build: generate
	$(XCODEBUILD) build

test: test-package test-app

test-package:
	swift test --package-path $(SHAREDKIT_PACKAGE)

test-app: generate
	$(XCODEBUILD) test

clean:
	rm -rf $(PROJECT) $(DERIVED_DATA)
	swift package --package-path $(SHAREDKIT_PACKAGE) clean
