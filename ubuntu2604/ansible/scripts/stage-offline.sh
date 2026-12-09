#!/usr/bin/env bash
# Run on a CONNECTED staging host. Produces everything the disconnected side
# needs for Ubuntu 26.04, under ../../offline/:
#   debs/        every STIG package plus dependencies (for stig_pkg_source: bundle)
#   collections/ vendored Ansible collections from requirements.yml (none today)
#   SHA256SUMS   checksums for transfer review
#
# Downloads happen inside a clean ubuntu:26.04 container so dependency
# resolution matches a fresh install. Needs podman or docker.
# Usage: ./stage-offline.sh [extra-package ...]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROLE_DEFAULTS="$HERE/../roles/stig_ubuntu2604/defaults/main.yml"
OUT=$(cd "$HERE/../.." && pwd)/offline
mkdir -p "$OUT/debs" "$OUT/collections"

ENGINE=$(command -v podman || command -v docker || true)
[[ -n "$ENGINE" ]] || { echo "podman or docker required" >&2; exit 1; }

# Package list = stig_packages_present from the role defaults, plus classic
# sudo, GNU coreutils and ansible-core (so the target can run the playbook locally).
mapfile -t PKGS < <(python3 - "$ROLE_DEFAULTS" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for p in d["stig_packages_present"]:
    print(p)
PY
)
PKGS+=(sudo coreutils-from-gnu ansible-core "$@")
echo "Packages: ${PKGS[*]}"

"$ENGINE" run --rm -v "$OUT/debs:/out:Z" ubuntu:26.04 bash -euc "
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q --download-only --no-install-recommends ${PKGS[*]}
  cp /var/cache/apt/archives/*.deb /out/
"

if command -v ansible-galaxy >/dev/null && grep -qE '^\s*-\s' "$HERE/../requirements.yml"; then
  ansible-galaxy collection download -r "$HERE/../requirements.yml" -p "$OUT/collections"
fi

( cd "$OUT" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS )
echo "Staged $(ls "$OUT/debs" | wc -l) .deb files in $OUT/debs"
echo "Next: review, then carry $OUT across on approved media."
