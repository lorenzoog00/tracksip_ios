# TrackSip: the everyday commands. `make` alone lists them. The flow is in docs/WORKFLOW.md.

PROJECT := siptrack.xcodeproj
SCHEME  := siptrack
SIM     ?= iPhone 18 Pro
TESTS   := build/tests

.DEFAULT_GOAL := help
.PHONY: help sim device test shots check lock release testflight

help:
	@echo "Work on dev (local):"
	@echo "  make sim                 build and run on the simulator (SIM=\"iPhone Air\" for another)"
	@echo "  make device              build and run on your iPhone (cable or Wi-Fi)"
	@echo "  make test                every unit test on the simulator"
	@echo "  make shots               only the screenshot suites, PNGs in build/tests"
	@echo "  make check               what CI checks on a pull request: the lock and the build"
	@echo "Ship (main = TestFlight):"
	@echo "  make release VERSION=1.0.37   open the release PR dev -> main"
	@echo "  make testflight          upload what is checked out by hand (scripts/release-local.sh)"

sim:
	@SIM="$(SIM)" scripts/run-local.sh sim

device:
	@scripts/run-local.sh device

test:
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) \
		-destination "platform=iOS Simulator,name=$(SIM)" -derivedDataPath $(TESTS) \
		-skip-testing:siptrackUITests -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO

shots:
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) \
		-destination "platform=iOS Simulator,name=$(SIM)" -derivedDataPath $(TESTS) \
		$$(for f in $$({ grep -l "build/screenshots" siptrackTests/*.swift; ls siptrackTests/*ScreenshotTests.swift; } | sort -u); do \
			echo "-only-testing:siptrackTests/$$(basename $$f .swift)"; done) \
		-parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
	@echo "Screenshots: $(TESTS)/screenshots (or build/screenshots)"

lock:
	python3 scripts/architecture-lock.py

check: lock
	xcodebuild build-for-testing -project $(PROJECT) -scheme $(SCHEME) \
		-destination "platform=iOS Simulator,name=$(SIM)" -derivedDataPath $(TESTS) \
		CODE_SIGNING_ALLOWED=NO -quiet
	@echo "OK: lock passed and the app and its tests build."

release:
	@scripts/start-release.sh "$(VERSION)"

testflight:
	@scripts/release-local.sh
