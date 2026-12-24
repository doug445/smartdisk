# smartdisk

SMART reports for every drive in a Linux machine, as a shell function for bash, zsh and fish.
It finds the drives and the right `smartctl -d` type by itself: hard drives, SATA SSDs, NVMe,
SAS, USB adapters and RAID members that smartctl can scan.

```
smartdisk                   list the drives, then a full report (smartctl -x) for each
smartdisk sda nvme0         full report for just these drives
smartdisk -p, --pretty      short colour summary: model, specs, health
smartdisk -l, --list        only list the drives that can report
smartdisk -d TYPE DRIVE     skip detection and use this smartctl type
smartdisk sda -- -t short   run smartctl with your own options instead of -x
```

## Install

```sh
gh repo clone doug445/smartdisk
sh smartdisk/install.sh
```

Run it as your normal user; it asks for sudo (or doas) when needed. Run it again to update,
or with `--uninstall` to remove it.

It installs `smartmontools`, `jq` and `bash` if they are missing, using apt, dnf, yum, pacman,
zypper, apk, xbps, eopkg or emerge. On NixOS and read-only systems (Silverblue, MicroOS) it
tells you what to add instead. The code is plain shell and jq, so x86_64 and aarch64 are the same.

| File | What it is |
|---|---|
| `/usr/local/lib/smartdisk/smartdisk.sh` | the code, owned by root because root's shell loads it |
| `~/.bashrc`, `~/.zshrc`, `/root/.bashrc` | a marked 3-line block that loads it |
| `~/.config/fish/functions/smartdisk.fish` | fish function that runs it with bash |

Each rc file is backed up once as `*.before-smartdisk`. A file that already defines its own
`smartdisk` is left alone.

## Good to know

- Colours: green is good, yellow is worth watching, red is critical. Limits the drive reports
  are used where they exist; the other cut-offs are this script's own choice.
- For USB adapters smartctl doesn't recognise, only types that are safe to guess are tried.
  `usbcypress` and `jmb39x` can damage data on the wrong hardware, so they always need `-d`.
- Needs smartctl 7.0+ and jq 1.6+.

## Tests

`tests/test.sh` checks the output against saved reports with a fake smartctl.
`tests/in-container.sh` tests the installer in a throwaway container; CI runs it on several
distros, on x86_64 and aarch64.
