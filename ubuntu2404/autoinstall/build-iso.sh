#!/usr/bin/env bash
# Remaster the Ubuntu 24.04 live-server ISO so it installs unattended from
# autoinstall/user-data. Runs offline. Needs: xorriso.
#
#   ./build-iso.sh ubuntu-24.04.x-live-server-amd64.iso u2404-stig.iso [--with-ansible]
#
# --with-ansible also copies ../ansible (and ../bundle if present) to /stig on the
# ISO; the late-commands in user-data copy it to /opt/stig on the installed system.
set -euo pipefail

SRC_ISO=${1:?source ISO}
OUT_ISO=${2:?output ISO}
WITH_ANSIBLE=${3:-}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
command -v xorriso >/dev/null || { echo "xorriso is required (apt install xorriso)"; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Pull the boot menus out of the ISO.
xorriso -osirrox on -indev "$SRC_ISO" \
  -extract /boot/grub/grub.cfg "$WORK/grub.cfg" \
  -extract /boot/grub/loopback.cfg "$WORK/loopback.cfg" 2>/dev/null
chmod u+w "$WORK"/*.cfg

# Add "autoinstall ds=nocloud;s=/cdrom/nocloud/" to every installer kernel line.
# The "autoinstall" keyword skips the "Continue with autoinstall?" prompt.
for f in "$WORK/grub.cfg" "$WORK/loopback.cfg"; do
  sed -E -i 's#^(\s*linux\s+/casper/(hwe-)?vmlinuz)#\1 autoinstall ds=nocloud\\\;s=/cdrom/nocloud/#' "$f"
  sed -E -i 's#^set timeout=.*#set timeout=5#' "$f"
done
grep -q 'autoinstall ds=nocloud' "$WORK/grub.cfg" || { echo "Could not patch grub.cfg"; exit 1; }

MAPS=(
  -map "$WORK/grub.cfg" /boot/grub/grub.cfg
  -map "$WORK/loopback.cfg" /boot/grub/loopback.cfg
  -map "$HERE/user-data" /nocloud/user-data
  -map "$HERE/meta-data" /nocloud/meta-data
)
if [ "$WITH_ANSIBLE" = "--with-ansible" ]; then
  MAPS+=(-map "$ROOT/ansible" /stig/ansible -map "$ROOT/scripts" /stig/scripts)
  [ -d "$ROOT/bundle" ] && MAPS+=(-map "$ROOT/bundle" /stig/bundle)
fi

# Replay the original El Torito / EFI boot setup so the ISO still boots BIOS and UEFI.
rm -f "$OUT_ISO"
xorriso -indev "$SRC_ISO" -outdev "$OUT_ISO" "${MAPS[@]}" -boot_image any replay
echo "Built $OUT_ISO"
sha256sum "$OUT_ISO"
