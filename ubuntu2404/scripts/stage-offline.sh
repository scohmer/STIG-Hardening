#!/usr/bin/env bash
# Run on an INTERNET-CONNECTED Ubuntu 24.04 machine (same CPU arch as the targets).
# Builds ../bundle/ with everything the disconnected side needs:
#   bundle/apt-repo/       signed flat APT repo with the STIG packages and their dependencies
#   bundle/collections/    Ansible collection tarballs (ansible.posix, community.general)
#   bundle/scap/           ComplianceAsCode SCAP content (ssg-ubuntu2404-ds.xml)
#   bundle/wheels/         ansible-core wheels for a control node without apt access (optional)
#   bundle/SHA256SUMS      checksums to verify after transfer
# Then carry bundle/ (or bundle.tar.gz) across the air gap.
#
#   CAC_VERSION=0.1.79 ./stage-offline.sh
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
OUT="$ROOT/bundle"
CAC_VERSION=${CAC_VERSION:-0.1.79}   # check github.com/ComplianceAsCode/content/releases for newer
GPG_NAME=${GPG_NAME:-"STIG offline bundle signing key"}

. /etc/os-release
[ "$VERSION_ID" = "24.04" ] || { echo "Run this on Ubuntu 24.04 so dependency versions match."; exit 1; }
sudo apt-get update
sudo apt-get install -y apt-utils gnupg dpkg-dev unzip python3-pip ansible-core

mkdir -p "$OUT"/{apt-repo,collections,scap,wheels}

# 1. Packages: the role's list plus OpenSCAP, resolved recursively.
PKGS=$(python3 - "$ROOT/ansible/roles/ubuntu2404_stig/defaults/main.yml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
print(" ".join(d["u24stig_packages_required"] + ["openscap-scanner", "openscap-common", "xorriso", "whois"]))
PY
)
echo "Resolving: $PKGS"
DEPS=$(apt-cache depends --recurse --no-recommends --no-suggests --no-conflicts \
        --no-breaks --no-replaces --no-enhances $PKGS | grep -E '^\w' | sort -u)
( cd "$OUT/apt-repo" && apt-get download $DEPS 2>&1 | grep -v '^Get:' || true )

# Index and sign the repo (STIG UBTU-24-300001 forbids unsigned repos).
if ! gpg --list-secret-keys "$GPG_NAME" >/dev/null 2>&1; then
  gpg --batch --pinentry-mode loopback --passphrase '' \
      --quick-gen-key "$GPG_NAME" rsa3072 sign 2y
fi
( cd "$OUT/apt-repo"
  apt-ftparchive packages . > Packages
  gzip -kf Packages
  apt-ftparchive -o APT::FTPArchive::Release::Origin=stig-bundle release . > Release
  gpg --batch --yes --local-user "$GPG_NAME" --clearsign -o InRelease Release
  gpg --batch --yes --local-user "$GPG_NAME" -abs -o Release.gpg Release
  gpg --batch --yes --export "$GPG_NAME" > stig-bundle.gpg )

# 2. Ansible collections.
ansible-galaxy collection download -r "$ROOT/ansible/requirements.yml" -p "$OUT/collections"

# 3. SCAP content from ComplianceAsCode.
curl -fL -o "$OUT/scap/scap-security-guide-$CAC_VERSION.zip" \
  "https://github.com/ComplianceAsCode/content/releases/download/v$CAC_VERSION/scap-security-guide-$CAC_VERSION.zip"
unzip -o -j "$OUT/scap/scap-security-guide-$CAC_VERSION.zip" \
  "scap-security-guide-$CAC_VERSION/ssg-ubuntu2404-ds.xml" \
  "scap-security-guide-$CAC_VERSION/ansible/ubuntu2404-playbook-stig.yml" -d "$OUT/scap/" || \
  echo "WARN: ubuntu2404 files not found in this release zip; check the zip contents."

# 4. Optional: ansible-core wheels for a control node that is not Ubuntu 24.04.
python3 -m pip download --dest "$OUT/wheels" "ansible-core>=2.16,<2.19" || true

# 5. Checksums and archive.
( cd "$OUT" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS )
tar -C "$ROOT" -czf "$ROOT/bundle.tar.gz" bundle
echo "Done. Copy $ROOT/bundle.tar.gz across the air gap; verify with: (cd bundle && sha256sum -c SHA256SUMS)"
echo "DISA's own SCAP benchmark and STIG zip are a manual download from cyber.mil (see README)."
