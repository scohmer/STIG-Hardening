#!/usr/bin/env bash
# Run on the DISCONNECTED Ansible control node after unpacking the staging tarball.
#
#   ./install-offline.sh /path/to/rocky9-stig-offline/collections
#
# Installs the vendored collections into ansible/collections (no network used).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:?usage: $0 <dir with collection tarballs and requirements.yml>}
DEST=$(cd "$HERE/../ansible" && pwd)/collections
# The downloaded requirements.yml names tarballs relative to its own folder.
cd "$SRC"
ansible-galaxy collection install --offline -r requirements.yml -p "$DEST"
ansible-galaxy collection list -p "$DEST"
