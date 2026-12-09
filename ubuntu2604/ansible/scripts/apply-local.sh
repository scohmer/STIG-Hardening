#!/usr/bin/env bash
# Run ON the freshly installed 26.04 host (from /opt/stig) with no controller
# and no network: installs ansible-core from the bundle if needed, then applies
# the role against localhost.
# Usage: sudo /opt/stig/apply-local.sh [extra ansible-playbook args]
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
if ! command -v ansible-playbook >/dev/null; then
  if compgen -G "$HERE/offline/debs/*.deb" >/dev/null; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$HERE"/offline/debs/*.deb
  else
    apt-get install -y ansible-core
  fi
fi
SRC=mirror
compgen -G "$HERE/offline/debs/*.deb" >/dev/null && SRC=bundle
cd "$HERE/ansible"
export ANSIBLE_BECOME_ASK_PASS=False
exec ansible-playbook -i localhost, -c local site.yml \
  -e stig_target_hosts=localhost -e ansible_become=false \
  -e "stig_pkg_source=$SRC" -e "stig_bundle_local_dir=$HERE/offline/debs" "$@"
