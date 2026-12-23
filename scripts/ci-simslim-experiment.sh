#!/bin/bash
set -euo pipefail

# Temporary script for the simslim A/B experiment. See .github/workflows/simslim-ui-experiment.yml.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Disable SC1091 because it won't work with pre-commit
# shellcheck source=./scripts/ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

SIMSLIM_VERSION="0.18.1"
SIMSLIM_SHA256="7b6df93cc0884624988b20da588db696439a8ed549ec03b601f563654332ac74"

ACTION=""
VARIANT=""
DEVICE_NAME=""
OS_VERSION=""
UDID=""
LABEL=""
INSTALL_DIR="${RUNNER_TEMP:-/tmp}/simslim"

usage() {
    cat <<EOF
Usage: $(basename "$0") --action <install|boot|measure> [OPTIONS]

OPTIONS:
    -a, --action <action>        'install' downloads simslim, 'boot' boots the simulator, and
                                 'measure' reports memory use of a booted simulator (required)
    -v, --variant <variant>      'stock' or 'slim' (required for boot and measure)
    -d, --device <device_name>   Simulator device name (required for boot)
    -o, --os-version <version>   Simulator iOS version (required for boot)
    -u, --udid <udid>            Simulator UDID (required for measure)
    -l, --label <label>          Name of the measurement (required for measure)

EOF
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -a|--action) ACTION="$2"; shift 2 ;;
        -v|--variant) VARIANT="$2"; shift 2 ;;
        -d|--device) DEVICE_NAME="$2"; shift 2 ;;
        -o|--os-version) OS_VERSION="$2"; shift 2 ;;
        -u|--udid) UDID="$2"; shift 2 ;;
        -l|--label) LABEL="$2"; shift 2 ;;
        *) log_error "Unknown argument: $1"; usage ;;
    esac
done

require_variant() {
    if [[ "$VARIANT" != "stock" && "$VARIANT" != "slim" ]]; then
        log_error "Error: --variant must be 'stock' or 'slim'"
        usage
    fi
}

# Both variants need simslim, because the stock variant uses `simslim measure`.
install() {
    local archive="simslim-v${SIMSLIM_VERSION}-macos-arm64.tar.gz"
    mkdir -p "$INSTALL_DIR"
    curl --fail --silent --show-error --location --retry 3 \
        --output "$INSTALL_DIR/$archive" \
        "https://github.com/MobAI-App/simslim/releases/download/v${SIMSLIM_VERSION}/$archive"
    echo "$SIMSLIM_SHA256  $INSTALL_DIR/$archive" | shasum -a 256 --check
    tar -xzf "$INSTALL_DIR/$archive" -C "$INSTALL_DIR"
}

boot() {
    require_variant
    if [[ -z "$DEVICE_NAME" || -z "$OS_VERSION" ]]; then
        log_error "Error: --device and --os-version are required for boot"
        usage
    fi

    if [[ "$VARIANT" == "slim" ]]; then
        local runtime udid
        runtime=$(xcrun simctl list runtimes -j | jq -er --arg version "$OS_VERSION" \
            'first(.runtimes[] | select(.platform == "iOS" and .version == $version) | .identifier)')
        udid=$(xcrun simctl list devices available -j | jq -er --arg runtime "$runtime" --arg name "$DEVICE_NAME" \
            'first(.devices[$runtime][] | select(.name == $name) | .udid)')
        # Disables the services while the simulator is off, then boots it once.
        "$INSTALL_DIR/simslim" on "$udid"
    fi

    # Opens the simulator UI, validates the device, and sets the outputs, like the regular UI test
    # jobs. Boots the device in the stock variant.
    "$SCRIPT_DIR/ci-boot-simulator.sh" --device "$DEVICE_NAME" --os-version "$OS_VERSION" --platform iOS
}

measure() {
    require_variant
    if [[ -z "$UDID" || -z "$LABEL" ]]; then
        log_error "Error: --udid and --label are required for measure"
        usage
    fi

    # Fail instead of comparing two stock simulators.
    if [[ "$VARIANT" == "slim" ]]; then
        "$INSTALL_DIR/simslim" verify "$UDID"
    fi

    local usage_json swap
    usage_json=$("$INSTALL_DIR/simslim" measure "$UDID" --json | jq -c .)
    swap=$(sysctl -n vm.swapusage)
    log_info "SIMSLIM_RESULT variant=$VARIANT label=$LABEL measure=$usage_json swap=$swap"
    vm_stat
}

case "$ACTION" in
    install) install ;;
    boot) boot ;;
    measure) measure ;;
    *) log_error "Error: --action must be 'install', 'boot', or 'measure'"; usage ;;
esac
