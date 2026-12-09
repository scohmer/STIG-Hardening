#!/usr/bin/env bash
# Run on a CONNECTED build host (Ubuntu 24.04/26.04 or similar).
# Builds ssg-ubuntu2604-ds.xml from ComplianceAsCode with an extra, unofficial
# "stig" profile for 26.04 that reuses the 24.04 STIG control file.
# Output: ./ssg-ubuntu2604-ds.xml (carry it across with the rest of the bundle)
#
# Needs: git cmake make python3-jinja2 python3-yaml python3-setuptools xsltproc libxml2-utils
# Usage: ./build-scap-content.sh [git-ref]   (default: master; pin a release tag for repeatability)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REF=${1:-master}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

git clone --depth 1 --branch "$REF" https://github.com/ComplianceAsCode/content.git "$WORK/cac"
cd "$WORK/cac"
git log -1 --format='ComplianceAsCode %H %cd' | tee "$HERE/ssg-ubuntu2604-ds.SOURCE"

[[ -f products/ubuntu2604/product.yml ]] || { echo "This ComplianceAsCode ref has no ubuntu2604 product" >&2; exit 1; }
cp "$HERE/stig-ubuntu2604-local.profile" products/ubuntu2604/profiles/stig.profile

./build_product ubuntu2604 --datastream-only
cp build/ssg-ubuntu2604-ds.xml "$HERE/ssg-ubuntu2604-ds.xml"
sha256sum "$HERE/ssg-ubuntu2604-ds.xml" | tee "$HERE/ssg-ubuntu2604-ds.xml.sha256"

echo
echo "Profiles in the datastream:"
oscap info --profiles "$HERE/ssg-ubuntu2604-ds.xml" 2>/dev/null || true
