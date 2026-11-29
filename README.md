# deb-up

Turns a fresh Debian Testing netinst into Debian Sid + minimal XFCE for an NVIDIA RTX 5090. Design: [spec.md](spec.md).

## Requirements

UEFI with Above 4G Decoding on, Secure Boot off, internet access, and a regular user account.

## Usage

```bash
su -
git clone https://github.com/takashi728/deb-up.git && cd deb-up
./postinstall-sid-xfce.sh --user <you>   # Stage 1
reboot
./postinstall-sid-xfce.sh --user <you>   # Stage 2
reboot
```

Options: `--nvidia-version <ver>`, `--with-32bit`, `--stage 1|2`, `--reset-state`, `--dry-run` (prints every step, changes nothing).

The log is `/var/log/postinstall-sid.log`. If a run fails, run it again; finished phases are skipped.

## Tests

```bash
tests/selftest.sh
```
