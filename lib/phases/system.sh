# shellcheck shell=bash
# Stage 1 (pre-reboot) and the final switch back to the graphical target.

readonly CONFLICTING_PKGS=(nvidia-driver xserver-xorg-video-nvidia nvidia-kernel-dkms nvidia-open-kernel-dkms)
readonly BUILD_PKGS=(linux-image-amd64 linux-headers-amd64 build-essential dkms pkg-config libglvnd-dev
  curl wget ca-certificates gnupg git jq unzip sudo)

installed_pkgs() { # pkg... -> the installed ones
  local p
  for p in "$@"; do
    if dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed'; then echo "$p"; fi
  done
}

phase_preflight() {
  local arch avail net=0 errors
  local -a installed
  arch=$(dpkg --print-architecture 2>/dev/null || true)
  avail=$(df --output=avail -BG / 2>/dev/null | tail -n1 | tr -dc 0-9)
  if timeout 10 bash -c '</dev/tcp/deb.debian.org/443' 2>/dev/null; then net=1; fi
  mapfile -t installed < <(installed_pkgs "${CONFLICTING_PKGS[@]}")
  errors=$(preflight_errors "$arch" "${avail:-0}" "$net" "${installed[@]}")
  if [[ -n $errors ]]; then fail "preflight failed:"$'\n'"$errors"; fi
}

phase_sid_switch() {
  # https sources need ca-certificates; install it from the current (testing) sources first.
  apt_get update
  apt_install ca-certificates debian-archive-keyring
  x mkdir -p "$STATE_DIR/apt-backup"
  local f
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/debian.sources; do
    if [[ -f $f ]]; then x cp -a "$f" "$STATE_DIR/apt-backup/$(basename "$f").$(date +%s)"; fi
  done
  echo "# Managed by postinstall-sid: see /etc/apt/sources.list.d/debian.sources" | put_file /etc/apt/sources.list
  put_file /etc/apt/sources.list.d/debian.sources <"$FILES/debian.sources"
  apt_get update
  apt_get full-upgrade
}

phase_build_prereqs() {
  apt_install "${BUILD_PKGS[@]}"
  x usermod -aG sudo "$TARGET_USER" # so Stage 2 can be run as the user, via sudo
  put_file /etc/modprobe.d/blacklist-nouveau.conf <"$FILES/blacklist-nouveau.conf"
  local grub # read fully first: a failed read must abort, not truncate the file
  grub=$(read_src /etc/default/grub | grub_add_param nvidia-drm.modeset=1)
  printf '%s\n' "$grub" | put_file /etc/default/grub
  x update-initramfs -u -k all
  x update-grub
  x systemctl set-default multi-user.target
}

phase_stage1_done() {
  read_src /proc/sys/kernel/random/boot_id | put_file "$STATE_DIR/stage1-boot-id"
  log "Stage 1 complete. Reboot into the Sid kernel, then run this script again for Stage 2."
  if ! dry && [[ -t 0 ]]; then
    local a
    read -rp "Reboot now? [y/N] " a
    if [[ $a == [yY]* ]]; then echo stage1_done >>"$STATE"; systemctl reboot; exit 0; fi
  fi
}

phase_finalize() {
  x systemctl set-default graphical.target
}
