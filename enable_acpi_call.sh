#!/usr/bin/env bash

set -euo pipefail

BASE_URL="https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-main/os/x86_64"

# ---------- Helpers ----------

fail() {
    echo "ERROR: $1"
    exit 1
}

ask_yes_no_continue() {
    local choice
    read -p "$1 (y/n): " choice || true
    case "$choice" in
        [yY]*) return 0 ;;
        [nN]*) return 1 ;;
        *) echo "Invalid input"; ask_yes_no_continue "$1" ;;
    esac
}

cleanup() {
    # Exit trap housekeeping
    local EXIT_CODE=$?
    
    if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
        rm -rf "$TMP_DIR"
    fi

    # Check state before relocking
    if [[ $(sudo steamos-readonly status) == *"disabled"* ]]; then
        echo "Safety: Re-enabling read-only mode..."
        sudo steamos-readonly enable
    fi

    if [ $EXIT_CODE -ne 0 ]; then
        echo "Script exited with an error. System has been relocked for safety."
    fi
}

trap cleanup EXIT

# ---------- Preconditions ----------

command -v wget >/dev/null || fail "wget not installed"
command -v pacman >/dev/null || fail "pacman not found"

# Exit immediately if the acpi_call module is already active
if lsmod | grep -q "^acpi_call"; then
    echo "The acpi_call kernel module is already loaded. No further action required."
    exit 0
fi

# disable read only
echo "Unlocking SteamOS filesystem..."
sudo steamos-readonly disable


# ---------- Step 1: Kernel detection ----------

echo "=== ACPI_CALL Installer ==="

KERNEL=$(uname -r)
echo "Detected kernel: $KERNEL"

KERNEL_BASE=$(echo "$KERNEL" | cut -d '-' -f1)
VALVE_TAG=$(echo "$KERNEL" | grep -o 'valve[0-9]*-[0-9]*' || true)

[[ -z "$VALVE_TAG" ]] && fail "Could not extract valve tag from kernel"

echo "Kernel base: $KERNEL_BASE"
echo "Valve tag: $VALVE_TAG"

# ---------- Step 2: Auto-match packages ----------

echo ""
echo "Fetching package list..."

TMP_DIR=$(mktemp -d ./acpi_call_tmp.XXXX)
cd "$TMP_DIR"

wget -qO packages.html "$BASE_URL" || fail "Failed to fetch package index"

echo "Searching for matching packages..."

KERNEL_PKG=$(grep -o "linux-neptune[^\"']*${KERNEL_BASE}[^\"']*${VALVE_TAG}[^\"']*pkg.tar.zst" packages.html | grep -v headers | head -n1 || true)
HEADERS_PKG=$(grep -o "linux-neptune[^\"']*headers[^\"']*${KERNEL_BASE}[^\"']*${VALVE_TAG}[^\"']*pkg.tar.zst" packages.html | head -n1 || true)

if [[ -z "$KERNEL_PKG" || -z "$HEADERS_PKG" ]]; then
    echo "Auto-detection failed."
    if ! ask_yes_no_continue "Would you like to manually specify packages?"; then
        fail "Cannot continue without packages"
    fi

    read -p "Enter kernel package filename: " KERNEL_PKG
    read -p "Enter headers package filename: " HEADERS_PKG
fi

echo "Kernel package: $KERNEL_PKG"
echo "Headers package: $HEADERS_PKG"

KERNEL_URL="$BASE_URL/$KERNEL_PKG"
HEADERS_URL="$BASE_URL/$HEADERS_PKG"

echo "Kernel URL: $KERNEL_URL"
echo "Headers URL: $HEADERS_URL"

# ---------- Step 3: Download with verification ----------

download_and_verify() {
    local url="$1"
    local file="$2"

    echo "Downloading $file..."
    wget --show-progress "$url" -O "$file" || fail "Download failed: $file"

    if [[ ! -f "$file" ]]; then
        fail "File missing after download: $file"
    fi

    if [[ ! -s "$file" ]]; then
        fail "Downloaded file is empty: $file"
    fi

    echo "Verified: $file"
}

download_and_verify "$KERNEL_URL" "$KERNEL_PKG"
download_and_verify "$HEADERS_URL" "$HEADERS_PKG"

# ---------- Step 4: Install with keyring recovery ----------

install_with_keyring_fix() {
    local pkg1="$1"
    local pkg2="$2"

    echo "Installing packages..."
    if sudo pacman -U --noconfirm "$pkg1" "$pkg2"; then
        echo "Install succeeded."
        return 0
    fi

    echo ""
    echo "Install failed. Possible keyring issue."

    if ask_yes_no_continue "Attempt to fix pacman keyring and retry?"; then
        echo "Fixing keyring..."

        sudo steamos-readonly disable || true
        sudo rm -rf /etc/pacman.d/gnupg
        sudo pacman-key --init
        sudo pacman-key --populate archlinux
        sudo pacman-key --populate holo || true
        sudo pacman -Sy archlinux-keyring --noconfirm
        sudo pacman-key --refresh-keys

        echo "Retrying install..."
        sudo pacman -U --noconfirm "$pkg1" "$pkg2" || fail "Install failed even after keyring fix"
    else
        fail "Install aborted due to keyring issue"
    fi
}

echo "Installing kernel and headers?"

sudo steamos-readonly disable || true
install_with_keyring_fix "$KERNEL_PKG" "$HEADERS_PKG"

# ---------- Step 5: Install dependencies ----------

echo "Installing dkms and acpi_call"

sudo pacman -Sy --noconfirm
sudo pacman -S --noconfirm dkms base-devel acpi_call-dkms

# ---------- Step 6: DKMS check ----------
echo "DKMS status:"
dkms status || true

echo "Registering module dependencies..."
sudo depmod -a

echo "Loading acpi_call module..."
for i in {1..3}; do
    if sudo modprobe acpi_call; then
        break
    fi
    echo "Waiting for DKMS build to register... (attempt $i)"
    sleep 2
done


# ---------- Step 7: Enable on boot ----------

echo "Enabling module on boot"

echo "acpi_call" | sudo tee /etc/modules-load.d/acpi_call.conf

echo "acpi_call installed and loaded."


# ---------- Step 8: Basic verification ----------
echo "--- Steam Deck Fan Control Verification ---"

# Check kernel module is loaded
if lsmod | grep -q "^acpi_call"; then
    echo "[PASS] acpi_call module is loaded."
else
    echo "[FAIL] acpi_call module is NOT loaded."
    exit 1
fi

# Check ACPI call interface exists
if [ -f /proc/acpi/call ]; then
    echo "[PASS] /proc/acpi/call interface exists."
else
    echo "[FAIL] /proc/acpi/call interface missing. Is the module installed?"
    exit 1
fi

echo ""
echo "=== SUCCESS ==="

