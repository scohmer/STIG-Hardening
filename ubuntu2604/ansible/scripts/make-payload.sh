#!/usr/bin/env bash
# Assemble the /stig payload that build-iso.sh embeds in the ISO and the
# installer copies to /opt/stig. Contains the Ansible tree and the .deb bundle.
# Usage: ./make-payload.sh [output-dir]   (default ../../offline/stig-payload)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BASE=$(cd "$HERE/../.." && pwd)
OUT=${1:-$BASE/offline/stig-payload}
rm -rf "$OUT"; mkdir -p "$OUT"
cp -a "$BASE/ansible" "$OUT/ansible"
rm -rf "$OUT/ansible/reports"
if compgen -G "$BASE/offline/debs/*.deb" >/dev/null; then
  mkdir -p "$OUT/offline"; cp -a "$BASE/offline/debs" "$OUT/offline/debs"
fi
[[ -f "$BASE/scap/ssg-ubuntu2604-ds.xml" ]] && { mkdir -p "$OUT/scap"; cp "$BASE/scap/ssg-ubuntu2604-ds.xml" "$OUT/scap/"; }
cp "$HERE/apply-local.sh" "$OUT/apply-local.sh"
chmod 0755 "$OUT/apply-local.sh"
echo "Payload ready: $OUT"
