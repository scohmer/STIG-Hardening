#!/usr/bin/env bash
# Build a self-installing Rocky 9 STIG ISO from the stock DVD ISO, fully offline.
# Run on any Rocky/RHEL 9 machine with the "lorax" package installed (it is on the DVD).
#
#   ./build-iso.sh Rocky-9.x-x86_64-dvd.iso rocky9-stig.iso [kickstart]
#
# What it does:
#   - validates the kickstart (ksvalidator, if pykickstart is installed)
#   - embeds the kickstart in the ISO (mkksiso) and makes it the default boot entry
#   - adds fips=1 to the INSTALLER kernel line (required for a real FIPS install)
set -euo pipefail

SRC_ISO=${1:?usage: $0 <source-dvd.iso> <output.iso> [kickstart]}
OUT_ISO=${2:?usage: $0 <source-dvd.iso> <output.iso> [kickstart]}
KS=${3:-"$(dirname "$0")/rocky9-stig.ks"}

command -v mkksiso >/dev/null || { echo "mkksiso not found: dnf install lorax (from the DVD/local repo)"; exit 1; }

if grep -q 'ChangeMe-Rocky9-STIG' "$KS" || grep -q '^# sshkey' "$KS"; then
  echo "WARNING: $KS still has placeholder passwords and/or no SSH key. OK for a lab, not for production."
fi

if command -v ksvalidator >/dev/null; then
  ksvalidator -v RHEL9 "$KS"
else
  echo "ksvalidator not found (pykickstart); skipping kickstart validation"
fi

# -c appends to the installer kernel command line.
# inst.ks is set by mkksiso to the embedded file.
mkksiso --ks "$KS" -c "fips=1 inst.text" "$SRC_ISO" "$OUT_ISO"

# Optional: implantisomd5 for media check, then print checksum for your records.
command -v implantisomd5 >/dev/null && implantisomd5 "$OUT_ISO" || true
sha256sum "$OUT_ISO"
echo "Built $OUT_ISO"
