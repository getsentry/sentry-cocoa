BIN_PATH := $(shell swift build --show-bin-path)

build:
	@echo "Building macOS-CLI..."
	swift build --product macOS-CLI

exec-sandboxed: build
	sandbox-exec -f sandbox.sb -- $(BIN_PATH)/macOS-CLI
