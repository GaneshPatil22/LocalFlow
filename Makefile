APP := build/Build/Products/Debug/LocalFlow.app
BUNDLE_ID := com.ganeshpatil.LocalFlow

.PHONY: generate build test run clean reset-permissions logs

generate:
	xcodegen generate

build: generate
	xcodebuild -project LocalFlow.xcodeproj -scheme LocalFlow -configuration Debug -derivedDataPath build -quiet build

test:
	swift test --package-path Packages/DictationCore

run: build
	-pkill -x LocalFlow
	open $(APP)

# Use when a rebuild invalidates TCC grants (permissions show granted but nothing works).
reset-permissions:
	-tccutil reset Accessibility $(BUNDLE_ID)
	-tccutil reset ListenEvent $(BUNDLE_ID)
	-tccutil reset Microphone $(BUNDLE_ID)

logs:
	log stream --style compact --predicate 'process == "LocalFlow"'

clean:
	rm -rf build LocalFlow.xcodeproj Packages/DictationCore/.build
