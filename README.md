# deb-up

Turns a fresh Debian Testing netinst into Debian Sid + minimal XFCE for an NVIDIA RTX 5090. Design: [spec.md](spec.md).

## Requirements

UEFI with Above 4G Decoding on, Secure Boot off, internet access, and a regular user account.

## Usage

```bash
git clone https://github.com/takashi728/deb-up.git && cd deb-up
./deb-up.sh   # Stage 1 (asks for your sudo password)
reboot
./deb-up.sh   # Stage 2
reboot
```

Options: `--user <name>`, `--nvidia-version <ver>`, `--no-32bit` (32-bit NVIDIA libs are on by default), `--stage 1|2`, `--reset-state`, `--dry-run` (prints every step, changes nothing).

Without sudo (netinst with a root password), run Stage 1 as root: `su -c "./deb-up.sh --user <you>"`. Stage 1 installs sudo and adds you to the `sudo` group.

The log is `/var/log/postinstall-sid.log`. If a run fails, run it again; finished phases are skipped.

## Tests

```bash
tests/selftest.sh
```
