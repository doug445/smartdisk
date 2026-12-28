# smartdisk

[![CI](https://github.com/doug445/smartdisk/actions/workflows/ci.yml/badge.svg)](https://github.com/doug445/smartdisk/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/doug445/smartdisk)](https://github.com/doug445/smartdisk/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

SMART reports for every drive in a Linux machine, as one command in bash, zsh and fish.
It finds the drives and the right `smartctl -d` type by itself: hard drives, SATA SSDs, NVMe,
SAS, USB adapters, and RAID members that smartctl can scan.

**Website:** https://doug445.github.io/smartdisk/

## What it looks like

How are my drives? `smartdisk -p` shows what matters, in colour:

<img src="assets/summary.png" width="800" alt="Terminal: smartdisk -p shows an NVMe SSD as HEALTHY, with 84% of its life left, and a hard drive as FAILING, with 1,975 reallocated sectors and 8 pending ones.">

Which drives are there, and does each pass its own self-check? `smartdisk -l`:

<img src="assets/list.png" width="800" alt="Terminal: smartdisk -l lists five drives with their kind, smartctl type, size, model and health. One hard drive has FAILED, the others passed.">

What does a line mean, and when does it turn yellow or red? `man smartdisk-health`:

<img src="assets/health.png" width="800" alt="Terminal: the manual page smartdisk-health explains reallocated sectors, pending sectors, link errors and more, with the limits for yellow and red.">

This is the real output for saved drive reports, on a test system. The user and the "Example"
drives are made up.

## Usage

```
smartdisk                   list the drives, then a full report (smartctl -x) for each
smartdisk sda nvme0         full report for just these drives
smartdisk -p, --pretty      short colour summary: model, specs, health
smartdisk -l, --list        only list the drives that can report
smartdisk -d TYPE DRIVE     skip detection and use this smartctl type
smartdisk sda -- -t short   run smartctl with your own options instead of -x
```

Run it as your normal user; it calls sudo (or doas) itself. More in `man smartdisk`.

## Install

```bash
git clone https://github.com/doug445/smartdisk.git
sh smartdisk/install.sh
```

<img src="assets/install.png" width="800" alt="Terminal: install.sh installs smartmontools and jq, the code and two manual pages, and adds smartdisk to the startup files of bash and zsh.">

Run it as your normal user; it asks for sudo (or doas) when needed. Run it again after a
`git pull` to update, or with `--uninstall` to remove it.

It installs `smartmontools`, `jq` and `bash` if they are missing, using apt, dnf, yum, pacman,
zypper, apk, xbps, eopkg or emerge. On NixOS and read-only systems (Silverblue, MicroOS) it
tells you what to add instead. The code is plain shell and jq, so x86_64 and aarch64 are the same.

| File | What it is |
|---|---|
| `/usr/local/lib/smartdisk/smartdisk.sh` | the code, owned by root because root's shell loads it |
| `/usr/local/share/man/man8/smartdisk.8`, `man7/smartdisk-health.7` | the manual pages |
| `~/.bashrc`, `~/.zshrc`, `/root/.bashrc` | a marked 3-line block that loads the code |
| `~/.config/fish/functions/smartdisk.fish` | fish function that runs it with bash |

Each startup file is backed up once as `*.before-smartdisk`. A file that already defines its own
`smartdisk` is left alone.

## Good to know

- **SMART does not see every failure coming.** A healthy drive still needs a backup.
- Green is good, yellow is worth watching, red is critical. Limits the drive reports are used
  where they exist; the other cut-offs are this script's own choice.
- For USB adapters smartctl doesn't recognise, only types that are safe to guess are tried.
  `usbcypress` and `jmb39x` can damage data on the wrong hardware, so they always need `-d`.
- Full reports contain the serial number of the drive. Take it out before you post one.
- Needs smartctl 7.0 or later and jq 1.6 or later.

## Tests

`tests/test.sh` checks the output for saved reports with a fake smartctl, in bash and zsh.
`tests/man-test.sh` holds the manual pages to the code, limits included.
`tests/in-container.sh` tests the installer in a throwaway container. CI runs all of it on seven
distributions, on x86_64 and aarch64 (Arch on x86_64 only).

## Help

Something wrong? [Report it](https://github.com/doug445/smartdisk/issues/new/choose). It also helps
to hear [that it works](https://github.com/doug445/smartdisk/issues/new?template=drive_report.yml),
above all with SAS drives and RAID controllers.
See [CONTRIBUTING.md](CONTRIBUTING.md) for patches and [SECURITY.md](SECURITY.md) for vulnerabilities.

## License

[MIT](LICENSE). Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
