#!/usr/bin/env bash
# Apply the Rocky 9 STIG baseline. Extra args go to ansible-playbook, e.g.
#   ./run-stig.sh -l r9-stig-01.example.local
#   ./run-stig.sh --skip-tags verify          # remediate only
#   ./run-stig.sh --tags verify               # scan only (or: ansible-playbook verify.yml)
set -euo pipefail
cd "$(dirname "$0")"

[ -f inventory/hosts.ini ] || { echo "Create inventory/hosts.ini (see hosts.example.ini)"; exit 1; }
[ -f vendor/ssg-rocky9-stig.yml ] || { echo "Missing vendor/ssg-rocky9-stig.yml: run ../scripts/vendor-ssg.sh first"; exit 1; }

SKIP=$(grep -Ev '^[[:space:]]*(#|$)' exemptions.txt | awk '{print $1}' | paste -sd, - || true)
args=(-e @vars/ssg_overrides.yml)
[ -n "$SKIP" ] && { echo "Skipping exempted rules: $SKIP"; args+=(--skip-tags "$SKIP"); }

mkdir -p reports
exec ansible-playbook "${args[@]}" site.yml "$@"
