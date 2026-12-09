#!/usr/bin/env bash
# CONNECTED SIDE. Build the transfer bundle for the air-gapped network.
# Run on an internet-connected Rocky Linux 10 host (same CPU arch as targets)
# from inside a checkout of this rocky10/ folder.
#
#   ./offline/stage-connected.sh /srv/stage            # everything
#   SKIP_REPOS=1 SKIP_ISO=1 ./offline/stage-connected.sh /srv/stage   # tooling only
#
# Produces /srv/stage/rocky10-stig-bundle-<date>.tar plus a .sha256 file.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:?usage: $0 <staging dir>}
ARCH=${ARCH:-x86_64}
SSG_VERSION=${SSG_VERSION:-0.1.83}      # keep equal to the role tag in requirements.yml
ROCKY_ISO_URL=${ROCKY_ISO_URL:-https://download.rockylinux.org/pub/rocky/10/isos/${ARCH}}
STAMP=$(date -u +%Y%m%d)
B="$OUT/bundle"
mkdir -p "$B"/{repo,iso,ansible,scap}

sudo dnf -y install dnf-plugins-core createrepo_c ansible-core unzip curl lorax pykickstart >/dev/null

# 1. Package mirror (newest versions only keeps it to a few GB)
if [ "${SKIP_REPOS:-0}" != "1" ]; then
  for r in baseos:BaseOS appstream:AppStream; do
    id=${r%%:*}; name=${r##*:}
    dest="$B/repo/rocky/10/$name/$ARCH/os"
    mkdir -p "$dest"
    dnf reposync --repoid="$id" --arch="$ARCH" --arch=noarch --newest-only \
        --download-metadata --norepopath -p "$dest"
  done
  cp /etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-10 "$B/repo/rocky/10/"
fi

# 2. Install DVD ISO + checksum
if [ "${SKIP_ISO:-0}" != "1" ]; then
  ( cd "$B/iso"
    curl -fsSLO "$ROCKY_ISO_URL/CHECKSUM"
    ISO=$(grep -oE "Rocky-10\.[0-9]+-${ARCH}-dvd1?\.iso" CHECKSUM | sort -V | tail -n1)
    [ -n "$ISO" ] || { echo "no DVD ISO listed in CHECKSUM"; exit 1; }
    curl -fSLO "$ROCKY_ISO_URL/$ISO"
    grep "($ISO)" CHECKSUM | sha256sum -c - )
fi

# 3. Ansible role + collections, vendored
cp -a "$HERE/ansible/." "$B/ansible/"
( cd "$B/ansible"
  rm -rf vendor/roles/* vendor/collections/*
  ansible-galaxy role install -r requirements.yml -p vendor/roles
  ansible-galaxy collection download -r requirements.yml -p vendor/collections )

# 4. SCAP content matching the role version, adapted for Rocky
( cd "$B/scap"
  base=https://github.com/ComplianceAsCode/content/releases/download/v${SSG_VERSION}
  curl -fSLO "$base/scap-security-guide-${SSG_VERSION}.zip"
  curl -fsSLO "$base/scap-security-guide-${SSG_VERSION}.zip.sha512" \
    && sha512sum -c "scap-security-guide-${SSG_VERSION}.zip.sha512" \
    || echo "WARNING: no published sha512 found; record the hash below instead" )
"$HERE/scap/make-rocky-ds.sh" "$B/scap/scap-security-guide-${SSG_VERSION}.zip" \
    "$B/ansible/files/scap/ssg-rocky10-ds.xml"

# 5. Kickstart + docs travel too
cp -a "$HERE/kickstart" "$HERE/scap" "$HERE/offline" "$HERE/README.md" "$B/"
rm -f "$B/kickstart/build.env"

# 6. Manifest + tarball
( cd "$B" && find . -type f ! -name MANIFEST.sha256 -print0 | sort -z | xargs -0 sha256sum > "$OUT/MANIFEST.tmp" \
  && mv "$OUT/MANIFEST.tmp" MANIFEST.sha256 )
TAR="$OUT/rocky10-stig-bundle-$STAMP.tar"
tar -C "$OUT" -cf "$TAR" bundle
sha256sum "$TAR" | tee "$TAR.sha256"
echo "Carry $TAR and $TAR.sha256 across the air gap."
