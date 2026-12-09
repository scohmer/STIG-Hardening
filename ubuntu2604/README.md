# Ubuntu 26.04 LTS STIG baseline (disconnected build)

Repeatable build of a DISA STIG hardened Ubuntu 26.04 LTS server for an
air-gapped site: an unattended install (autoinstall) followed by an Ansible role.

> **There is no DISA STIG for Ubuntu 26.04 yet** (checked 2026-12-09: DISA lists
> STIGs only through Ubuntu 24.04, and ComplianceAsCode's `ubuntu2604` product has
> only draft CIS profiles). This baseline applies the **Canonical Ubuntu 24.04 LTS
> STIG V1R6** to 26.04. Control IDs are `UBTU-24-xxxxxx`. Scan results are a
> readiness indicator, not an authoritative STIG assessment. Swap in the 26.04
> STIG when DISA publishes it.

## Layout

```
ubuntu2604/
├── autoinstall/
│   ├── autoinstall.yaml        # the "kickstart": unattended install, LVM, no LUKS (default)
│   ├── autoinstall-luks.yaml   # same, with LUKS2 on the LVM PV
│   ├── meta-data               # only needed for NoCloud/PXE delivery
│   └── build-iso.sh            # embeds autoinstall + payload into the stock ISO (xorriso, offline)
├── ansible/
│   ├── site.yml                # apply the baseline
│   ├── scan.yml                # OpenSCAP scan + fetch reports
│   ├── ansible.cfg
│   ├── requirements.yml        # empty: role uses ansible.builtin only
│   ├── inventory/hosts.example.ini
│   ├── group_vars/ubuntu2604.yml   # site settings (mirror, NTP, sudoers...)
│   ├── roles/stig_ubuntu2604/  # the role; defaults/main.yml documents every knob
│   └── scripts/
│       ├── stage-offline.sh    # CONNECTED side: download .deb bundle
│       ├── make-payload.sh     # assemble the /stig payload for the ISO
│       └── apply-local.sh      # run on the new host from /opt/stig, no controller needed
├── scap/
│   ├── build-scap-content.sh   # CONNECTED side: build ssg-ubuntu2604-ds.xml with a local STIG profile
│   └── stig-ubuntu2604-local.profile
└── offline/                    # filled by stage-offline.sh (debs/, SHA256SUMS)
```

## Kickstart vs autoinstall

Ubuntu has no kickstart. Its equivalent is **autoinstall**, a YAML file read by
the Subiquity installer.

| Kickstart (Rocky) | Autoinstall (Ubuntu) |
|---|---|
| `inst.ks=` boot arg | `autoinstall` boot arg + `/autoinstall.yaml` on the ISO (or NoCloud `ds=`) |
| `part` / `logvol` | `storage: config:` (curtin actions) |
| `rootpw` / `user` | `identity:` |
| `%packages` | `packages:` |
| `%post` | `late-commands:` (`curtin in-target -- ...` runs inside the new system) |
| `repo --baseurl` | `apt: mirror-selection:` |
| `network` | `network:` (netplan v2) |

## Design choices (and why)

| Choice | Default | Notes |
|---|---|---|
| Disk encryption | **Off** | Site exception, matching the Rocky 10 and Ubuntu 24.04 builds. UBTU-24-600090 is reported as an exception. `autoinstall-luks.yaml` is there if that changes. |
| FIPS (UBTU-24-600030, CAT I) | **Off** | No Ubuntu Pro (decided 2026-12-09). Open finding. |
| sudo | **classic sudo (`sudo.ws`)** | 26.04 defaults to sudo-rs. Classic sudo honours `Defaults logfile=` (UBTU-24-500010) and matches what the 24.04 checks expect. Set `stig_sudo_provider: sudo-rs` to keep the default. |
| coreutils | **GNU** | 26.04 defaults to Rust uutils, which has open CVEs and LP #2138215 (`mkdir -p` can create looser permissions). Swapped with `coreutils-from-gnu`. Skipped if `build-essential` is installed. Set `stig_coreutils_provider: distro` to keep uutils. |
| Partitioning | separate `/home /tmp /var /var/tmp /var/log /var/log/audit` | 10 GiB audit volume for UBTU-24-900920. Minimum disk 64 GiB. UEFI. |
| Kernel | GA `linux-generic` | 26.04 otherwise picks HWE/OEM kernels by hardware. |
| Package source | local apt mirror | Or an offline `.deb` bundle (`stig_pkg_source: bundle`). |

## What changed between 24.04 and 26.04 that matters here

* **sudo-rs** is `/usr/bin/sudo` (via the `sudo` alternative). It ignores some
  `Defaults`, including `logfile`. The role switches to classic sudo by default and
  audits both `/usr/bin/sudo` and the real binary.
* **Rust coreutils** (`/usr/lib/cargo/bin/coreutils/*`). Audit rules for coreutils
  commands such as `chcon` cover both the `/usr/bin` path and the real file.
* **`/etc/sysctl.conf` is no longer read** by systemd-sysctl. Settings go in
  `/etc/sysctl.d/99-stig.conf`.
* **chrony** is the default and ships NTS pools in `/etc/chrony/sources.d`. These
  are disabled (unreachable offline) and replaced by `stig_ntp_servers`.
* **OpenSSH 10.2** prefers post-quantum `mlkem768x25519-sha256`. It is not on the
  STIG list, so the KEX list is pinned to the STIG values.
* **Login records** move toward wtmpdb/lastlog2 (Y2038). Audit watches are written
  only for the login files that exist on the host.
* **`fchmodat2`** (Linux 6.6+) is audited alongside chmod/fchmod/fchmodat when the
  kernel knows it. The 24.04 STIG doesn't name it.
* **SSSD** runs as the `sssd` user and the implicit `files` provider is gone, so
  sssd needs a real domain before it can be enabled.
* **netplan**: at least one interface must be `optional: false`, or cloud-init can
  race networking.
* **cgroup v1 is gone** (systemd 259). This does not affect the baseline.
* **Autoinstall** gains `apt: fallback: offline-install`, which installs from the
  ISO pool when the mirror can't be reached.

## 1. Stage on the connected side

On an internet-connected staging host with podman or docker:

```bash
cd ubuntu2604/ansible/scripts
./stage-offline.sh                 # .deb bundle -> ../../offline/debs (+ SHA256SUMS)
cd ../../scap
./build-scap-content.sh v0.1.XX    # pin a ComplianceAsCode tag -> ssg-ubuntu2604-ds.xml
```

Also download and carry across:

* `ubuntu-26.04.1-live-server-amd64.iso` and its `SHA256SUMS`/`.gpg` from releases.ubuntu.com
* A local mirror of `resolute`, `resolute-updates`, `resolute-security` (main,
  restricted, universe), made with apt-mirror, aptly or Landscape. The mirror keeps
  Canonical's signatures, so `AllowUnauthenticated` stays off. This is the
  recommended source. The `.deb` bundle is the fallback.
* The DISA **Canonical Ubuntu 24.04 LTS STIG V1R6** zip and SCAP benchmark from
  cyber.mil, for STIG Viewer checklists.
* Python packages are not needed: the controller needs only `ansible-core >= 2.16`.
  The bundle includes `ansible-core` for the target, for `apply-local.sh`.

Review `offline/SHA256SUMS`, then move everything across on approved media.

## 2. Build the install ISO (disconnected side)

1. Edit `autoinstall/autoinstall.yaml`. Every value marked `CHANGEME` needs a
   site value: mirror URL, hostname, admin user, password hash
   (`openssl passwd -6`), and SSH key. The sample password is
   `ChangeMe-Stig2604!`.
2. Optionally build the payload so the new host carries its own playbook:
   `ansible/scripts/make-payload.sh`.
3. Build:

```bash
cd autoinstall
./build-iso.sh -i ubuntu-26.04.1-live-server-amd64.iso -o ubuntu2604-stig.iso \
               -a autoinstall.yaml -p ../offline/stig-payload
```

Booting the ISO selects the "UNATTENDED, WIPES THE LARGEST DISK" entry after 5
seconds. It installs, then reboots.

**PXE / HTTP instead of ISO:** serve `autoinstall.yaml` as `user-data` with
`meta-data` and boot with `autoinstall ds=nocloud-net;s=http://server/path/`.

**BIOS boot:** the storage layout is UEFI (ESP). For legacy BIOS, replace the
ESP partition with `{type: partition, id: part-bios, device: disk0, number: 1, size: 1M, flag: bios_grub}`,
drop its format and mount entries, and set `grub_device: true` on `disk0`.

## 3. Apply the baseline

From a controller:

```bash
cd ansible
cp inventory/hosts.example.ini inventory/hosts.ini     # edit
vi group_vars/ubuntu2604.yml                           # mirror, NTP, sudo users
ansible-playbook site.yml --check --diff               # dry run
ansible-playbook site.yml                              # apply
sudo reboot                                            # audit=1, -e 2, GRUB
```

Or, with no controller, on the new host: `sudo /opt/stig/apply-local.sh`.

Useful options: `--tags ssh,audit`, `--skip-tags aide` (AIDE init takes several
minutes), `-e stig_pkg_source=bundle`.

**Before production, set these:**

* `stig_grub_password_pbkdf2` (from `grub-mkpasswd-pbkdf2`, kept in ansible-vault). UBTU-24-102000 is CAT I.
* `stig_ntp_servers`, `stig_audit_remote_server` or `stig_audit_offload_cron`, and `stig_rsyslog_remote`.
* Smart card / PIV: `stig_smartcard_enable: true`, `stig_dod_ca_bundle_src`, and an sssd domain.
* `stig_sshd_password_authentication: "no"` once keys or PIV work.

The role finishes by printing the controls it could not close, and writes them to
`/root/stig-open-findings.txt`.

## 4. Verify

```bash
ansible-playbook scan.yml -e scap_datastream=../scap/ssg-ubuntu2604-ds.xml
# reports/<host>-<time>-report.html and -arf.xml
```

`scan.yml` uses `xccdf_org.ssgproject.content_profile_stig`, the local profile that
`build-scap-content.sh` adds. Use `-e scap_profile=xccdf_org.ssgproject.content_profile_cis_level1_server`
for ComplianceAsCode's draft CIS profile.

The DISA 24.04 SCAP benchmark will report **notapplicable** on 26.04, because its
platform check tests for 24.04. Use it with STIG Viewer as a manual checklist only.

## Expected open findings on a fresh build

| Control | Why | Closes when |
|---|---|---|
| UBTU-24-600030 (CAT I) FIPS | No Ubuntu Pro | Pro FIPS packages available |
| UBTU-24-102000 (CAT I) GRUB password | Needs a site secret | `stig_grub_password_pbkdf2` set |
| UBTU-24-600090 encryption at rest | Site exception | `autoinstall-luks.yaml` used |
| UBTU-24-100450 / 900950 audit offload | Needs a site server | remote server or weekly offload configured |
| Smart card / PIV / SSSD set | Needs DoD CAs and a directory | `stig_smartcard_enable` |
| UBTU-24-200250 emergency accounts | Procedural | n/a |
| UBTU-24-700400 vendor-supported release | No 26.04 STIG | DISA publishes one |

## Test status (2026-12-09)

* Autoinstall files validate against Subiquity's published JSON schema. **Not yet
  installed on a VM or hardware.**
* `build-iso.sh` passes shellcheck. **Not yet run against a real 26.04 ISO.**
* The playbook passed `ansible-lint` (production profile) and ran cleanly twice in
  an Ubuntu 26.04.1 container. The second run made no changes apart from two tasks
  that only changed because the container has no systemd. Checked in the container:
  the PAM stack (faillock, faildelay, sha512 rounds=100000, no nullok), effective
  sshd crypto, the sudo alternative, GNU coreutils, and ufw.
* **Not tested in the container:** loading audit rules, which needs a real kernel,
  plus GRUB, AppArmor and the AIDE database build. These need the first VM test.
* `build-scap-content.sh` has not been run yet. Run it on the connected build host.
