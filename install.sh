#!/usr/bin/env bash
# One-liner installer/updater helper for omarchy-vpn-spaces.
# Checks dependencies first, never tears down active namespaces on --update.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="install"
PASS_ARGS=()

for arg in "$@"; do
    case "$arg" in
        --update) MODE="update" ;;
        --doctor) MODE="doctor" ;;
        -h|--help)
            cat <<'EOF'
Usage: ./install.sh [--update|--doctor] [args passed to omarchy-vpn-spaces]
EOF
            exit 0
            ;;
        *) PASS_ARGS+=("$arg") ;;
    esac
done

REQUIRED=(ip wg nsenter setpriv flock python3 sudo)
MISSING=()
for bin in "${REQUIRED[@]}"; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        MISSING+=("$bin")
    fi
done

if (( ${#MISSING[@]} > 0 )); then
    echo "[ERROR] Missing required commands: ${MISSING[*]}" >&2
    echo "On Arch/Omarchy install them with:" >&2
    echo "  sudo pacman -S --needed iproute2 wireguard-tools util-linux python sudo" >&2
    exit 1
fi

OPTIONAL=(nmcli curl wl-paste zbarimg jq)
OPT_MISSING=()
for bin in "${OPTIONAL[@]}"; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        OPT_MISSING+=("$bin")
    fi
done
if (( ${#OPT_MISSING[@]} > 0 )); then
    echo "[INFO] Optional helpers not found (features will degrade gracefully): ${OPT_MISSING[*]}"
fi

chmod +x "$REPO_DIR/bin/omarchy-vpn-spaces" "$REPO_DIR/bin/vpn-netns" "$REPO_DIR/bin/vpn-launch" "$REPO_DIR/bin/vpn-open-url" "$REPO_DIR/bin/ip-info"
exec "$REPO_DIR/bin/omarchy-vpn-spaces" "$MODE" "${PASS_ARGS[@]}"
