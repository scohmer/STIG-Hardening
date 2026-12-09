#!/usr/bin/env bash
# Run on the hardened Ubuntu 24.04 host (needs openscap-scanner, which the role installs).
# Evaluates the DISA STIG profile and writes results + an HTML report.
#
#   sudo ./scan.sh [path/to/ssg-ubuntu2404-ds.xml] [outdir]
set -euo pipefail
DS=${1:-/opt/stig/bundle/scap/ssg-ubuntu2404-ds.xml}
OUTDIR=${2:-/var/tmp/stig-scan}
PROFILE=xccdf_org.ssgproject.content_profile_stig
STAMP=$(hostname -s)-$(date -u +%Y%m%dT%H%M%SZ)

[ -r "$DS" ] || { echo "SCAP data stream not found: $DS"; exit 1; }
command -v oscap >/dev/null || { echo "oscap not installed (apt install openscap-scanner)"; exit 1; }
mkdir -p "$OUTDIR"

# Show which STIG release the content targets.
oscap info --profile "$PROFILE" "$DS" | sed -n '1,15p'

# oscap exits 2 when any rule fails; that is a normal result here.
set +e
oscap xccdf eval \
  --profile "$PROFILE" \
  --results "$OUTDIR/$STAMP-results.xml" \
  --results-arf "$OUTDIR/$STAMP-arf.xml" \
  --report "$OUTDIR/$STAMP-report.html" \
  "$DS"
rc=$?
set -e

echo
echo "Summary:"
grep -o 'result>[a-z]*<' "$OUTDIR/$STAMP-results.xml" | sort | uniq -c
echo "Report: $OUTDIR/$STAMP-report.html  (oscap exit $rc: 0 all pass, 2 some fail)"
