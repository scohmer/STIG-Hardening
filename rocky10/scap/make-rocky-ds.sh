#!/usr/bin/env bash
# Make the upstream ComplianceAsCode RHEL 10 datastream applicable to Rocky 10.
#
# Upstream ssg-rhel10-ds.xml decides "is this RHEL 10?" by looking for an RPM
# named redhat-release. Rocky ships rocky-release instead, so an unmodified scan
# marks nearly every rule "notapplicable". This script changes only that one
# platform check to look for rocky-release, then validates the result.
#
#   ./make-rocky-ds.sh scap-security-guide-0.1.83.zip ../ansible/files/scap/ssg-rocky10-ds.xml
#   ./make-rocky-ds.sh ssg-rhel10-ds.xml               ../ansible/files/scap/ssg-rocky10-ds.xml
set -euo pipefail
IN=${1:?usage: $0 <ssg zip or ssg-rhel10-ds.xml> <output ds.xml>}
OUT=${2:?usage: $0 <ssg zip or ssg-rhel10-ds.xml> <output ds.xml>}
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

case "$IN" in
  *.zip)
    unzip -q -j "$IN" '*/ssg-rhel10-ds.xml' -d "$WORK" \
      || { echo "ssg-rhel10-ds.xml not found in $IN"; exit 1; }
    SRC="$WORK/ssg-rhel10-ds.xml" ;;
  *) SRC="$IN" ;;
esac

python3 -I - "$SRC" "$OUT" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
# The rpminfo_object behind CPE check installed_OS_is_rhel10
pat = re.compile(
    r'(<linux:rpminfo_object\b[^>]*\bid="oval:ssg-obj_rhel10:obj:\d+"[^>]*>\s*'
    r'<linux:name>)redhat-release(</linux:name>)')
text, n = pat.subn(r'\1rocky-release\2', text)
if n == 0:
    sys.exit("platform check obj_rhel10 not found; content layout changed, patch by hand")
open(dst, "w", encoding="utf-8").write(text)
print(f"patched {n} platform object(s) -> {dst}")
PY

if command -v oscap >/dev/null; then
  oscap ds sds-validate "$OUT" && echo "datastream validates"
  oscap info --profiles "$OUT" | grep -i stig || true
else
  echo "NOTE: oscap not installed here; validate on the controller with: oscap ds sds-validate $OUT"
fi
