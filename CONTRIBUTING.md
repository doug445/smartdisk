# Contributing

Bug reports and patches are welcome, and so are reports that it works, above
all with SAS drives, RAID controllers and unusual USB adapters.

Security problems go through [SECURITY.md](SECURITY.md), not a public issue.

## Reporting a problem

Use the [bug report form](https://github.com/doug445/smartdisk/issues/new?template=bug_report.yml).
It has the commands that collect what is needed.

**SMART reports contain the serial number of the drive.** This gives you a report
without it (replace `sda`):

```bash
smartdisk sda -- -x -j | jq 'del(.serial_number, .wwn, .logical_unit_id, .nvme_namespaces[]?.eui64, .nvme_namespaces[]?.nguid)'
```

## Sending a patch

```bash
shellcheck -x smartdisk.sh install.sh tests/*.sh
tests/test.sh         # the function, with a fake smartctl, in bash and zsh
tests/man-test.sh     # the man pages against the code
```

These touch no drive and need no root. The installer is tested in a throwaway
container:

```bash
podman run --rm --security-opt label=disable -v "$PWD:/src:ro" debian:12 sh /src/tests/in-container.sh
```

GitHub runs all of it on every push and pull request, on seven distributions,
on x86_64 and aarch64.

## Rules for changes

- **Reading only.** Nothing may be written to a drive unless the user asks for it
  after `--`. A smartctl type that can do harm on the wrong hardware is never
  tried by itself.
- **It lives in other people's shells.** No variable, option or alias may leak out
  of the function, and none of theirs may break it. It has to work in bash and zsh.
- **It runs on old systems too:** smartctl 7.0, jq 1.6, and in the installer plain
  `sh` with little more than `sed` and `grep`.
- **A limit is written in two places:** the code and `man/smartdisk-health.7`. The
  test compares them.
- **A new drive type comes with a fixture** in `tests/fixtures`, without serial number.
- **Every script carries the MIT header**, because people copy them one by one.

By contributing you agree that your work is released under the
[MIT License](LICENSE).
