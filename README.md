# deb-up

`postinstall-sid-xfce.sh` takes a fresh **Debian Testing netinst** install (console only, no desktop selected in `tasksel`) and turns it into a **Debian Sid + minimal XFCE** workstation for an **NVIDIA RTX 5090**. The driver comes from NVIDIA's official `.run` installer with the open kernel modules, and the whole desktop uses a WhiteSur dark theme.

The full design is in [spec.md](spec.md).

## What you get

- Debian Sid (`main contrib non-free non-free-firmware`), with every package installed using `--no-install-recommends`
- The latest NVIDIA driver (`--kernel-module-type=open --dkms`), with `nouveau` blacklisted and `nvidia-drm.modeset=1` set
- XFCE core, LightDM, PipeWire, NetworkManager, Whisker Menu, screenshooter, clipman and notifyd
- Apps: fish, fd, ripgrep, bat, nvtop, btop, VLC, KeePassXC, Thunderbird, Chromium, rootless Podman and pipx
- Flatpak with Flathub added as a **user** remote
- LACT (GPU control), installed from the latest GitHub release, with `lactd` enabled
- Cloud drives: rclone, fuse3, davfs2, gvfs-backends and gvfs-fuse, plus an `rclone-mount@.service` user unit
- Dev tools for your user: uv, nvm + the latest Node, bun, rustup/cargo and pipx
- fish as your login shell, with PATH set the same way for fish, bash and the GUI session
- WhiteSur GTK (dark), icons and cursors, applied to XFCE, GTK 3/4 and the LightDM greeter

## Before you start

- UEFI with **Above 4G Decoding** enabled (and Resizable BAR if your board supports it)
- **Secure Boot off**, or be ready to enroll a MOK key yourself. Unsigned modules will not load with it on.
- Internet access during both stages
- A regular user account (UID ≥ 1000) and at least 15 GB free on `/`
- No Debian NVIDIA packages installed (`nvidia-driver`, `nvidia-kernel-dkms`, …). The script stops if it finds any.

## Usage

The script runs in two stages with a reboot in between. Run the same command both times; it works out which stage you're in.

```bash
# netinst has no sudo by default, so run Stage 1 as root
su -
git clone https://github.com/takashi728/deb-up.git && cd deb-up
./postinstall-sid-xfce.sh --user <you>      # Stage 1: switch to Sid, build deps, blacklist nouveau
reboot                                      # boots to a plain TTY on the Sid kernel

cd deb-up && ./postinstall-sid-xfce.sh --user <you>   # Stage 2: NVIDIA, XFCE, apps, theme, checks
reboot                                      # boots into LightDM + XFCE
```

| Flag | Effect |
| :--- | :--- |
| `--user <name>` | User to set up. Defaults to `$SUDO_USER`. |
| `--nvidia-version <ver>` | Use this driver version (e.g. `620.73.04`) instead of looking up the latest |
| `--with-32bit` | Also install NVIDIA's 32-bit libraries (Steam/Wine) |
| `--stage 1\|2` | Run a specific stage instead of letting the script decide |
| `--reset-state` | Forget all completed phases and start over |
| `--dry-run` | Show which phases would run or be skipped, then exit without changing anything |

Set `GITHUB_TOKEN` if you hit GitHub API rate limits (used for the LACT and nvm lookups).

## How it works

- **Phases and resume:** each phase is recorded in `/var/lib/postinstall-sid/state` once it succeeds. After a failure, fix the cause and run the script again; it skips the phases that already finished.
- **Log:** everything is written to `/var/log/postinstall-sid.log`.
- **NVIDIA version:** the script asks the same service the official [Unix drivers page](https://www.nvidia.com/en-us/drivers/unix/) uses and takes the newer of the Production and New Feature branches (it must be ≥ 570). If that fails, it falls back to the highest version listed in the `download.nvidia.com` directory. `latest.txt` is not used.
- **Integrity check:** the `.run` file is checked against NVIDIA's `.run.sha256sum` and then with the installer's own `--check`. It is kept in `/opt/nvidia-installer/` so you can reinstall later.
- **Kernel/GCC mismatch:** if the running kernel was built with a different GCC major version than the default `gcc`, the script installs the matching `gcc-N` and builds the driver with it.
- **Wrong-boot guard:** Stage 2 refuses to run if you haven't rebooted since Stage 1, or if `nouveau` is still loaded.
- **Backups:** your original APT sources are saved in `/var/lib/postinstall-sid/apt-backup/`. Existing `xsettings.xml` and `xfwm4.xml` files are saved as `*.bak`.

## After install

**Cloud drives.** Run `rclone config` and name the remotes `GoogleDrive` and `Nextcloud` so they match the folders already created in `~/Cloud/`. Then mount one with:

```bash
systemctl --user enable --now rclone-mount@GoogleDrive
```

For Nextcloud you can also use Thunar (`davs://cloud.example.com/remote.php/dav/files/<user>/`) or `davfs2`. Your user is in the `davfs2` group after the next login.

**nvm in fish.** fish puts the newest installed Node on your PATH. The `nvm` command in fish runs through bash, so `nvm install` and `nvm ls` work, but `nvm use` doesn't carry over to the fish session.

## Differences from spec.md

- **No `--install-libglvnd`:** Stage 1 installs Debian's libglvnd (through `libglvnd-dev`), and the NVIDIA installer uses it. Passing the flag would overwrite files that dpkg owns.
- **No `inkscape`:** it's a large install and is only needed to re-render WhiteSur's assets, which the theme already ships pre-rendered. `libxml2-utils` is added instead because the installer uses it.
- **WhiteSur GTK 4:** the libadwaita part (`-l`) runs as your user, because upstream refuses to run it with sudo. This also puts a copy of the theme in `~/.themes`.
- **`--dry-run` only shows the plan.** It doesn't simulate the individual commands.

## Tests

```bash
tests/selftest.sh          # offline tests of the version and asset parsers
LIVE=1 tests/selftest.sh   # also queries NVIDIA and GitHub
```
