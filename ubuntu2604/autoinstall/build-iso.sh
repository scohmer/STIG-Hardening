#!/usr/bin/env bash
# Build an unattended Ubuntu 26.04 STIG install ISO, fully offline.
#
# Usage:
#   ./build-iso.sh -i ubuntu-26.04.1-live-server-amd64.iso -o ubuntu2604-stig.iso \
#                  [-a autoinstall.yaml | autoinstall-luks.yaml] [-p ../offline/stig-payload]
#
#   -i  stock Ubuntu 26.04 live-server ISO (copied in on approved media)
#   -o  output ISO
#   -a  autoinstall file to embed (default: autoinstall.yaml)
#   -p  optional payload dir copied to /stig on the ISO and to /opt/stig on the
#       installed system (Ansible playbook + offline .deb bundle). Build it with
#       ../ansible/scripts/stage-offline.sh then ../ansible/scripts/make-payload.sh.
#
# Needs: xorriso (apt install xorriso). No network access.
# The original El Torito / EFI boot setup is replayed from the source ISO, so
# the result boots on both UEFI and BIOS firmware exactly like the stock ISO.
set -euo pipefail

SRC_ISO="" OUT_ISO="" AI_FILE="autoinstall.yaml" PAYLOAD=""
while getopts "i:o:a:p:h" opt; do
  case "$opt" in
    i) SRC_ISO=$OPTARG ;;
    o) OUT_ISO=$OPTARG ;;
    a) AI_FILE=$OPTARG ;;
    p) PAYLOAD=$OPTARG ;;
    *) sed -n '2,20p' "$0"; exit 1 ;;
  esac
done
[[ -f "$SRC_ISO" && -n "$OUT_ISO" && -f "$AI_FILE" ]] || { sed -n '2,20p' "$0"; exit 1; }
command -v xorriso >/dev/null || { echo "xorriso is required" >&2; exit 1; }

# Validate the YAML before burning an ISO.
python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); assert d["autoinstall"]["version"]==1' "$AI_FILE" \
  || { echo "autoinstall YAML failed validation: $AI_FILE" >&2; exit 1; }
if grep -q 'CHANGEME' "$AI_FILE"; then
  echo "WARNING: $AI_FILE still contains CHANGEME values (default password, mirror URL...)." >&2
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Pull out the GRUB config so we can add the autoinstall kernel argument.
xorriso -osirrox on -indev "$SRC_ISO" -extract /boot/grub/grub.cfg "$WORK/grub.cfg" >/dev/null 2>&1
chmod u+w "$WORK/grub.cfg"

# Prepend an unattended entry and make it the default with a short timeout.
# "autoinstall" on the kernel command line skips the confirmation prompt.
# The installer reads /autoinstall.yaml from the root of the install media.
first_linux=$(grep -m1 -E '^\s*linux\s+/casper/vmlinuz' "$WORK/grub.cfg" | sed -E 's/^\s*linux\s+//; s/\s+---.*$//')
first_initrd=$(grep -m1 -E '^\s*initrd\s+/casper/initrd' "$WORK/grub.cfg" | sed -E 's/^\s*initrd\s+//')
[[ -n "$first_linux" && -n "$first_initrd" ]] || { echo "Could not find kernel/initrd lines in grub.cfg" >&2; exit 1; }
{
  echo 'set timeout=5'
  echo 'set default=0'
  echo 'menuentry "Ubuntu 26.04 STIG baseline - UNATTENDED, WIPES THE LARGEST DISK" {'
  echo '    set gfxpayload=keep'
  echo "    linux   ${first_linux} autoinstall ---"
  echo "    initrd  ${first_initrd}"
  echo '}'
  sed -E '/^\s*set (timeout|default)=/d' "$WORK/grub.cfg"
} > "$WORK/grub.new"

MAP_ARGS=(-map "$AI_FILE" /autoinstall.yaml -map "$WORK/grub.new" /boot/grub/grub.cfg)
if [[ -n "$PAYLOAD" ]]; then
  [[ -d "$PAYLOAD" ]] || { echo "payload dir not found: $PAYLOAD" >&2; exit 1; }
  MAP_ARGS+=(-map "$PAYLOAD" /stig)
fi

xorriso -indev "$SRC_ISO" -outdev "$OUT_ISO" \
  "${MAP_ARGS[@]}" \
  -boot_image any replay 2>&1 | grep -vE '^xorriso : (UPDATE|NOTE)' || true

[[ -s "$OUT_ISO" ]] || { echo "ISO build failed" >&2; exit 1; }
sha256sum "$OUT_ISO" | tee "${OUT_ISO}.sha256"
echo "Built $OUT_ISO"
