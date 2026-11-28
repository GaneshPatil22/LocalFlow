APP := build/Build/Products/Debug/LocalFlow.app
BUNDLE_ID := com.ganeshpatil.LocalFlow

.PHONY: generate build test test-live run install uninstall dist release clean reset-permissions logs

generate:
	xcodegen generate

build: generate
	xcodebuild -project LocalFlow.xcodeproj -scheme LocalFlow -configuration Debug -derivedDataPath build -quiet build

test:
	swift test --package-path Packages/DictationCore

# Also runs the Ollama integration test (needs `ollama serve` and `ollama pull qwen2.5:3b`).
test-live:
	LOCALFLOW_OLLAMA_IT=1 swift test --package-path Packages/DictationCore

run: build
	-pkill -x LocalFlow
	open $(APP)

# Release build installed to /Applications (what you use day to day).
install: generate
	xcodebuild -project LocalFlow.xcodeproj -scheme LocalFlow -configuration Release -derivedDataPath build -quiet build
	-pkill -x LocalFlow
	rm -rf /Applications/LocalFlow.app
	ditto build/Build/Products/Release/LocalFlow.app /Applications/LocalFlow.app
	open /Applications/LocalFlow.app

# DMG + ZIP for GitHub Releases, in dist/.
dist:
	./scripts/make-dist.sh

# Build, sign, tag and publish to GitHub Releases (see docs/RELEASING.md).
release:
	./scripts/release.sh

uninstall:
	-pkill -x LocalFlow
	rm -rf /Applications/LocalFlow.app
	@echo "Models and history remain in ~/Library/Application Support/LocalFlow (delete manually if wanted)."

# Use when a rebuild invalidates TCC grants (permissions show granted but nothing works).
reset-permissions:
	-tccutil reset Accessibility $(BUNDLE_ID)
	-tccutil reset ListenEvent $(BUNDLE_ID)
	-tccutil reset Microphone $(BUNDLE_ID)

logs:
	log stream --style compact --predicate 'process == "LocalFlow"'

clean:
	rm -rf build dist LocalFlow.xcodeproj Packages/DictationCore/.build
