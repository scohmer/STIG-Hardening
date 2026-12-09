# STIG-Hardening

Repeatable builds of DISA STIG hardened Linux servers for **Rocky Linux 9 and 10**
and **Ubuntu 24.04 and 26.04 LTS**. Every build is designed for disconnected
(air-gapped) sites.

Each OS folder follows the same three steps:

1. **Install** from a stock ISO with a kickstart (Rocky) or autoinstall (Ubuntu)
   file. This step sets up the controls that must exist at install time, such as
   separate partitions, FIPS, the admin account and the boot loader.
2. **Harden** with an Ansible playbook that applies the rest of the STIG. You
   can re-run it at any time to put drifted hosts back in line.
3. **Verify** with an OpenSCAP scan against the STIG profile. The scan produces
   HTML and ARF reports.

## What's in each folder

| Folder | Target STIG | Install | Hardening | Status |
|---|---|---|---|---|
| [`rocky9/`](rocky9/README.md) | DISA RHEL 9 STIG (whatever release your `scap-security-guide` RPM carries) | Kickstart + `build-iso.sh` | SCAP Security Guide content from Rocky 9 AppStream | First build, not yet run on hardware |
| [`rocky10/`](rocky10/README.md) | DISA RHEL 10 STIG V1R3 | Kickstart + `build-iso.sh` | `RedHatOfficial.rhel10_stig` role, ComplianceAsCode pinned to 0.1.83 | First build, not yet run on hardware |
| [`ubuntu2404/`](ubuntu2404/README.md) | Canonical Ubuntu 24.04 LTS STIG V1R6 | Autoinstall `user-data` + `build-iso.sh` | Local role `ubuntu2404_stig` | Passes syntax-check, ansible-lint and yamllint; not yet run on a real system |
| [`ubuntu2604/`](ubuntu2604/README.md) | No DISA STIG exists yet, so it applies the Ubuntu 24.04 STIG V1R6 | `autoinstall.yaml` (plus a LUKS variant) + `build-iso.sh` | Local role `stig_ubuntu2604` | Lint clean and tested in a container; not yet run on a VM |

Each folder's README is the full guide. It covers staging content on a connected
machine, building the ISO, applying the playbook, scanning, the findings you
should expect to stay open, and every assumption still marked **GUESS**.

## Before you build anything real

- **Change the placeholder passwords.** The kickstart and autoinstall files ship
  with hashes for documented lab passwords (for example `ChangeMe-Rocky9-STIG!`).
  This repo is public, so anyone can look those up. Make your own hashes with
  `openssl passwd -6` and `grub2-mkpasswd-pbkdf2` (Ubuntu: `grub-mkpasswd-pbkdf2`).
- **Keep site secrets out of git.** The `.gitignore` already excludes `build.env`,
  ansible-vault files, real `hosts.ini` inventories and built ISOs. Copy the
  `*.example` files and fill those in locally instead.
- **Sudo needs a password after hardening.** The STIG removes `NOPASSWD`, so run
  Ansible with `-K` (or a vaulted become password).
- **Test on a VM first.** None of these builds has been through a full live
  install and scan yet. Expect to adjust things on the first run.

## Requirements (overview)

- A connected machine to stage packages, Ansible collections and SCAP content
  once. Each folder has a staging script for this.
- On the disconnected side, an Ansible control node and the stock install ISO for
  each OS. Building the ISOs needs `xorriso` (Ubuntu) or the Rocky ISO tooling
  that each `build-iso.sh` checks for.
- OpenSCAP (`oscap`) on the targets for the verify step.

## Disclaimer

This is community automation, not an official DISA, Red Hat, Rocky or Canonical
product. Your assessor's scan results and your site's own risk decisions are what
count for compliance.
