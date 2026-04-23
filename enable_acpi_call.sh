#!/bin/bash


##################
# Initialization #
##################
set -euo pipefail

BASE_URL="https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-main/os/x86_64"

START_DIR=$(pwd)

TMP_DIR=$(mktemp -d -p "$PWD" acpi_call_tmp.XXXX)

cleanup() {
    echo "Running exit cleanup..."
    sudo steamos-readonly enable &>/dev/null || true
    
    # Move back to where we started
    [[ -v START_DIR ]] && [[ -d "$START_DIR" ]] && cd "$START_DIR" || true
    
    # Clean up temp files
    [[ -v TMP_DIR ]] && [[ -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}

trap cleanup EXIT


####################
# Helper Functions #
####################

fail() {
    echo "ERROR: $1"
    exit 1
}

ask_yes_no_continue() {
    local choice
    # Use -r and || true to keep read stable
    read -r -p "$1 (y/n): " choice || true
    case "$choice" in
        [yY]*) return 0 ;;
        [nN]*) return 1 ;;
        *) echo "Please enter y or n."; ask_yes_no_continue "$1" ;;
    esac
}


is_acpi_call_loaded() {
    lsmod | grep -q "acpi_call"
}

download_and_verify() {
    local url="$1" file="$2"
    echo "Downloading $file..."
    wget -q --show-progress "$url" -O "$file" && [[ -s "$file" ]] || fail "Download failure: $file"
}

reset_keyring() {
    echo "Resetting packman keyring"
    sudo steamos-readonly disable
    sudo rm -rf /etc/pacman.d/gnupg
    sudo pacman-key --init
    sudo pacman-key --populate archlinux holo
    sudo pacman -Sy archlinux-keyring holo-keyring
}

install_packages() {
    local pkg1="$1"
    local pkg2="$2"

    echo "Installing packages... $pkg1, $pkg2"
    if ! sudo pacman -U --noconfirm "$pkg1" "$pkg2"; then
        # Usually a keyring or signature issue. 
        reset_keyring
        sudo pacman -U --noconfirm "$pkg1" "$pkg2" || fail "Failed to install packages: $pkg1, $pkg2"
    fi
    echo "Install succeeded."
}


##################
# Pre conditions #
##################
command -v wget >/dev/null || fail "wget not installed"
command -v pacman >/dev/null || fail "pacman not found"


##################################
# Set admin password if reuqired #
##################################

STATUS=$(passwd -S deck | awk '{print $2}')
if [ "$STATUS" = "NP" ]; then
    echo "You need to set an admin password..."
    # 2. Run the passwd command to let the user set it
    passwd
fi


################################
# Check Packman keyring status #
################################
[ ! -f "/etc/pacman.d/gnupg/trustdb.gpg" ] && reset_keyring


#############################
# Disable steam os readonly #
#############################
sudo steamos-readonly disable


####################
# Kernel detection #
####################
KERNEL=$(uname -r)
KERNEL_BASE=$(echo "$KERNEL" | cut -d '-' -f1)
VALVE_TAG=$(echo "$KERNEL" | grep -o 'valve[0-9]*-[0-9]*' || true)
[[ -z "$VALVE_TAG" ]] && fail "Could not extract valve tag from kernel"


###############################
# Find module matching kernel #
###############################
cd "$TMP_DIR"
wget -qO packages.html "$BASE_URL" || fail "Failed to fetch package index"

KERNEL_PKG=$(grep -o "linux-neptune[^\"']*${KERNEL_BASE}[^\"']*${VALVE_TAG}[^\"']*pkg.tar.zst" packages.html | grep -v headers | head -n1 || true)
HEADERS_PKG=$(grep -o "linux-neptune[^\"']*headers[^\"']*${KERNEL_BASE}[^\"']*${VALVE_TAG}[^\"']*pkg.tar.zst" packages.html | head -n1 || true)

[[ -z "$KERNEL_PKG" || -z "$HEADERS_PKG" ]] && fail "Failed to find packages for kernel module"


KERNEL_URL="$BASE_URL/$KERNEL_PKG"
HEADERS_URL="$BASE_URL/$HEADERS_PKG"


##################################
# Download kernel module package #
##################################
download_and_verify "$KERNEL_URL" "$KERNEL_PKG"
download_and_verify "$HEADERS_URL" "$HEADERS_PKG"


####################
# Install packages #
####################
sudo steamos-readonly disable || true
install_packages "$KERNEL_PKG" "$HEADERS_PKG"


########################
# Install dependencies #
########################
echo "Installing dkms and acpi_call"
sudo pacman -S --noconfirm --needed dkms base-devel acpi_call-dkms


##############
# DKMS check #
##############
dkms status || true
sudo depmod -a

# Load module, and retry 3 times if it does not work.
echo "Loading acpi_call module..."
for i in {1..3}; do
    sudo modprobe acpi_call && break
    echo "Waiting for DKMS build to register... (attempt $i)"
    sleep 2
done


##################
# Enable on boot #
##################
echo "acpi_call" | sudo tee /etc/modules-load.d/acpi_call.conf
echo "acpi_call installed and loaded."


################
# Verification #
################
echo "Waiting 5 seconds before verification..."
sleep 5

if is_acpi_call_loaded; then
    echo "[PASS] acpi_call module is loaded."
else
    echo "[FAIL] acpi_call module is NOT loaded."
    exit 1
fi

# Check ACPI call interface exists
if [ -f /proc/acpi/call ]; then
    echo "[PASS] /proc/acpi/call interface exists."
else
    echo "[FAIL] /proc/acpi/call interface missing. Hardware communication failed."
    exit 1
fi


