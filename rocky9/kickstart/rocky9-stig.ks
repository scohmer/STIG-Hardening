#version=RHEL9
# =============================================================================
# Rocky Linux 9 - DISA STIG hardened server build (offline / air-gapped)
#
# Targets the DISA RHEL 9 STIG via the SCAP Security Guide "stig" profile,
# which ships on the Rocky 9 DVD (scap-security-guide in AppStream).
#
# Install source: the Rocky 9 DVD ISO (default) or an internal HTTP mirror.
# Nothing here reaches the internet.
#
# BEFORE USE, replace every value marked  >>> CHANGE <<<
#   - stigadmin password hash   (openssl passwd -6)
#   - GRUB password hash        (grub2-mkpasswd-pbkdf2)
#   - SSH public key for Ansible (RSA 3072+/ECDSA; ed25519 is NOT usable in FIPS mode)
#   - hostname / timezone / network
# The placeholder password for both is:  ChangeMe-Rocky9-STIG!
#
# Choices made for a first testable build (ask/override as needed):
#   - Server, no GUI (@^minimal-environment)
#   - FIPS mode ON (fips=1 must ALSO be on the installer boot line; build-iso.sh does this)
#   - root locked; admin via "stigadmin" in wheel with sudo password
#   - LVM layout sized for a >= 64 GiB disk (see %pre); wipes the first disk only
# =============================================================================

# ---- Installation source ----------------------------------------------------
# Default: the DVD this kickstart is embedded in (see build-iso.sh).
cdrom
# Alternative for PXE / network install from an internal mirror:
# url --url=http://repo.example.local/rocky/9/BaseOS/x86_64/os/
# repo --name=AppStream --baseurl=http://repo.example.local/rocky/9/AppStream/x86_64/os/

text
skipx
firstboot --disable
reboot --eject

# ---- Locale -------------------------------------------------------------------
lang en_US.UTF-8
keyboard --xlayouts='us'
timezone Etc/UTC --utc                                   # >>> CHANGE <<< if needed
# Time servers are set post-install by Ansible (internal NTP only).

# ---- Network ------------------------------------------------------------------
network --bootproto=dhcp --device=link --activate --onboot=on --noipv6 --hostname=rocky9-stig.localdomain   # >>> CHANGE <<<

# ---- Security -----------------------------------------------------------------
selinux --enforcing
firewall --enabled --service=ssh
services --enabled=auditd,chronyd,firewalld,rsyslog,sshd

# root is locked. Administrative access is through stigadmin + sudo (password required, per STIG).
rootpw --lock
# >>> CHANGE <<< password hash. Placeholder = ChangeMe-Rocky9-STIG!
user --name=stigadmin --groups=wheel --gecos="STIG Admin" --iscrypted --password=$6$StIgR9bUiLd$UOvkDAIeaOfi4wfHGDDXiFbtYXubHekdRTHMGTS7W9nvvHTmVFlk71nRdr1v22GOlpv6vshfvNN/5vuflvnsk1
# >>> CHANGE <<< Ansible control node public key (RSA 3072+ or ECDSA; not ed25519 under FIPS)
# sshkey --username=stigadmin "ssh-rsa AAAA...REPLACE... ansible@control"

# ---- Bootloader -----------------------------------------------------------------
# STIG kernel args: FIPS, audit before auditd, plus memory-hardening options from the RHEL 9 STIG.
# >>> CHANGE <<< GRUB password hash. Placeholder = ChangeMe-Rocky9-STIG!
bootloader --location=mbr --timeout=5 --append="fips=1 audit=1 audit_backlog_limit=8192 page_poison=1 vsyscall=none slub_debug=P pti=on init_on_free=1" --iscrypted --password=grub.pbkdf2.sha512.10000.C6DEA1975007C6E56FCB5395A43C7EFCD795839839D20E93773FADA593674824D8BA9C44FD58DB54AF4A0929BD7274E185B71BB2E974B5CE975F87E79CBB0951.7880751A2791A2158109DCD11C5DBC04911318B0300ED7999E3B5EAD0114C65F5EAEF6BAEA0A9517913CE1766029EB599609B06E9A7432AC291534F32D3D9405

# ---- Storage ------------------------------------------------------------------
# %pre picks the first fixed disk and writes the layout to /tmp/part-include.
%include /tmp/part-include

%pre --interpreter=/usr/bin/bash --log=/tmp/ks-pre.log
# Pick the first non-removable, non-ROM disk (sda, vda, nvme0n1, ...).
DISK=""
for d in $(lsblk -dnpo NAME,TYPE,RM | awk '$2=="disk" && $3=="0" {print $1}'); do
  DISK=$(basename "$d"); break
done
[ -z "$DISK" ] && { echo "No suitable disk found" >&2; exit 1; }
echo "Installing to /dev/$DISK"

# Sizes in MiB. GUESSES for a >= 64 GiB disk; adjust to your standard.
# STIG requires separate /home, /tmp, /var, /var/log, /var/log/audit, /var/tmp
# with nodev/nosuid/noexec where the STIG calls for them.
cat > /tmp/part-include <<EOF
ignoredisk --only-use=$DISK
zerombr
clearpart --all --initlabel --drives=$DISK
# Creates /boot/efi (UEFI) or biosboot (BIOS) as the platform needs.
reqpart
part /boot --fstype=xfs --size=1024 --ondisk=$DISK --fsoptions="nodev,nosuid"
part pv.01 --fstype=lvmpv --size=1 --grow --ondisk=$DISK
volgroup vg_root pv.01
logvol /               --vgname=vg_root --name=lv_root    --fstype=xfs --size=16384
logvol swap            --vgname=vg_root --name=lv_swap    --fstype=swap --size=4096
logvol /home           --vgname=vg_root --name=lv_home    --fstype=xfs --size=4096  --fsoptions="nodev,nosuid,noexec"
logvol /tmp            --vgname=vg_root --name=lv_tmp     --fstype=xfs --size=4096  --fsoptions="nodev,nosuid,noexec"
logvol /var            --vgname=vg_root --name=lv_var     --fstype=xfs --size=10240 --fsoptions="nodev"
logvol /var/log        --vgname=vg_root --name=lv_log     --fstype=xfs --size=6144  --fsoptions="nodev,nosuid,noexec"
logvol /var/log/audit  --vgname=vg_root --name=lv_audit   --fstype=xfs --size=8192  --fsoptions="nodev,nosuid,noexec"
logvol /var/tmp        --vgname=vg_root --name=lv_vartmp  --fstype=xfs --size=4096  --fsoptions="nodev,nosuid,noexec"
EOF
%end

# ---- Packages -----------------------------------------------------------------
# Everything below is on the Rocky 9 DVD (BaseOS + AppStream).
%packages
@^minimal-environment
aide
audit
audispd-plugins
chrony
crypto-policies-scripts
fapolicyd
firewalld
libpwquality
opensc
openscap-scanner
openssl-pkcs11
pcsc-lite
policycoreutils
policycoreutils-python-utils
python3
python3-libselinux
rng-tools
rsyslog
rsyslog-gnutls
s-nail
scap-security-guide
sudo
tmux
usbguard
# Packages the STIG says must not be present
-abrt*
-gssproxy
-iprutils
-nfs-utils
-quagga
-rsh-server
-sendmail
-telnet-server
-tftp-server
-tuned
-vsftpd
-ypserv
%end

# ---- Install-time SCAP remediation ------------------------------------------------
# Applies the SSG STIG profile during install (content comes from the DVD's
# scap-security-guide package). The Ansible playbook later re-applies and keeps it.
# GUESS: on some Rocky point releases the add-on cannot match the datastream to
# Rocky. If the installer stops at "Security Policy", comment this block out and
# rely on the Ansible stage instead.
%addon com_redhat_oscap
    content-type = scap-security-guide
    profile = xccdf_org.ssgproject.content_profile_stig
%end

# ---- Post-install -----------------------------------------------------------------
%post --interpreter=/usr/bin/bash --log=/root/ks-post.log
set -x

# 1. Disconnected: disable every repo that points at the internet.
for f in /etc/yum.repos.d/*.repo; do
  [ -e "$f" ] && sed -i 's/^enabled=1/enabled=0/' "$f"
done

# 2. Internal mirror (left disabled until Ansible's offline_repos role sets the real URL).
#    >>> CHANGE <<< baseurl if you want it live straight after install.
cat > /etc/yum.repos.d/local-rocky9.repo <<'EOF'
[local-baseos]
name=Local Rocky 9 BaseOS
baseurl=http://repo.example.local/rocky/9/BaseOS/x86_64/os/
enabled=0
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9

[local-appstream]
name=Local Rocky 9 AppStream
baseurl=http://repo.example.local/rocky/9/AppStream/x86_64/os/
enabled=0
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
EOF

# 3. Initialise AIDE so the first Ansible/OpenSCAP run has a baseline.
if command -v aide >/dev/null; then
  aide --init && mv -f /var/lib/aide/aide.db.new.gz /var/lib/aide/aide.db.gz
fi

# 4. FIPS: RHEL/Rocky 9 only builds a proper FIPS system when the INSTALLER booted
#    with fips=1 (build-iso.sh adds it). Log the crypto policy so a miss is visible.
update-crypto-policies --show > /root/ks-crypto-policy.txt 2>&1 || true

# 5. Record what built this host.
cat > /etc/stig-build-info <<EOF
build_kickstart=rocky9-stig.ks
build_date=$(date -u +%Y-%m-%dT%H:%M:%SZ)
ssg_version=$(rpm -q --qf '%{VERSION}-%{RELEASE}' scap-security-guide 2>/dev/null)
os_release=$(cat /etc/rocky-release 2>/dev/null)
EOF
chmod 0644 /etc/stig-build-info
%end
