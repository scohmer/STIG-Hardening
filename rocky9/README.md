# Rocky Linux 9 — DISA STIG hardened build (disconnected)

Repeatable build of a Rocky Linux 9 server hardened to the **DISA Red Hat Enterprise Linux 9 STIG**
(V2R7 or later at the time of writing; the exact release is whatever your `scap-security-guide`
package carries — `vendor-ssg.sh` prints it). Everything runs without internet access.

Three stages, each usable on its own:

| Stage | What | Tool |
|---|---|---|
| 1. Build | Kickstart install from the Rocky 9 DVD with STIG partitioning, FIPS, and install-time SCAP remediation | `kickstart/` |
| 2. Apply | Ansible re-applies the STIG profile (and keeps it applied on existing hosts) | `ansible/` |
| 3. Verify | OpenSCAP scan against the STIG profile, HTML + ARF reports pulled back | `ansible/verify.yml` |

Remediation and verification both come from the **SCAP Security Guide (ComplianceAsCode)** content
that ships in Rocky 9 AppStream, so the Ansible playbook and the scanner always agree on rules.

```
rocky9/
├── kickstart/
│   ├── rocky9-stig.ks          kickstart (edit the >>> CHANGE <<< lines)
│   └── build-iso.sh            embeds the kickstart into the DVD ISO, adds fips=1
├── ansible/
│   ├── ansible.cfg             offline: local collections, sudo password, pipelining
│   ├── site.yml                prep -> SSG STIG playbook -> verify
│   ├── verify.yml              scan only
│   ├── run-stig.sh             wrapper: applies overrides + exemptions
│   ├── inventory/hosts.example.ini
│   ├── vars/ssg_overrides.yml  site values (NTP, log host, crypto policy, timeouts)
│   ├── exemptions.txt          STIG rules to skip (one tag per line)
│   ├── requirements.yml        collections to vendor (ansible.posix, community.general)
│   ├── collections/            vendored collections land here
│   ├── vendor/                 SSG STIG playbook + datastream land here
│   ├── reports/                scan results per host
│   └── roles/ offline_repos, site_baseline, stig_verify
└── scripts/
    ├── stage-online.sh         (connected side) download collections, optional repo mirror
    ├── install-offline.sh      (disconnected side) install collections from tarballs
    └── vendor-ssg.sh           (either side) extract SSG playbook + datastream from the RPM
```

> The project share may drop the execute bit on scripts. Run them as `bash script.sh`, or `chmod +x` after copying.

---

## 0. What you need on the disconnected side

- **Rocky 9 DVD ISO** (`Rocky-9.x-x86_64-dvd.iso`), checksum verified against Rocky's published `CHECKSUM`.
  It holds every package used here, including `scap-security-guide`, `openscap-scanner`, `lorax` (for
  `mkksiso`) and `ansible-core`.
- An **Ansible control node**: Rocky/RHEL 9 with `ansible-core` from the DVD/AppStream.
- **Ansible collections** `ansible.posix` and `community.general`, staged from a connected machine (step 1).
- Optional: an **internal HTTP mirror** of BaseOS + AppStream for patching after install.
- Optional: the **DISA STIG SCAP benchmark** zip (`U_RHEL_9_V2Rx_STIG_SCAP_1-3_Benchmark.zip`) from
  public.cyber.mil, if you also want DISA's own scan results for STIG Viewer.

## 1. Stage offline content (connected machine)

```bash
bash scripts/stage-online.sh            # collections + project bundle
bash scripts/stage-online.sh --mirror   # also reposync BaseOS/AppStream (~15+ GB)
```

Carry across the gap: `rocky9-stig-offline-<date>.tar.gz`, its `.sha256`, and the DVD ISO.
Verify `sha256sum -c` on the far side before use.

On the disconnected control node:

```bash
tar xzf rocky9-stig-offline-<date>.tar.gz
cd rocky9-stig-offline/rocky9-stig
bash scripts/install-offline.sh ../collections

# Vendor SSG content from the SAME RPM your hosts will get (from the DVD here):
sudo mount -o loop,ro Rocky-9.x-x86_64-dvd.iso /mnt/dvd
bash scripts/vendor-ssg.sh /mnt/dvd/AppStream/Packages/s/scap-security-guide-*.rpm
```

`vendor-ssg.sh` prints the SSG version, the STIG release inside it, every tunable `var_*` in the playbook,
and the collection modules it calls. Check those modules exist in `ansible/collections`.

## 2. Build hosts with the kickstart

1. Edit `kickstart/rocky9-stig.ks`, every line marked `>>> CHANGE <<<`:
   - `stigadmin` password hash: `openssl passwd -6`
   - GRUB password hash: `grub2-mkpasswd-pbkdf2`
   - `sshkey` for the Ansible control node. **Use RSA 3072+ or ECDSA. ed25519 is not allowed under FIPS.**
   - hostname, timezone, network
   - Placeholder password for both accounts is `ChangeMe-Rocky9-STIG!` (lab only).
2. Build the ISO (on any Rocky 9 box with `lorax`):
   ```bash
   bash kickstart/build-iso.sh Rocky-9.x-x86_64-dvd.iso rocky9-stig.iso
   ```
   This validates the kickstart, embeds it, and puts `fips=1` on the **installer** boot line.
   FIPS on RHEL/Rocky 9 must be on from install time; enabling it later is not a supported FIPS build.
3. Boot the target from `rocky9-stig.iso`. The install is unattended and **wipes the first fixed disk**.

What the kickstart sets up:

- Server, no GUI (`@^minimal-environment`), SELinux enforcing, firewalld (ssh only)
- LVM layout for a ≥ 64 GiB disk, separate STIG mounts with `nodev/nosuid/noexec`:

  | Mount | Size | Options |
  |---|---|---|
  | /boot | 1 GiB | nodev,nosuid |
  | / | 16 GiB | |
  | swap | 4 GiB | |
  | /home | 4 GiB | nodev,nosuid,noexec |
  | /tmp | 4 GiB | nodev,nosuid,noexec |
  | /var | 10 GiB | nodev |
  | /var/log | 6 GiB | nodev,nosuid,noexec |
  | /var/log/audit | 8 GiB | nodev,nosuid,noexec |
  | /var/tmp | 4 GiB | nodev,nosuid,noexec |

  Remaining space stays free in `vg_root` for growth.
- STIG kernel args, GRUB password, root locked, `stigadmin` in wheel
- STIG-required packages (aide, audit, fapolicyd, usbguard, opensc, rsyslog-gnutls, …) and prohibited ones removed
- OSCAP Anaconda add-on applies the STIG profile at install time
- All internet repos disabled; a `local-rocky9.repo` stub written (disabled until Ansible sets the URL)
- AIDE database initialised; `/etc/stig-build-info` records build date and SSG version

PXE/network install instead of the ISO: swap `cdrom` for the commented `url`/`repo` lines.

## 3. Apply the STIG with Ansible

```bash
cd ansible
cp inventory/hosts.example.ini inventory/hosts.ini     # edit hosts
vi vars/ssg_overrides.yml                              # NTP servers, log host, etc.
vi roles/offline_repos/defaults/main.yml               # mirror URL, or offline_repos_mode: dvd
vi exemptions.txt                                      # rules to skip, if any

./run-stig.sh                       # prompts for the sudo password
./run-stig.sh -l r9-stig-01.example.local --skip-tags verify
./run-stig.sh --check               # dry run (SSG playbooks support check mode for most tasks)
```

`site.yml` runs:

1. **offline_repos** – disables internet repos, points dnf at the mirror or loop-mounted DVD
2. **site_baseline** – installs/removes packages per STIG, enables core services, warns if FIPS is off,
   compares the host's SSG version with the vendored one
3. **SSG STIG playbook** (`vendor/ssg-rocky9-stig.yml`) – the full STIG remediation, tagged per rule and
   per STIG ID (`RHEL-09-xxxxxx`)
4. **stig_verify** – the scan in step 4

Why `run-stig.sh`: the SSG playbook sets its defaults as play vars, which override `group_vars`. Site
values have to go in as extra vars (`-e @vars/ssg_overrides.yml`), and exemptions as `--skip-tags`.
The script does both.

Works on hosts not built from this kickstart too (any Rocky 9 minimal with python3 and a sudo user), but
partition findings will stay open: the STIG mounts can only really be created at install time.

## 4. Verify

```bash
cd ansible
ansible-playbook verify.yml          # or ./run-stig.sh --tags verify
```

Per host, in `ansible/reports/<host>/`:
- `<host>-<time>-report.html` – human-readable OpenSCAP report
- `<host>-<time>-arf.xml` – full ARF results (import into tooling, or `oscap xccdf generate report`)
- pass / fail / notapplicable counts printed at the end of the run

Equivalent by hand on a host:

```bash
sudo oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  --results-arf /tmp/arf.xml --report /tmp/report.html \
  /usr/share/xml/scap/ssg/content/ssg-rhel9-ds.xml   # or ssg-rl9-ds.xml on Rocky builds
```

**DISA benchmark (optional):** set `stig_verify_disa_benchmark` to the extracted DISA SCAP XML on the
control node. Results land beside the SSG reports for STIG Viewer. DISA's content checks for RHEL by CPE,
so on Rocky many rules may show `notapplicable`; treat the SSG scan as the authoritative one for Rocky
and use STIG Viewer for the manual checks.

A first scan will not be 100%. Expect open items that need site input or are manual by nature:
smart card/PKI auth, off-host log forwarding target, AIDE notification, banner text approval,
and anything you listed in `exemptions.txt`.

## Known risks to watch in the first live test

- **sudo needs a password** after hardening (STIG removes NOPASSWD); `become_ask_pass` is on.
- **fapolicyd** deny-by-default can block untrusted scripts. Pipelining is on so Ansible modules are not
  run from files in `~/.ansible/tmp`; if a run starts failing after the first apply, check
  `journalctl -u fapolicyd` / `fapolicyd-cli --list`.
- **usbguard** can block USB keyboards on physical consoles if devices change after the policy is generated.
- **SSH** after hardening: FIPS ciphers/MACs only, no root login, idle timeout; ed25519 keys rejected under FIPS.
- **Account lockout** (faillock) after 3 bad attempts in 15 minutes: keep a console path for the lab.
- **OSCAP add-on on Rocky (guess):** if the installer stops at "Security Policy" because it cannot match
  the datastream, comment out the `%addon com_redhat_oscap` block; the Ansible stage covers the same rules.
- **Datastream / playbook names (guess):** Rocky's `scap-security-guide` may ship `rl9` or `rhel9` file names.
  `vendor-ssg.sh` and `stig_verify` try both. If every rule scans as `notapplicable`, the content does not
  recognise the OS: confirm with `oscap info` on the datastream and tell the project.
- **Collection versions (guess):** pinned for ansible-core 2.14 (Rocky 9 AppStream). Raise if yours is newer.

## Choices made for this first build (change as needed)

| Choice | Default here | Where |
|---|---|---|
| FIPS | on | `kickstart/rocky9-stig.ks`, `build-iso.sh`, `vars/ssg_overrides.yml` |
| GUI | none (server) | `%packages` |
| Partition sizes | table above, ≥ 64 GiB disk | `%pre` in the kickstart |
| Root | locked, admin via `stigadmin` + sudo | kickstart |
| Exemptions | none | `ansible/exemptions.txt` |
| Package source after install | internal HTTP mirror | `roles/offline_repos/defaults/main.yml` |
