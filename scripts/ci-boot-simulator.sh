#!/bin/bash

# We boot the simulator because the GitHub Actions runner sometimes fails to launch the simulator.
# We do this manually to know immediately if the simulator is not booting.
# Because otherwise we compile the tests first and then try to boot the simulator.

# For available Xcode and simulator versions see:
# - https://github.com/actions/runner-images/blob/main/images/macos/macos-14-Readme.md
# - https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md
# - https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md
# - https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md

set -euo pipefail

# Timeout function that works on macOS without external dependencies
run_with_timeout() {
    local timeout=$1
    shift
    
    # Run command in background
    "$@" &
    local pid=$!
    
    # Wait for command with timeout
    local count=0
    while kill -0 $pid 2>/dev/null; do
        if [ $count -ge "$timeout" ]; then
            kill -TERM $pid 2>/dev/null || true
            sleep 1
            kill -KILL $pid 2>/dev/null || true
            return 124  # Same exit code as GNU timeout
        fi
        sleep 1
        count=$((count + 1))
    done
    
    # Get the exit code of the command
    wait $pid
    return $?
}

# Disable SC1091 because it won't work with pre-commit
# shellcheck source=./scripts/ci-utils.sh disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/ci-utils.sh"

# On headless runners the host asks 'Allow "SimulatorTrampoline.xpc" to access your microphone?'
# when a visionOS simulator boots. Until somebody answers, CoreAudio init inside the simulator
# never returns, backboardd aborts with "RPC timeout" and crash-loops with a doubling respawn
# delay, and every test that needs the render server blocks until the next respawn.
# Answer the prompt in the background for 10 minutes, which covers boot retries.
answer_microphone_prompt() {
    local deadline=$((SECONDS + 600))
    while [ $SECONDS -lt $deadline ]; do
        if osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' > /dev/null 2>&1; then
            log_info "Answered the host microphone permission prompt"
        fi
        sleep 2
    done
}

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Boot a simulator for CI testing. Retries on failure with timeout.

OPTIONS:
    -x, --xcode <version>        Xcode version for fallback device selection (default: 16.2)
    -d, --device <device_name>   Device name, e.g. 'iPhone 16 Pro'
    -o, --os-version <version>   Simulator OS version, e.g. '18.2'
    -p, --platform <platform>    Target platform (default: iOS)
    -H, --headless               Boot without opening the Simulator or Device Hub UI
    -s, --slim                   Turn off background services with simslim before booting. Warns
                                 and continues with the regular boot if that fails.

EXAMPLES:
    $(basename "$0") -d "iPhone 16 Pro" -o 18.2 -p iOS
    $(basename "$0") -x 26.1

EOF
    exit 1
}

# Parse named arguments
XCODE_VERSION="16.2" # Default value
DEVICE_NAME=""
OS_VERSION=""
PLATFORM="iOS"
HEADLESS=false
SLIM=false

while [[ $# -gt 0 ]]; do
    case $1 in
        -x|--xcode)
            XCODE_VERSION="$2"
            shift 2
            ;;
        -d|--device)
            DEVICE_NAME="$2"
            shift 2
            ;;
        -o|--os-version)
            OS_VERSION="$2"
            shift 2
            ;;
        -p|--platform)
            PLATFORM="$2"
            shift 2
            ;;
        -H|--headless)
            HEADLESS=true
            shift
            ;;
        -s|--slim)
            SLIM=true
            shift
            ;;
        *)
            log_error "Unknown argument: $1"
            usage
            ;;
    esac
done

log_info "Starting simulator boot process with Xcode version: $XCODE_VERSION"

begin_group "Simulator Selection"

# If device and OS version are provided, use them directly
if [ -n "$DEVICE_NAME" ] && [ -n "$OS_VERSION" ] && [ -n "$PLATFORM" ]; then
    SIMULATOR="$DEVICE_NAME"
    PLATFORM_VERSION="$OS_VERSION"
    PLATFORM_NAME="$PLATFORM"
    log_info "Using provided parameters: $SIMULATOR with $PLATFORM_NAME $PLATFORM_VERSION"
else
    # Fallback to Xcode version-based selection for backward compatibility
    SIMULATOR="iPhone 16 Pro"
    PLATFORM_VERSION="18.5"
    PLATFORM_NAME="iOS"

    # Select simulator based on Xcode version
    case "$XCODE_VERSION" in
        "16.2")
            SIMULATOR="iPhone 16 Pro"
            PLATFORM_VERSION="18.2"
            PLATFORM_NAME="iOS"
            log_info "Selected: $SIMULATOR with $PLATFORM_NAME $PLATFORM_VERSION for Xcode $XCODE_VERSION"
            ;;
        "26.1")
            SIMULATOR="iPhone 17 Pro"
            PLATFORM_VERSION="26.1"
            PLATFORM_NAME="iOS"
            log_info "Selected: $SIMULATOR with $PLATFORM_NAME $PLATFORM_VERSION for Xcode $XCODE_VERSION"
            ;;
        *)
            SIMULATOR="iPhone 16 Pro" # Default fallback
            PLATFORM_VERSION="18.4"
            PLATFORM_NAME="iOS"
            log_warning "Unknown Xcode version '$XCODE_VERSION', using default: $SIMULATOR with $PLATFORM_NAME $PLATFORM_VERSION"
            ;;
    esac
fi
end_group

begin_group "Available Devices"
log_info "Listing all available simulators:"
xcrun simctl list devices available
end_group

begin_group "Device Discovery"
log_info "Searching for simulator: $SIMULATOR running $PLATFORM_NAME $PLATFORM_VERSION"

# simctl device headers use major.minor (e.g. "-- iOS 26.4 --") even for
# hotfix versions like 26.4.1. Use the section only to find a candidate, then
# validate the booted device's exact runtime version below.
VERSION_MM=$(echo "$PLATFORM_VERSION" | awk -F. '{print $1"."$2}')

UDID=$(xcrun simctl list devices available | \
awk -v platform="$PLATFORM_NAME" -v version="$VERSION_MM" '
  $0 ~ "^-- " platform " " version " --" { in_section = 1; next }
  in_section { if (/^-- /) exit; print }
' | \
grep "$SIMULATOR (" | \
sed -n 's/.*(\([0-9A-F-]\{36\}\)).*/\1/p' | \
head -n1)

if [ -z "$UDID" ]; then
    AVAILABLE_DEVICES=$(xcrun simctl list devices available)
    log_error "Failed to find UDID for simulator: $SIMULATOR with $PLATFORM_NAME $PLATFORM_VERSION.%0A%0AAvailable devices:%0A${AVAILABLE_DEVICES//$'\n'/%0A}"
    exit 1
fi

log_info "Found simulator UDID: $UDID"
end_group

begin_group "Simulator Boot"
log_info "Booting simulator: $SIMULATOR - $PLATFORM_NAME $PLATFORM_VERSION (UDID: $UDID)"

MAX_BOOT_ATTEMPTS=5
BOOT_TIMEOUT=180 # 3 minutes

# Start the watcher once, before the first boot attempt, so it also covers boot retries.
if [ "$PLATFORM_NAME" = "visionOS" ]; then
    log_info "Watching for the host microphone permission prompt"
    # Detach from the step's output so the step doesn't wait for the watcher to finish.
    answer_microphone_prompt >> "${RUNNER_TEMP:-/tmp}/microphone-prompt.log" 2>&1 &
    disown
fi

# simslim turns the services off while the simulator is shut down and then boots it, so the first
# attempt below finds it booted. Slimming only saves time, so a failure must not fail the job.
if [ "$SLIM" = true ]; then
    log_info "Slimming the simulator"
    if ! simslim on "$UDID" --boot-timeout 5m; then
        log_warning "Failed to slim the simulator, continuing with the regular boot"
        xcrun simctl shutdown "$UDID" 2>/dev/null || true
    fi
fi

for attempt in $(seq 1 $MAX_BOOT_ATTEMPTS); do
    log_info "Boot attempt $attempt of $MAX_BOOT_ATTEMPTS"
    
    # Ensure simulator is shutdown before attempting to boot
    if [ "$attempt" -gt 1 ]; then
        log_info "Shutting down simulator before retry..."
        xcrun simctl shutdown "$UDID" 2>/dev/null || true
        sleep 5
    fi
    
    # Attempt to boot the simulator
    if ! xcrun simctl boot "$UDID" 2>/dev/null; then
        # If boot fails, it might be because the simulator is already booted
        CURRENT_STATE=$(xcrun simctl list devices | grep "$UDID" | sed 's/.*(\([^)]*\)).*$/\1/')
        if [ "$CURRENT_STATE" = "Booted" ]; then
            log_info "Simulator is already booted"
        else
            log_error "Failed to boot simulator. Current state: $CURRENT_STATE"
            if [ "$attempt" -eq "$MAX_BOOT_ATTEMPTS" ]; then
                exit 1
            fi
            continue
        fi
    else
        log_info "Simulator boot command executed successfully"
    fi
    
    # Open the selected simulator UI on the first attempt so CI screenshots show relevant device state.
    if [ "$attempt" -eq 1 ] && [ "$HEADLESS" = false ]; then
        DEVELOPER_DIR="$(xcode-select -p)"
        SIMULATOR_APP_PATH="$DEVELOPER_DIR/Applications/Simulator.app"
        DEVICE_HUB_APP_PATH="$(dirname "$DEVELOPER_DIR")/Applications/DeviceHub.app"

        if [ -d "$SIMULATOR_APP_PATH" ]; then
            log_info "Opening Simulator app UI"
            if ! open "$SIMULATOR_APP_PATH"; then
                log_error "Failed to open Simulator app at $SIMULATOR_APP_PATH"
                exit 1
            fi
            log_info "Simulator app opened successfully"
        elif [ -d "$DEVICE_HUB_APP_PATH" ]; then
            log_info "Opening Device Hub for simulator $UDID"
            if ! open "$DEVICE_HUB_APP_PATH"; then
                log_error "Failed to open Device Hub at $DEVICE_HUB_APP_PATH"
                exit 1
            fi
            if ! open "devices://device/open?id=$UDID"; then
                log_error "Failed to focus simulator $UDID in Device Hub"
                exit 1
            fi
            log_info "Device Hub opened successfully"
        else
            log_info "No simulator UI app is bundled with this Xcode; continuing with simctl"
        fi
    fi
    
    # Wait for simulator to fully boot with timeout
    log_info "Waiting for simulator to fully boot (timeout: ${BOOT_TIMEOUT}s)"
    if run_with_timeout $BOOT_TIMEOUT xcrun simctl bootstatus "$UDID"; then
        log_info "Simulator boot process completed successfully"
        break
    else
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 124 ]; then
            log_warning "Simulator boot timed out after ${BOOT_TIMEOUT} seconds"
        else
            log_warning "Simulator bootstatus failed with exit code $EXIT_CODE"
        fi
        
        # Check current state for debugging
        CURRENT_STATE=$(xcrun simctl list devices | grep "$UDID" | sed 's/.*(\([^)]*\)).*$/\1/')
        log_warning "Current simulator state: $CURRENT_STATE"
        
        if [ "$attempt" -eq "$MAX_BOOT_ATTEMPTS" ]; then
            log_error "Failed to boot simulator after $MAX_BOOT_ATTEMPTS attempts"
            exit 1
        fi
        
        log_info "Will retry booting simulator..."
    fi
done

ACTUAL_PLATFORM_VERSION=$(xcrun simctl getenv "$UDID" SIMULATOR_RUNTIME_VERSION)
if [ "$ACTUAL_PLATFORM_VERSION" != "$PLATFORM_VERSION" ]; then
    log_error "Booted simulator $UDID runs $PLATFORM_NAME $ACTUAL_PLATFORM_VERSION, expected $PLATFORM_VERSION"
    exit 1
fi

log_info "Validated simulator runtime: $PLATFORM_NAME $ACTUAL_PLATFORM_VERSION (UDID: $UDID)"
set_output "device-udid" "$UDID"
set_output "platform-version" "$ACTUAL_PLATFORM_VERSION"

end_group

begin_group "Booted Device Details"
log_info "Listing all currently booted simulators:"
if ! xcrun simctl list devices --json | jq '.devices | to_entries[] | select(.value[] | .state == "Booted")'; then
    log_info "Failed to retrieve booted device details (jq might not be available)"
    log_info "Fallback: listing devices without JSON formatting"
    xcrun simctl list devices | grep "Booted"
fi
end_group

log_info "Simulator boot process completed successfully!"
