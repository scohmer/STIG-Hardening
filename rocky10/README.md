# Rocky Linux 10 — DISA STIG hardened build

Repeatable, fully offline build of a DISA STIG hardened Rocky Linux 10 server:
a kickstart for install-time controls, then an Ansible playbook for the rest,
then an OpenSCAP scan to prove it.

## Which STIG

DISA **has** published a STIG for RHEL 10. The current release is **V1R3
(17 Sep 2026)**: 435 rules, 31 CAT I, 399 CAT II, 5 CAT III
([stigviewer](https://www.stigviewer.com/stigs/red_hat_enterprise_linux_10)).
Rocky 10 is a RHEL 10 rebuild, so this build uses that STIG directly.

Automation comes from ComplianceAsCode (the upstream of Red Hat's
`scap-security-guide`), pinned to **0.1.83**. That release's
`RedHatOfficial.rhel10_stig` Ansible role and its `stig` profile both target
V1R3. Keeping the role and the scan content on the same release means the fix
and the check agree.

## Layout

```
rocky10/
├── README.md                  this file
├── kickstart/
│   ├── rocky10-stig.ks        kickstart template (placeholders @@...@@)
│   ├── build.env.example      site values + secrets for the build (copy to build.env)
│   └── build-iso.sh           renders the kickstart and embeds it in the DVD ISO with fips=1
├── ansible/
│   ├── ansible.cfg
│   ├── requirements.yml       pinned role + collections (vendored for offline use)
│   ├── site.yml               harden: site_prereqs → RedHatOfficial.rhel10_stig → site_post
│   ├── scan.yml               OpenSCAP scan, reports fetched to ansible/reports/<host>/
│   ├── inventory/
│   │   ├── hosts.example.ini
│   │   └── group_vars/rocky10_stig/
│   │       ├── main.yml       site settings (NTP, syslog, repo, GRUB user, ...)
│   │       ├── exceptions.yml findings you choose not to remediate, with reasons
│   │       └── vault.yml.example
│   ├── roles/site_prereqs/    offline repos, FIPS gate, packages, fapolicyd allowance for Ansible
│   ├── roles/site_post/       GRUB superuser rename, optional TPM2 LUKS unlock, AIDE baseline, reboot
│   ├── vendor/                filled by stage-connected.sh (role + collection tarballs)
│   ├── collections/           filled by setup-controller.sh
│   └── files/scap/            ssg-rocky10-ds.xml (made by scap/make-rocky-ds.sh)
├── scap/make-rocky-ds.sh      adapts the upstream RHEL 10 datastream so it recognises Rocky
└── offline/
    ├── stage-connected.sh     CONNECTED side: mirror repos, ISO, role, collections, SCAP → one tarball
    └── setup-controller.sh    DISCONNECTED side: verify, unpack, local repo, install tooling
```

## Defaults I chose (tell me to change any of them)

| Choice | Default | Why / where to change |
|---|---|---|
| Profile | `stig` (server, no GUI) | STIG V-280950 says gdm must not be installed. A GUI build means `stig_gui` and an exception. |
| FIPS | **On, enforced** | Rocky/RHEL 10 can only enter FIPS mode at install time (`fips-mode-setup` is gone). `build-iso.sh` adds `fips=1`; `%pre` refuses to install without it; `site_prereqs` refuses to harden a non-FIPS host. |
| Disk encryption | **Off** (your decision) | STIG V-280935 stays open as a documented exception (see `exceptions.yml`). Setting `LUKS_PASSPHRASE` in `build.env` turns LUKS2 back on, and `site_luks_tpm2_unlock: true` then binds it to the TPM2. |
| Partitions | GUESS: 64 GiB minimum disk | `/` 12G, `/home` 4G, `/tmp` 4G, `/var` 12G, `/var/log` 6G, `/var/log/audit` 8G, `/var/tmp` 4G, swap 4G; the rest stays free in `vg_root` for `lvextend -r`. Edit in `%pre` of the kickstart. |
| Accounts | locked-down root (password for rescue only), `ansible-svc` in wheel | The STIG removes NOPASSWD sudo, so Ansible uses a become password from vault. |
| GRUB | password at install, superuser renamed to `bootadmin` | V-281166 / V-281167. |
| Exemptions | none | `exceptions.yml` lists the common candidates, commented out. |

## 1. Stage the bundle (connected side)

On an internet-connected Rocky 10 host with the same CPU architecture:

```bash
./offline/stage-connected.sh /srv/stage
```

This mirrors BaseOS and AppStream (newest packages only), downloads and checks
the DVD ISO, vendors the role and collections pinned in `requirements.yml`,
downloads SSG 0.1.83 and builds `ansible/files/scap/ssg-rocky10-ds.xml`, then
writes one tarball plus SHA-256 sums. Carry the `.tar` and `.tar.sha256`
across the air gap through your normal media transfer process.

Note: Rocky 10 on x86 needs an **x86-64-v3** CPU (Haswell or newer). For VMs,
pass the host CPU model through or the installer will not start.

## 2. Set up the controller (disconnected side)

On a Rocky 10 controller/build host inside the closed network:

```bash
sudo SERVE_REPO=1 ./offline/setup-controller.sh /media/rocky10-stig-bundle-YYYYMMDD.tar /opt/stig
```

It verifies both checksums, adds the bundle as a local `dnf` repo, installs
`ansible-core`, `openscap-scanner`, `lorax`, `pykickstart` and friends from it,
installs the vendored collections, and (with `SERVE_REPO=1`) serves the mirror
at `http://<controller>/rocky/10/` for installs and for `site_prereqs`.

## 3. Build the install ISO

```bash
cd /opt/stig/bundle/kickstart
cp build.env.example build.env     # fill in; keep out of version control
./build-iso.sh build.env
```

The ISO boots straight into an unattended FIPS install. Optional boot-line
switches: `stig.disk=sdb`, `stig.allow_nonfips=1` (lab only). If you build
with a LUKS passphrase, the ISO holds it in clear text, so treat it as a secret.

## 4. Install

Boot the target from the ISO (USB, virtual media or VM CD). When it reboots,
check: `cat /proc/sys/crypto/fips_enabled` → `1`, `cat /etc/stig-build`, and
`ssh ansible-svc@<host>` with the key you gave `build.env`.

## 5. Apply the STIG

```bash
cd /opt/stig/bundle/ansible
cp inventory/hosts.example.ini inventory/hosts.ini       # add hosts
cp inventory/group_vars/rocky10_stig/vault.yml.example inventory/group_vars/rocky10_stig/vault.yml
ansible-vault encrypt inventory/group_vars/rocky10_stig/vault.yml
# edit main.yml: NTP, syslog host, mail alias, repo URL (lines marked GUESS)
ansible-playbook site.yml --ask-vault-pass
```

A full run takes a while (the role has about 2,000 tasks, then the AIDE
baseline and a reboot). To re-apply one STIG item: `--tags DISA-STIG-RHEL-10-200630`.

## 6. Verify

```bash
ansible-playbook scan.yml --ask-vault-pass
```

Reports land in `ansible/reports/<host>/`: an HTML report, the ARF results,
and a `stigviewer-*.xml` you can import into DISA STIG Viewer to build the
checklist (CKL/CKLB).

`-e scan_content=packaged` scans with the `scap-security-guide` RPM from the
Rocky repos instead; it may be an older release than the role, so expect a few
mismatches.

### Why the datastream needs adapting

The upstream RHEL 10 content decides "is this RHEL 10?" by looking for an RPM
named `redhat-release`. Rocky has `rocky-release`, so an unmodified scan marks
nearly everything `notapplicable`. `scap/make-rocky-ds.sh` changes only that
one platform check (two identical copies in the file) and nothing else. I
tested the patch against the 0.1.83 release; validate on the controller with
`oscap ds sds-validate`.

## Findings to expect on Rocky (not fixable by this build)

- **V-280935, data-at-rest encryption**: open by site decision (no LUKS).

- **`installed_OS_is_vendor_supported`** (CAT I in the RHEL STIGs): the check
  only accepts vendors on its list, and Rocky is not on it. Plan to document
  this with your ISSM/AO; it is the main cost of using a rebuild instead of RHEL.
- **`ensure_redhat_gpgkey_installed`**: the role skips it on non-RHEL hosts and
  the scan will flag it. `site_prereqs` installs and trusts the Rocky key instead.
- **`security_patches_up_to_date`**: needs a vendor errata feed. Offline it will
  be `notchecked` or fail. Patch level depends on how fresh your mirror is.
- **Remote logging over TLS (`rsyslog_omfwd_tls`)**: needs a log server, CA and
  certificates. Set `rsyslog_remote_loghost_address` and supply certs, or exempt.

## Known sharp edges

- **fapolicyd deny-by-default** can block Ansible module files. `ansible.cfg`
  turns on SSH pipelining and `site_prereqs` adds one narrow rule for the
  service account's `~/.ansible/tmp/`. Verify on the first live host.
- **Ed25519 SSH keys** may be refused in FIPS mode. Use ECDSA P-384 or RSA 3072+.
- **Service account expiry**: the STIG sets a 60-day password max age and
  disables accounts 35 days after expiry. Rotate `ansible-svc`'s password with
  the vault, or a later run will fail at sudo.
- **USBGuard** builds its allow-list from devices plugged in during the run.
  Plug in anything a physical host needs first.

## Things still marked GUESS

Partition sizes and 64 GiB minimum; NTP, syslog and mirror hostnames in
`build.env.example` and `group_vars/.../main.yml`; GRUB superuser name;
collection version ranges in `requirements.yml` (pinned exactly once staged).

## Sources

- [DISA RHEL 10 STIG V1R3 (stigviewer)](https://www.stigviewer.com/stigs/red_hat_enterprise_linux_10)
- [Red Hat: RHEL 10 STIG automation matches DISA STIG](https://www.redhat.com/en/blog/red-hat-enterprise-linux-10-stig-automation-now-matches-disa-stig-v1r2)
- [RHEL 10: switching to FIPS mode (install time only)](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/security_hardening/switching-rhel-to-fips-mode)
- [RedHatOfficial/ansible-role-rhel10-stig](https://github.com/RedHatOfficial/ansible-role-rhel10-stig) (tag 0.1.83, V1R3)
- [ComplianceAsCode/content releases](https://github.com/ComplianceAsCode/content/releases)
