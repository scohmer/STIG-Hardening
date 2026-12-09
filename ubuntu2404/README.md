# Ubuntu 24.04 LTS: DISA STIG hardened build (disconnected)

This folder builds an Ubuntu 24.04 LTS server that meets the **DISA Canonical Ubuntu 24.04 LTS STIG, Version 1** (written against the V1R6 rule IDs, `UBTU-24-*`). It works on a network with no internet access.

There are two stages:

1. **Install** with Subiquity **autoinstall**, Ubuntu's version of a kickstart file. It handles partitioning (LUKS optional), the admin user and the SSH key.
2. **Harden** with the Ansible role `ubuntu2404_stig`. It applies the STIG settings, and you can re-run it at any time.

You then **verify** with an OpenSCAP scan against the STIG profile.

> Status: this is a first testable version. It passes `ansible-playbook --syntax-check`, `ansible-lint` and `yamllint`. It has **not yet run on a real Ubuntu 24.04 system**. Items marked **GUESS** need checking against the STIG text or a test run.

---

## Layout

```
ubuntu2404/
├── README.md
├── autoinstall/
│   ├── user-data          autoinstall config (the "kickstart")
│   ├── meta-data          required NoCloud companion file
│   └── build-iso.sh       remasters the live-server ISO to boot straight into autoinstall
├── ansible/
│   ├── ansible.cfg        uses ./collections (vendored) and ./roles
│   ├── site.yml           playbook
│   ├── requirements.yml   collections to vendor (ansible.posix, community.general)
│   ├── .ansible-lint
│   ├── inventory/
│   │   ├── hosts.example.yml
│   │   └── group_vars/stig_ubuntu2404.yml   site settings (NTP, GRUB password, offload...)
│   └── roles/ubuntu2404_stig/
│       ├── defaults/main.yml   every setting, with STIG IDs
│       ├── tasks/              one file per area: accounts, ssh, audit, aide, ...
│       ├── templates/          sshd drop-in, audit rules, chrony.conf
│       ├── handlers/main.yml
│       └── files/              pam-auth-update profiles, dod-ca/ (drop DoD certs here)
└── scripts/
    ├── stage-offline.sh   run on a CONNECTED machine; builds bundle/
    └── scan.sh            OpenSCAP STIG scan on the target
```

## Kickstart and autoinstall

Ubuntu has no kickstart. Its installer (Subiquity) reads an **autoinstall** YAML file, delivered through cloud-init's NoCloud source. The concepts map closely:

| Kickstart (RHEL/Rocky) | Autoinstall (`user-data`) |
|---|---|
| `lang`, `keyboard`, `timezone` | `locale`, `keyboard`, `timezone` |
| `network` | `network` (netplan v2 syntax) |
| `url` / `repo` | `apt` (mirror, `fallback: offline-install`) |
| `rootpw`, `user` | `identity` (root stays locked) |
| `sshkey` | `ssh.authorized-keys` |
| `part`, `volgroup`, `logvol`, `--encrypted` | `storage.config` (curtin actions: `partition`, `dm_crypt`, `lvm_volgroup`, `lvm_partition`, `format`, `mount`) |
| `%packages` | `packages` |
| `%post` | `late-commands` (use `curtin in-target -- cmd` to run inside the new system) |
| `poweroff` / `reboot` | `shutdown` |
| `inst.ks=` on the kernel line | `autoinstall ds=nocloud;s=/cdrom/nocloud/` on the kernel line |

## Decisions and assumptions (change them if they don't fit)

| Choice | Default here | Where to change |
|---|---|---|
| Server or desktop | Server, no GUI. GNOME settings apply only if `gdm3` is installed | `tasks/gui.yml` |
| Firmware | UEFI, single disk (the largest), GPT | `user-data` storage |
| Disk | LVM, **no encryption** (boots unattended; LUKS is one uncommented line), 64 GB minimum. Separate `/home`, `/tmp`, `/var`, `/var/tmp`, `/var/log`, `/var/log/audit` | `user-data` storage |
| Ubuntu Pro / FIPS | **Off.** FIPS (UBTU-24-600030) needs Ubuntu Pro | `u24stig_enable_fips` |
| Packages at install time | None beyond the ISO. All STIG packages come from Ansible, so the install works from the ISO alone | `user-data` packages |
| Admin access | `sysadmin` user, SSH key login, sudo **with** password (STIG forbids NOPASSWD) | `user-data` identity, inventory |
| Account lockout | 3 failures in 15 min, locked until an admin runs `faillock --user NAME --reset` | `u24stig_faillock_*` |
| GRUB password | Skipped until you set a hash. Normal boot needs no password; editing entries does (**GUESS** at assessor intent) | `u24stig_grub_password_pbkdf2` |
| DoD-only CA trust | Off (it breaks TLS to non-DoD internal services) | `u24stig_dod_pki_only` |

---

## 1. Offline staging (on a connected machine)

Run this on an internet-connected **Ubuntu 24.04** machine with the same CPU architecture as the targets:

```bash
cd ubuntu2404/scripts
CAC_VERSION=0.1.79 ./stage-offline.sh      # check for a newer ComplianceAsCode release first
```

It creates `bundle/` and `bundle.tar.gz`:

| Path | Contents |
|---|---|
| `bundle/apt-repo/` | STIG packages and their dependencies, as a flat APT repo **signed** with a local GPG key. UBTU-24-300001 forbids `trusted=yes`, so the repo must be signed. |
| `bundle/collections/` | `ansible.posix` and `community.general` tarballs |
| `bundle/scap/` | `ssg-ubuntu2404-ds.xml` (SCAP data stream) and `ubuntu2404-playbook-stig.yml` (ComplianceAsCode's generated playbook, for cross-checking) |
| `bundle/wheels/` | `ansible-core` wheels, for a control node that can't get it from apt |
| `bundle/SHA256SUMS` | checksums to verify after transfer |

Also download these from cyber.mil by hand and carry them across:

- The **STIG** zip (`U_CAN_Ubuntu_24-04_LTS_V1R6_STIG.zip` or newer), which has the XCCDF for STIG Viewer checklists.
- The **DISA SCAP benchmark** (`U_CAN_Ubuntu_24-04_LTS_V1R?_STIG_SCAP_1-3_Benchmark.zip`), for use with SCC.
- The **DoD root and intermediate CA certificates**, if you will enable DoD-only trust. Put them in `ansible/roles/ubuntu2404_stig/files/dod-ca/` as PEM `.crt` files.

You will also need the **Ubuntu 24.04 live-server ISO** (`ubuntu-24.04.x-live-server-amd64.iso`).

**Better long-term option:** run a full mirror of `noble`, `noble-updates` and `noble-security` (apt-mirror, aptly or Landscape) on the disconnected side. Canonical's own signatures stay valid, and patching works normally. Point `apt.mirror-selection` in `user-data` at it, and leave `u24stig_apt_bundle_src` empty.

### On the disconnected side

```bash
tar xzf bundle.tar.gz && (cd bundle && sha256sum -c SHA256SUMS)

# Control node: install Ansible (from your mirror, or from the wheels)
sudo apt install ansible-core            # or: pip install --no-index --find-links bundle/wheels ansible-core

# Vendor the collections into ansible/collections (ansible.cfg points there)
cd ansible
ansible-galaxy collection install --offline -p ./collections ../bundle/collections/*.tar.gz
```

## 2. Build the install media

Edit `autoinstall/user-data` first. Every value marked **CHANGE-ME** must be replaced:

- **Password hash:** `mkpasswd -m sha-512 -R 100000` (from the `whois` package; SHA-512 with 100000 rounds matches UBTU-24-400220). The shipped hash is for the temporary password `ChangeMe-STIG-2404!`.
- **SSH key:** ECDSA P-384 or RSA 3072+. ed25519 is refused once FIPS is on.
- **LUKS passphrase** (only if you uncomment the `dm_crypt` line): it sits in clear text in `user-data`. Rotate it after install with `cryptsetup luksChangeKey`.
- **Mirror URI:** if the mirror is unreachable, the install continues from the ISO.

Then remaster the ISO:

```bash
sudo apt install xorriso
./autoinstall/build-iso.sh ubuntu-24.04.3-live-server-amd64.iso u2404-stig.iso
# add --with-ansible to copy ansible/, scripts/ and bundle/ onto the ISO (they land in /opt/stig)
```

Boot the VM or server from `u2404-stig.iso`. The install runs unattended and powers off.

There is an alternative that skips remastering. Build a second small ISO labelled `CIDATA` that holds `user-data` and `meta-data`:

```bash
xorriso -as mkisofs -V CIDATA -J -r -o seed.iso autoinstall/user-data autoinstall/meta-data
```

Attach it next to the stock ISO, and add `autoinstall` to the kernel line at the GRUB menu.

## 3. Apply the STIG with Ansible

```bash
cd ansible
cp inventory/hosts.example.yml inventory/hosts.yml       # set IPs and the SSH key
vi inventory/group_vars/stig_ubuntu2404.yml               # NTP, GRUB hash, offload targets
ansible-playbook site.yml -K --check --diff               # dry run
ansible-playbook site.yml -K                              # apply (-K asks for the sudo password)
ansible-playbook site.yml -K --tags ssh,audit             # one area at a time
```

Keep a console session open on the first run. The role does the following:

- Locks root, enables faillock and removes NOPASSWD.
- Turns on ufw. It allows SSH before enabling, but you still need console access if your SSH port is not 22.
- Makes the audit rules immutable (`-e 2`), so later changes to audit rules need a reboot.
- Builds the AIDE database last, which takes a few minutes.

It ends with a **report** of findings that need site data or a person, and it reboots when `u24stig_reboot: true` and a reboot is pending.

Each task name starts with the STIG IDs it covers, so `grep -r UBTU-24-200610 roles/` finds the code for a finding.

## 4. Verify with OpenSCAP

On the target (the role installs `openscap-scanner` from the noble archive):

```bash
sudo /opt/stig/scripts/scan.sh /opt/stig/bundle/scap/ssg-ubuntu2404-ds.xml
# results XML, ARF and HTML report land in /var/tmp/stig-scan/
```

- Profile: `xccdf_org.ssgproject.content_profile_stig` (ComplianceAsCode's mapping of the DISA STIG).
- For the authoritative result, also run DISA's own SCAP benchmark in SCC, and do the manual checks in STIG Viewer.
- `oscap` exiting with 2 means some rules failed. That is expected until the site-specific items below are done.

To cross-check the role, run ComplianceAsCode's generated playbook in check mode:

```bash
ansible-playbook -i inventory/hosts.yml bundle/scap/ubuntu2404-playbook-stig.yml --check -K
```

## What stays open after a default run

These need your data or your decision:

| STIG ID | Why | How to close |
|---|---|---|
| UBTU-24-600090 | Disk encryption is off by default | Uncomment the `dm_crypt` line in `user-data` and set the VG devices to `[crypt0]` |
| UBTU-24-600030 | FIPS needs Ubuntu Pro | Get Pro with an on-prem contracts server and a mirrored `fips-updates` repo, then set `u24stig_enable_fips: true` |
| UBTU-24-102000 | No GRUB password hash given | `grub-mkpasswd-pbkdf2`, then set `u24stig_grub_password_pbkdf2` (in a vault) |
| UBTU-24-100450, 900950 | No audit log server | Set `u24stig_audit_remote_server` and/or `u24stig_audit_offload_command` |
| UBTU-24-600160 | Placeholder NTP servers | Set `u24stig_ntp_servers` |
| UBTU-24-600060 | DoD-only trust is off | Add DoD certs to `files/dod-ca/`, then set `u24stig_dod_pki_only: true` |
| UBTU-24-100660, 400020, 400060, 400340-400380 | Smart card (PIV/CAC) and SSSD need your PKI and directory | Configure `pam_pkcs11.conf` and `sssd.conf` (packages are installed) |
| UBTU-24-200250, 600130, 700400 | Manual: emergency accounts, sudo membership, supported release | Review by hand |

## Ubuntu Pro and USG

Canonical's **Ubuntu Security Guide** (`usg fix disa_stig` / `usg audit disa_stig`) applies and audits this same STIG. It **requires an Ubuntu Pro subscription**, and installing it offline needs Pro's air-gapped setup (an on-prem contracts server plus mirrored Pro repos). FIPS has the same requirement.

This project does **not** depend on Pro. The Ansible role plus ComplianceAsCode content covers everything except FIPS. If you get Pro later, USG makes a good second opinion: run `usg audit disa_stig` and compare it with the OpenSCAP results.

## Known GUESSES to confirm on the first test

- **SSH key exchange list** (`u24stig_ssh_kex`): check it against the UBTU-24-100840 text.
- **Audit rule paths:** they use the real `/usr/bin` and `/usr/sbin` paths (24.04 has merged `/usr`). If a scanner greps for `/bin/...`, adjust `templates/stig.rules.j2`.
- **GRUB `--unrestricted`** on normal boot entries: this matches DISA's intent for single-user and maintenance mode, but confirm with your assessor.
- **The faillock pam-auth-update profiles** follow Ubuntu's documented pattern. Check `/etc/pam.d/common-auth` after the first run.
- **The curtin storage layout** (with or without `dm_crypt`) has not been test-installed yet.

## Sources

- DISA Canonical Ubuntu 24.04 LTS STIG (NIST NCP checklist 1274): https://ncp.nist.gov/checklist/1274
- ComplianceAsCode `stig` profile for ubuntu2404: https://complianceascode.github.io/content-pages/rendered-policies/ubuntu2404/stig_ubuntu2404.html
- Ubuntu autoinstall reference: https://canonical-subiquity.readthedocs-hosted.com/en/latest/reference/autoinstall-reference.html
- MITRE InSpec baseline (alternative scanner): https://github.com/mitre/canonical-ubuntu-24.04-lts-stig-baseline
