#!/usr/bin/env bash
# DISCONNECTED SIDE. Unpack the bundle on the Ansible controller / build host
# (Rocky Linux 10) and make it usable with no internet.
#
#   sudo ./setup-controller.sh /media/usb/rocky10-stig-bundle-YYYYMMDD.tar /opt/stig
#
# Optional: SERVE_REPO=1 also publishes the package mirror over HTTP (httpd) at
# http://<this host>/rocky/10/ for kickstart installs and site_prereqs.
set -euo pipefail
TAR=${1:?usage: $0 <bundle.tar> <install dir>}
DEST=${2:?usage: $0 <bundle.tar> <install dir>}

sha256sum -c "$TAR.sha256"
mkdir -p "$DEST"
tar -C "$DEST" -xf "$TAR"
cd "$DEST/bundle"
sha256sum --quiet -c MANIFEST.sha256 && echo "bundle contents verified"

REPO="$DEST/bundle/repo/rocky/10"
rpm --import "$REPO/RPM-GPG-KEY-Rocky-10"
cat > /etc/yum.repos.d/stig-bundle.repo <<REPOEOF
[stig-baseos]
name=Rocky 10 BaseOS (STIG bundle)
baseurl=file://$REPO/BaseOS/\$basearch/os/
gpgcheck=1
gpgkey=file://$REPO/RPM-GPG-KEY-Rocky-10
[stig-appstream]
name=Rocky 10 AppStream (STIG bundle)
baseurl=file://$REPO/AppStream/\$basearch/os/
gpgcheck=1
gpgkey=file://$REPO/RPM-GPG-KEY-Rocky-10
REPOEOF

dnf -y --disablerepo='*' --enablerepo='stig-*' install \
    ansible-core openscap-scanner scap-security-guide lorax grub2-tools-minimal pykickstart

cd "$DEST/bundle/ansible"
ansible-galaxy collection install -r vendor/collections/requirements.yml -p ./collections --offline
ansible-galaxy role list -p vendor/roles
ansible-galaxy collection list -p ./collections

if [ "${SERVE_REPO:-0}" = "1" ]; then
  dnf -y --disablerepo='*' --enablerepo='stig-*' install httpd
  mkdir -p /var/www/html/rocky
  ln -sfn "$REPO" /var/www/html/rocky/10
  semanage fcontext -a -t httpd_sys_content_t "$DEST/bundle/repo(/.*)?" 2>/dev/null || true
  restorecon -R "$DEST/bundle/repo"
  systemctl enable --now httpd
  firewall-cmd --permanent --add-service=http && firewall-cmd --reload
  echo "Mirror served at http://$(hostname -f)/rocky/10/"
fi
echo "Done. Next: cd $DEST/bundle/ansible and follow README.md 'Apply'."
