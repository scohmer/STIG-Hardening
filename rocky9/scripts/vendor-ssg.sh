#!/usr/bin/env bash
# Vendor the SCAP Security Guide STIG playbook + datastream into ansible/vendor/, offline.
#
#   ./vendor-ssg.sh                                  # use the scap-security-guide installed here
#   ./vendor-ssg.sh /mnt/dvd/AppStream/Packages/s/scap-security-guide-*.rpm   # from DVD/mirror RPM
#
# Use the SAME scap-security-guide version that your target hosts get from the local repo,
# so remediation (Ansible) and verification (OpenSCAP) come from identical content.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
VENDOR="$HERE/../ansible/vendor"
mkdir -p "$VENDOR"

if [ $# -ge 1 ]; then
  RPM=$1
  WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
  (cd "$WORK" && rpm2cpio "$RPM" | cpio -idm --quiet)
  ROOT=$WORK
  VERSION=$(rpm -qp --qf '%{VERSION}-%{RELEASE}' "$RPM")
else
  ROOT=""
  VERSION=$(rpm -q --qf '%{VERSION}-%{RELEASE}' scap-security-guide)
fi

ANS="$ROOT/usr/share/scap-security-guide/ansible"
DS="$ROOT/usr/share/xml/scap/ssg/content"

# Rocky's build may use rl9 naming; upstream/RHEL uses rhel9. Take the first that exists.
PB=""; for p in rl9 rocky9 rhel9; do
  [ -f "$ANS/$p-playbook-stig.yml" ] && { PB="$ANS/$p-playbook-stig.yml"; break; }
done
DSF=""; for p in rl9 rocky9 rhel9; do
  [ -f "$DS/ssg-$p-ds.xml" ] && { DSF="$DS/ssg-$p-ds.xml"; break; }
done
[ -n "$PB" ]  || { echo "No *-playbook-stig.yml found under $ANS"; ls "$ANS" 2>/dev/null | head; exit 1; }
[ -n "$DSF" ] || { echo "No ssg-*9-ds.xml found under $DS"; exit 1; }

# Point the generated playbook at our inventory group instead of "all".
sed -E 's/^([[:space:]]*-?[[:space:]]*hosts:)[[:space:]]*all[[:space:]]*$/\1 rocky9_stig/' "$PB" > "$VENDOR/ssg-rocky9-stig.yml"
cp "$DSF" "$VENDOR/$(basename "$DSF")"
echo "$VERSION" > "$VENDOR/SSG_VERSION"
echo "$(basename "$PB") $(basename "$DSF")" >> "$VENDOR/SSG_VERSION"

echo "Vendored scap-security-guide $VERSION"
echo "  playbook:   $VENDOR/ssg-rocky9-stig.yml (from $(basename "$PB"))"
echo "  datastream: $VENDOR/$(basename "$DSF")"
echo
echo "STIG version inside the datastream:"
oscap info --profile xccdf_org.ssgproject.content_profile_stig "$DSF" 2>/dev/null | grep -Ei 'title|description' | head -3 || true
echo
echo "Tunable variables in the playbook (override in ansible/vars/ssg_overrides.yml):"
grep -oE '^ +var_[a-z0-9_]+:' "$VENDOR/ssg-rocky9-stig.yml" | tr -d ' :' | sort -u | column -c 120 || true
echo
echo "Collections the playbook calls (must be in ansible/collections):"
grep -oE '(ansible\.posix|community\.[a-z_]+)\.[a-z_]+' "$VENDOR/ssg-rocky9-stig.yml" | sort | uniq -c || true
