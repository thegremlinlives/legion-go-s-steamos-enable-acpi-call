# Legion Go SteamOS acpi_call Enabler

A robust script designed for **SteamOS (HoloISO, Bazzite, or official Valve builds)** on the Legion Go S to enable `acpi_call`. 

This allows users to interface directly with the Embedded Controller (EC) for manual fan control allowing the use of Legion Go Remapper for instance (https://github.com/aarron-lee/LegionGoRemapper).

## Features

* **SteamOS Optimized:** Automatically toggles `steamos-readonly` to allow system modifications.
* **Kernel Header Auto-Detection:** Scrapes the SteamOS package mirrors to find and install the exact `linux-neptune` headers matching your running kernel.
* **Keyring Recovery:** Built-in logic to fix broken Pacman keyrings, a common issue on SteamOS after being in read-only mode for long periods.
* **Safe Execution:** Uses an `EXIT` trap to ensure the filesystem is relocked (Read-Only) even if the script fails or is interrupted.
* **DKMS Support:** Installs via DKMS so the module can potentially persist through minor kernel updates.

---

## Quick Installation

You can run the script directly from GitHub using the following command. This is ideal if you are on the command line in **Desktop Mode** or logged in via **SSH**.

```bash
curl -L [https://raw.githubusercontent.com/thegremlinlives/legion-go-s-steamos-enable-acpi-call/main/enable_acpi_call.sh](https://raw.githubusercontent.com/thegremlinlives/legion-go-s-steamos-enable-acpi-call/main/enable_acpi_call.sh) | bash


