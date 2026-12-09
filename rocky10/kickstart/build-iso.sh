#!/usr/bin/env bash
# Render rocky10-stig.ks from build.env and embed it in the Rocky 10 DVD ISO,
# adding fips=1 to every boot entry. Runs fully offline on a Rocky/RHEL 9 or 10
# host with: lorax (mkksiso), grub2-tools-minimal, openssl, python3, pykickstart.
#
#   ./build-iso.sh [build.env]
set -euo pipefail
ENV_FILE=${1:-$(dirname "$0")/build.env}
[ -f "$ENV_FILE" ] || { echo "missing $ENV_FILE (copy build.env.example)"; exit 1; }
ENV_FILE=$(realpath "$ENV_FILE")
cd "$(dirname "$0")"
set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

need() { command -v "$1" >/dev/null || { echo "missing tool: $1 ($2)"; exit 1; }; }
need mkksiso "dnf install lorax"
need grub2-mkpasswd-pbkdf2 "dnf install grub2-tools-minimal"
need openssl "dnf install openssl"
need python3 "dnf install python3"

for v in ISO_IN ISO_OUT HOSTNAME TIMEZONE NTP_SERVER SVC_USER SVC_SSH_PUBKEY_FILE \
         ROOT_PW SVC_PW GRUB_PW BUILD_VERSION; do
  [ -n "${!v:-}" ] || { echo "set $v in $ENV_FILE or the environment"; exit 1; }
done
[ -f "$ISO_IN" ] || { echo "ISO_IN not found: $ISO_IN"; exit 1; }
[ -f "$SVC_SSH_PUBKEY_FILE" ] || { echo "public key not found: $SVC_SSH_PUBKEY_FILE"; exit 1; }
if [ -n "${LUKS_PASSPHRASE:-}" ] && ! [[ "$LUKS_PASSPHRASE" =~ ^[A-Za-z0-9._+=@%,:-]{15,}$ ]]; then
  echo "LUKS_PASSPHRASE must be 15+ chars of A-Z a-z 0-9 . _ - + = @ % , :"; exit 1
fi
if grep -q ssh-ed25519 "$SVC_SSH_PUBKEY_FILE"; then
  echo "WARNING: ed25519 keys may be refused by sshd in FIPS mode; prefer ecdsa-sha2-nistp384 or rsa-3072+."
fi

ROOT_PW_HASH=$(openssl passwd -6 -stdin <<<"$ROOT_PW")
SVC_PW_HASH=$(openssl passwd -6 -stdin <<<"$SVC_PW")
GRUB_PW_HASH=$(printf '%s\n%s\n' "$GRUB_PW" "$GRUB_PW" | grub2-mkpasswd-pbkdf2 2>/dev/null \
               | awk '/grub.pbkdf2/{print $NF}')
[ -n "$GRUB_PW_HASH" ] || { echo "grub2-mkpasswd-pbkdf2 failed"; exit 1; }
SVC_SSH_PUBKEY=$(head -n1 "$SVC_SSH_PUBKEY_FILE")
export ROOT_PW_HASH SVC_PW_HASH GRUB_PW_HASH SVC_SSH_PUBKEY
CMDLINE="fips=1"
if [ -n "${LUKS_PASSPHRASE:-}" ]; then
  CMDLINE="$CMDLINE stig.luks=1"
  echo "Disk encryption ON (LUKS2)."
else
  LUKS_PASSPHRASE=unused
  echo "Disk encryption OFF (site default; STIG V-280935 is a documented exception)."
fi
export LUKS_PASSPHRASE
export REPO_BASEURL=${REPO_BASEURL:-}

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
OUT_KS="$WORK/ks.cfg"
python3 -I - rocky10-stig.ks "$OUT_KS" <<'PY'
import os, re, sys
src, dst = sys.argv[1], sys.argv[2]
text = open(src).read()
keys = ["HOSTNAME","TIMEZONE","NTP_SERVER","REPO_BASEURL","SVC_USER","SVC_SSH_PUBKEY",
        "ROOT_PW_HASH","SVC_PW_HASH","GRUB_PW_HASH","LUKS_PASSPHRASE","BUILD_VERSION"]
for k in keys:
    text = text.replace(f"@@{k}@@", os.environ.get(k, ""))
left = sorted(set(re.findall(r"@@[A-Z_]+@@", text)))
if left:
    sys.exit(f"unfilled placeholders: {left}")
open(dst, "w").write(text)
os.chmod(dst, 0o600)
PY

if command -v ksvalidator >/dev/null; then
  ksvalidator -v RHEL10 "$OUT_KS" 2>/dev/null || ksvalidator "$OUT_KS"
else
  echo "NOTE: ksvalidator (pykickstart) not installed; skipping kickstart syntax check."
fi

rm -f "$ISO_OUT"
mkksiso --ks "$OUT_KS" -c "$CMDLINE" "$ISO_IN" "$ISO_OUT"
sha256sum "$ISO_OUT" | tee "$ISO_OUT.sha256"
echo "Built $ISO_OUT  (kickstart embedded, boot args: $CMDLINE)"
[[ "$CMDLINE" == *stig.luks=1* ]] && echo "This ISO contains the LUKS passphrase in clear text: handle it as a secret."
exit 0
