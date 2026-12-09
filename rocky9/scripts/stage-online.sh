#!/usr/bin/env bash
# Run on a CONNECTED staging machine (Rocky/RHEL 9 preferred). Produces one tarball to
# carry across the air gap: rocky9-stig-offline-<date>.tar.gz plus its .sha256.
#
#   ./stage-online.sh [--mirror]      # --mirror also reposyncs BaseOS + AppStream (~15+ GB)
#
# Contents:
#   collections/   Ansible collection tarballs from ansible/requirements.yml
#   mirror/        (optional) BaseOS + AppStream with repodata, for an internal HTTP mirror
#   rocky9-stig/   this project folder (kickstart, ansible, scripts, README)
# The Rocky 9 DVD ISO itself is downloaded separately and checksummed against
# the CHECKSUM file published with it.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PROJ=$(cd "$HERE/.." && pwd)
OUT=$(mktemp -d)/rocky9-stig-offline
mkdir -p "$OUT/collections"

echo "== Downloading Ansible collections"
ansible-galaxy collection download -r "$PROJ/ansible/requirements.yml" -p "$OUT/collections"

if [ "${1:-}" = "--mirror" ]; then
  echo "== Syncing Rocky 9 BaseOS and AppStream (needs dnf-plugins-core)"
  mkdir -p "$OUT/mirror"
  for r in baseos:BaseOS appstream:AppStream; do
    dnf reposync --repoid="${r%%:*}" --download-metadata --newest-only -p "$OUT/mirror"
    mkdir -p "$OUT/mirror/${r##*:}/x86_64"
    mv "$OUT/mirror/${r%%:*}" "$OUT/mirror/${r##*:}/x86_64/os"
  done
  # Serve $OUT/mirror over HTTP as <base>/BaseOS/x86_64/os and <base>/AppStream/x86_64/os,
  # or adjust offline_repos_mirror_base / the template to match your layout.
fi

echo "== Copying project"
rsync -a --exclude 'reports/*' --exclude 'collections/ansible_collections' "$PROJ/" "$OUT/rocky9-stig/"

TAR="$PWD/rocky9-stig-offline-$(date +%Y%m%d).tar.gz"
tar -C "$(dirname "$OUT")" -czf "$TAR" rocky9-stig-offline
sha256sum "$TAR" > "$TAR.sha256"
echo "Created $TAR"
cat "$TAR.sha256"
