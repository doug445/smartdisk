# Security Policy

## Supported versions

Only the newest release is supported. Fixes land on `main` and go out in the
next release; older tags do not get patches. `smartdisk --version` shows yours.

| Version | Supported |
| ------- | --------- |
| Newest release | :white_check_mark: |
| Anything older | :x: update first |

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's private form,
**[Report a vulnerability](https://github.com/doug445/smartdisk/security/advisories/new)**,
or write to spilled-bowline0j@icloud.com.

You will get a first answer within 72 hours. If the report is accepted, the fix
goes out in a new release and you are credited, unless you would rather not be.
If it is declined, you will be told why.

Take the serial numbers of your drives out of anything you send.

## What counts

smartdisk runs `smartctl` as root through sudo or doas, and the shells of the
user and of root load its code. So the serious bugs are:

- **Running something it should not**, for example because of a drive or an
  adapter that gives itself a crafted name.
- **Changing a drive.** Without options of your own after `--`, it only reads.
  It never tries the types `usbcypress` and `jmb39x` by itself, because they can
  damage data on the wrong hardware.
- **Code for root that others can change:** anything the installer leaves in
  `/usr/local/lib/smartdisk` that somebody other than root can write to.
- **A damaged shell startup file** after installing or uninstalling.
- **A failing drive shown as healthy**, when its SMART data says otherwise.

## What does not

- Bugs in smartctl, jq, sudo or the firmware of a drive. Report those upstream.
- What you tell smartctl to do with `--` or `-d`.
- A drive that dies with perfect SMART data. That happens. Keep backups.
