#!/usr/bin/env bash
# postinstall-sid-xfce.sh — Debian Testing netinst -> Sid + minimal XFCE + RTX 5090 (.run, open modules).
# See spec.md / README.md. Two stages separated by a reboot; phases are checkpointed and resumable.
set -Eeuo pipefail

STATE_DIR=/var/lib/postinstall-sid
STATE=$STATE_DIR/state
LOG=/var/log/postinstall-sid.log
NV_BASE=https://download.nvidia.com/XFree86/Linux-x86_64
NV_DIR=/opt/nvidia-installer
CURL=(curl --fail --retry 3 --retry-delay 2 --connect-timeout 15 -sSL)

TARGET_USER=${SUDO_USER:-}
NVIDIA_VERSION=""
WITH_32BIT=0
STAGE=""
RESET=0
DRY_RUN=0

STAGE1=(preflight sid_switch build_prereqs stage1_done)
STAGE2=(nvidia_driver xfce apps flatpak lact cloud devtools fish whitesur finalize)

log()  { printf '[%(%F %T)T] %s\n' -1 "$*"; }
die()  { log "ERROR: $*" >&2; exit 1; }
usage() {
  cat <<EOF
Usage: sudo $0 [--user NAME] [--nvidia-version VER] [--with-32bit] [--stage 1|2] [--reset-state] [--dry-run]
EOF
}

apt_get()     { DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold "$@"; }
apt_install() { apt_get install --no-install-recommends "$@"; }
as_user()     { sudo -u "$TARGET_USER" -H bash -euo pipefail -c "cd ~ && $1"; }
gh_api() {
  local auth=()
  [[ -n ${GITHUB_TOKEN:-} ]] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  "${CURL[@]}" "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$1" \
    || die "GitHub API failed for $1 (rate limit? set GITHUB_TOKEN, or see https://github.com/$1)"
}
phase_done() { [[ -f $STATE ]] && grep -qx "$1" "$STATE"; }
run_phase() {
  if phase_done "$1"; then log "skip  $1 (done)"; return; fi
  log "=== phase: $1"
  "phase_$1"
  echo "$1" >>"$STATE"
}
# Append a marked block to a user file once.
user_block() { # file marker content
  local f=$1 m="# >>> postinstall-sid: $2 >>>"
  as_user "touch '$f'"
  grep -qF "$m" "$f" || printf '\n%s\n%s\n# <<< postinstall-sid: %s <<<\n' "$m" "$3" "$2" >>"$f"
}

# ---------- pure helpers (sourced by tests/selftest.sh) ----------

# Highest of the NVIDIA Production / New Feature branches (JSON lines from the lookup service on stdin).
pick_nvidia_from_lookup() {
  jq -r '.IDS[0].downloadInfo.DisplayVersion // empty' | sort -V | tail -n1
}
# Version directories from the download.nvidia.com listing (HTML on stdin), newest first.
nvidia_versions_from_listing() {
  grep -oE "href='[0-9]+\.[0-9]+(\.[0-9]+)?/'" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | sort -uVr
}
# Best LACT .deb asset URL (release JSON on stdin): non-headless, debian-13 > sid > any debian.
pick_lact_asset() {
  jq -r '[.assets[] | select(.name | test("amd64\\.debian.*\\.deb$")) | select(.name | test("headless") | not)
          | . + {score: (if (.name|test("debian-13")) then 0 elif (.name|test("sid")) then 1 else 2 end)}]
         | sort_by(.score) | .[0].browser_download_url // empty'
}
# Major GCC version that built the running kernel (/proc/version text on stdin).
kernel_gcc_major() {
  grep -oE 'gcc(-| version )[0-9]+' | head -n1 | grep -oE '[0-9]+$'
}

# ---------- Stage 1 ----------

phase_preflight() {
  [[ $(dpkg --print-architecture) == amd64 ]] || die "amd64 required"
  local avail
  avail=$(df --output=avail -BG / | tail -n1 | tr -dc 0-9)
  (( avail >= 15 )) || die "need >= 15 GB free on /, have ${avail} GB"
  timeout 10 bash -c '</dev/tcp/deb.debian.org/443' 2>/dev/null || die "no network (deb.debian.org:443 unreachable)"
  local p
  for p in nvidia-driver xserver-xorg-video-nvidia nvidia-kernel-dkms nvidia-open-kernel-dkms; do
    if dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed'; then
      die "APT package $p is installed; purge it first (conflicts with the .run installer)"
    fi
  done
}

phase_sid_switch() {
  # https sources need ca-certificates; install it from the current (testing) sources first.
  apt_get update
  apt_install ca-certificates debian-archive-keyring
  mkdir -p "$STATE_DIR/apt-backup"
  local f
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/debian.sources; do
    [[ -f $f ]] && cp -a "$f" "$STATE_DIR/apt-backup/$(basename "$f").$(date +%s)"
  done
  echo "# Managed by postinstall-sid: see /etc/apt/sources.list.d/debian.sources" >/etc/apt/sources.list
  cat >/etc/apt/sources.list.d/debian.sources <<'EOF'
Types: deb
URIs: https://deb.debian.org/debian
Suites: sid
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
  apt_get update
  apt_get full-upgrade
}

phase_build_prereqs() {
  apt_install linux-image-amd64 linux-headers-amd64 build-essential dkms pkg-config libglvnd-dev \
    curl wget ca-certificates gnupg git jq unzip sudo
  cat >/etc/modprobe.d/blacklist-nouveau.conf <<'EOF'
blacklist nouveau
options nouveau modeset=0
EOF
  if ! grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=.*nvidia-drm.modeset=1' /etc/default/grub; then
    sed -i -E 's/^(GRUB_CMDLINE_LINUX_DEFAULT="[^"]*)"/\1 nvidia-drm.modeset=1"/' /etc/default/grub
  fi
  update-initramfs -u -k all
  update-grub
  systemctl set-default multi-user.target
}

phase_stage1_done() {
  cat /proc/sys/kernel/random/boot_id >"$STATE_DIR/stage1-boot-id"
  log "Stage 1 complete. Reboot into the Sid kernel, then run this script again for Stage 2."
  if [[ -t 0 ]]; then
    local a
    read -rp "Reboot now? [y/N] " a
    if [[ $a == [yY]* ]]; then echo stage1_done >>"$STATE"; systemctl reboot; exit 0; fi
  fi
}

# ---------- Stage 2 ----------

resolve_nvidia_version() {
  if [[ -n $NVIDIA_VERSION ]]; then echo "$NVIDIA_VERSION"; return; fi
  local svc='https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&languageCode=1033&psid=133&pfid=1075&osID=12&isWHQL=0&dltype=-1&dch=0&upCRD=null&ctk=null&numberOfResults=1'
  local v
  # Same backend the official https://www.nvidia.com/en-us/drivers/unix/ page uses: PB then NFB.
  v=$({ "${CURL[@]}" "$svc&beta=0&qnf=0&sort1=" || true; "${CURL[@]}" "$svc&beta=null&qnf=1&sort1=1" || true; } \
        | pick_nvidia_from_lookup 2>/dev/null || true)
  if [[ -n $v && ${v%%.*} -ge 570 ]]; then echo "$v"; return; fi
  log "NVIDIA lookup service gave '${v}'; falling back to $NV_BASE/ listing" >&2
  for v in $("${CURL[@]}" "$NV_BASE/" | nvidia_versions_from_listing); do
    if "${CURL[@]}" -o /dev/null -I "$NV_BASE/$v/NVIDIA-Linux-x86_64-$v.run"; then echo "$v"; return; fi
  done
  die "could not determine NVIDIA driver version; pass --nvidia-version"
}

phase_nvidia_driver() {
  if [[ -f $STATE_DIR/stage1-boot-id && $(cat /proc/sys/kernel/random/boot_id) == $(cat "$STATE_DIR/stage1-boot-id") ]]; then
    die "still on the Stage 1 boot; reboot into the Sid kernel first"
  fi
  if lsmod | grep -q '^nouveau'; then
    die "nouveau is loaded; check /etc/modprobe.d/blacklist-nouveau.conf, run update-initramfs -u, reboot"
  fi
  [[ -d /lib/modules/$(uname -r)/build ]] || apt_install "linux-headers-$(uname -r)"

  local kgcc cc_env=()
  kgcc=$(kernel_gcc_major </proc/version || true)
  if [[ -n $kgcc && $kgcc != "$(gcc -dumpversion | cut -d. -f1)" ]]; then
    log "kernel built with gcc-$kgcc, default gcc differs; using gcc-$kgcc"
    apt_install "gcc-$kgcc"
    cc_env=(CC="/usr/bin/gcc-$kgcc")
  fi

  local ver run
  ver=$(resolve_nvidia_version)
  run="NVIDIA-Linux-x86_64-$ver.run"
  log "NVIDIA driver version: $ver"
  mkdir -p "$NV_DIR"
  if [[ ! -f $NV_DIR/$run ]]; then
    "${CURL[@]}" -o "$NV_DIR/$run.part" "$NV_BASE/$ver/$run"
    mv "$NV_DIR/$run.part" "$NV_DIR/$run"
  fi
  if "${CURL[@]}" -o "$NV_DIR/$run.sha256sum" "$NV_BASE/$ver/$run.sha256sum"; then
    (cd "$NV_DIR" && sha256sum -c "$run.sha256sum") || die "SHA256 mismatch for $run"
  else
    log "no published .sha256sum for $ver; relying on the installer's embedded checksum"
  fi
  sh "$NV_DIR/$run" --check || die "embedded integrity check failed for $run"
  chmod +x "$NV_DIR/$run"

  local compat=--no-install-compat32-libs
  (( WITH_32BIT )) && compat=--install-compat32-libs
  # libglvnd comes from Debian (libglvnd-dev in Stage 1), so the installer reuses it instead of
  # overwriting dpkg-owned files; that's why --install-libglvnd is not passed.
  env "${cc_env[@]}" "$NV_DIR/$run" --silent --kernel-module-type=open --dkms \
    --no-x-check --no-nouveau-check --no-runlevel-check "$compat"
}

phase_xfce() {
  apt_install xorg lightdm lightdm-gtk-greeter dbus-user-session \
    xfce4 xfce4-terminal \
    network-manager network-manager-gnome \
    pipewire-audio xfce4-pulseaudio-plugin pavucontrol \
    xfce4-whiskermenu-plugin xfce4-screenshooter xfce4-clipman-plugin xfce4-notifyd \
    gvfs thunar-volman thunar-archive-plugin file-roller \
    polkitd pkexec lxpolkit \
    fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji
  systemctl enable NetworkManager lightdm
}

phase_apps() {
  local kp=keepassxc-full
  apt-cache show keepassxc-full >/dev/null 2>&1 || kp=keepassxc
  apt_install fish fd-find ripgrep bat nvtop btop vlc "$kp" thunderbird chromium \
    podman uidmap slirp4netns fuse-overlayfs pipx
  # rootless podman needs subordinate id ranges
  grep -q "^$TARGET_USER:" /etc/subuid || usermod --add-subuids 100000-165535 "$TARGET_USER"
  grep -q "^$TARGET_USER:" /etc/subgid || usermod --add-subgids 100000-165535 "$TARGET_USER"
}

phase_flatpak() {
  apt_install flatpak
  as_user "flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
}

phase_lact() {
  local url
  url=$(gh_api ilya-zlobintsev/LACT/releases/latest | pick_lact_asset)
  [[ -n $url ]] || die "no LACT Debian .deb in latest release; see https://github.com/ilya-zlobintsev/LACT/releases"
  log "LACT: $url"
  "${CURL[@]}" -o /tmp/lact.deb "$url"
  apt_install /tmp/lact.deb
  rm -f /tmp/lact.deb
  systemctl enable --now lactd
  systemctl is-active --quiet lactd || die "lactd is not active (journalctl -u lactd)"
}

phase_cloud() {
  # allow davfs2 user mounts for members of the davfs2 group
  echo 'davfs2 davfs2/suid_file boolean true' | debconf-set-selections
  apt_install rclone fuse3 davfs2 gvfs-backends gvfs-fuse
  sed -i -E 's/^#\s*user_allow_other/user_allow_other/' /etc/fuse.conf
  usermod -aG davfs2 "$TARGET_USER"
  as_user 'mkdir -p ~/Cloud/GoogleDrive ~/Cloud/Nextcloud ~/.config/systemd/user'
  as_user 'cat > ~/.config/systemd/user/rclone-mount@.service' <<'EOF'
[Unit]
Description=rclone mount of remote %i at ~/Cloud/%i
After=network-online.target

[Service]
Type=notify
ExecStartPre=/usr/bin/mkdir -p %h/Cloud/%i
ExecStart=/usr/bin/rclone mount %i: %h/Cloud/%i --vfs-cache-mode writes
ExecStop=/usr/bin/fusermount3 -uz %h/Cloud/%i
Restart=on-failure

[Install]
WantedBy=default.target
EOF
}

phase_devtools() {
  local nvm_tag
  nvm_tag=$(gh_api nvm-sh/nvm/releases/latest | jq -r .tag_name)
  [[ $nvm_tag == v* ]] || die "could not resolve latest nvm tag"
  local c='curl --fail --retry 3 --retry-delay 2 --connect-timeout 15 -sSL'
  as_user "mkdir -p ~/.local/bin
    [ -x ~/.local/bin/uv ] || $c https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh
    [ -s ~/.nvm/nvm.sh ] || $c https://raw.githubusercontent.com/nvm-sh/nvm/$nvm_tag/install.sh | bash
    set +eu; . ~/.nvm/nvm.sh; nvm install node && nvm alias default node; rc=\$?; set -eu; [ \$rc -eq 0 ]
    [ -x ~/.bun/bin/bun ] || $c https://bun.sh/install | bash
    [ -x ~/.cargo/bin/rustup ] || $c --proto '=https' --tlsv1.2 https://sh.rustup.rs | sh -s -- -y --no-modify-path
    for b in cargo rustc rustup; do ln -sfn ~/.cargo/bin/\$b ~/.local/bin/\$b; done
    pipx ensurepath"
}

phase_fish() {
  chsh -s /usr/bin/fish "$TARGET_USER"
  as_user 'mkdir -p ~/.local/bin ~/.config/fish/conf.d
    ln -sfn /usr/bin/fdfind ~/.local/bin/fd
    ln -sfn /usr/bin/batcat ~/.local/bin/bat'
  as_user 'cat > ~/.config/fish/conf.d/10-user-paths.fish' <<'EOF'
# Managed by postinstall-sid
fish_add_path -g $HOME/.local/bin $HOME/.cargo/bin $HOME/.bun/bin

set -l fp $HOME/.local/share/flatpak/exports/share
set -q XDG_DATA_DIRS; or set -gx XDG_DATA_DIRS /usr/local/share:/usr/share
string match -q -- "*$fp*" $XDG_DATA_DIRS; or set -gx XDG_DATA_DIRS "$fp:$XDG_DATA_DIRS"

# nvm is bash-only: put the newest installed Node on PATH, and proxy `nvm` through bash.
set -gx NVM_DIR $HOME/.nvm
set -l bins $NVM_DIR/versions/node/*/bin
set -l node_bin (printf '%s\n' $bins | sort -V | tail -n1)
test -n "$node_bin"; and fish_add_path -g $node_bin
function nvm --description 'nvm via bash (nvm use does not persist in fish)'
    bash -c 'source "$NVM_DIR/nvm.sh"; nvm "$@"' nvm $argv
end
EOF
  local home
  home=$(getent passwd "$TARGET_USER" | cut -d: -f6)
  user_block "$home/.profile" paths 'export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.bun/bin:$PATH"'
}

phase_whitesur() {
  apt_install sassc optipng libglib2.0-dev-bin libxml2-utils gtk2-engines-murrine gtk2-engines-pixbuf
  rm -rf /tmp/whitesur-gtk /tmp/whitesur-icons /tmp/whitesur-cursors
  git clone --depth=1 https://github.com/vinceliuice/WhiteSur-gtk-theme.git /tmp/whitesur-gtk
  git clone --depth=1 https://github.com/vinceliuice/WhiteSur-icon-theme.git /tmp/whitesur-icons
  git clone --depth=1 https://github.com/vinceliuice/WhiteSur-cursors.git /tmp/whitesur-cursors
  chmod -R a+rX /tmp/whitesur-gtk

  (cd /tmp/whitesur-gtk && ./install.sh -d /usr/share/themes -c Dark </dev/null)
  # upstream refuses --libadwaita under sudo; it writes ~/.config/gtk-4.0 for the user
  as_user 'cp -r /tmp/whitesur-gtk /tmp/whitesur-gtk-user-$$ && cd /tmp/whitesur-gtk-user-$$ && ./install.sh -l -c Dark </dev/null; rm -rf /tmp/whitesur-gtk-user-$$'
  (cd /tmp/whitesur-icons && ./install.sh -d /usr/share/icons </dev/null)
  rm -rf /usr/share/icons/WhiteSur-cursors
  cp -pr /tmp/whitesur-cursors/dist /usr/share/icons/WhiteSur-cursors

  local x
  x=$(getent passwd "$TARGET_USER" | cut -d: -f6)/.config/xfce4/xfconf/xfce-perchannel-xml
  as_user "mkdir -p '$x' ~/.config/gtk-3.0 ~/.config/gtk-4.0"
  local f
  for f in xsettings.xml xfwm4.xml; do [[ -f $x/$f ]] && cp -a "$x/$f" "$x/$f.bak"; done
  as_user "cat > '$x/xsettings.xml'" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="WhiteSur-Dark"/>
    <property name="IconThemeName" type="string" value="WhiteSur-dark"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="CursorThemeName" type="string" value="WhiteSur-cursors"/>
  </property>
</channel>
EOF
  as_user "cat > '$x/xfwm4.xml'" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="WhiteSur-Dark"/>
  </property>
</channel>
EOF
  local gtk='[Settings]
gtk-application-prefer-dark-theme=1
gtk-theme-name=WhiteSur-Dark
gtk-icon-theme-name=WhiteSur-dark
gtk-cursor-theme-name=WhiteSur-cursors'
  as_user "printf '%s\n' '$gtk' > ~/.config/gtk-3.0/settings.ini; printf '%s\n' '$gtk' > ~/.config/gtk-4.0/settings.ini"
  user_block "$(getent passwd "$TARGET_USER" | cut -d: -f6)/.profile" gtk-theme 'export GTK_THEME=WhiteSur-Dark'

  cat >/etc/lightdm/lightdm-gtk-greeter.conf <<'EOF'
[greeter]
theme-name = WhiteSur-Dark
icon-theme-name = WhiteSur-dark
cursor-theme-name = WhiteSur-cursors
background = #1e1e1e
EOF
  rm -rf /tmp/whitesur-gtk /tmp/whitesur-icons /tmp/whitesur-cursors
}

phase_finalize() {
  systemctl set-default graphical.target
}

verify() {
  local fails=0
  check() { if eval "$2" >/dev/null 2>&1; then log "PASS  $1"; else log "FAIL  $1"; fails=$((fails+1)); fi; }
  check "Debian sid"              "grep -q sid /etc/debian_version"
  check "nvidia-smi sees RTX 5090" "nvidia-smi -L | grep -q 'RTX 5090'"
  check "open kernel module"      "grep -q 'Open Kernel Module' /proc/driver/nvidia/version"
  check "dkms lists nvidia"       "dkms status | grep -q nvidia"
  check "lactd enabled+active"    "systemctl is-enabled lactd && systemctl is-active lactd"
  check "lightdm enabled"         "systemctl is-enabled lightdm"
  check "graphical.target default" "[[ \$(systemctl get-default) == graphical.target ]]"
  check "fish login shell"        "getent passwd '$TARGET_USER' | grep -q ':/usr/bin/fish$'"
  check "CLI tools in fish"       "sudo -u '$TARGET_USER' -H fish -lc 'for c in fd bat rg uv node bun cargo pipx podman; command -q \$c; or exit 1; end'"
  check "flathub user remote"     "sudo -u '$TARGET_USER' -H flatpak remotes --user | grep -q flathub"
  check "cloud mount tools"       "rclone version && command -v mount.davfs && dpkg -s gvfs-backends"
  check "WhiteSur dark suite"     "[[ -d /usr/share/themes/WhiteSur-Dark && -d /usr/share/icons/WhiteSur-dark && -d /usr/share/icons/WhiteSur-cursors ]] && grep -q WhiteSur-Dark /etc/lightdm/lightdm-gtk-greeter.conf"
  check "no LibreOffice"          "! dpkg -l 'libreoffice*' 2>/dev/null | grep -q '^ii'"
  (( fails == 0 )) && log "All checks passed." || log "$fails check(s) failed; see $LOG"
}

# ---------- main ----------

main() {
  while (($#)); do
    case $1 in
      --user) TARGET_USER=${2:?}; shift 2 ;;
      --nvidia-version) NVIDIA_VERSION=${2:?}; shift 2 ;;
      --with-32bit) WITH_32BIT=1; shift ;;
      --stage) STAGE=${2:?}; [[ $STAGE == [12] ]] || die "--stage must be 1 or 2"; shift 2 ;;
      --reset-state) RESET=1; shift ;;
      --dry-run) DRY_RUN=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage; die "unknown argument: $1" ;;
    esac
  done

  [[ -n $TARGET_USER && $TARGET_USER != root ]] || die "target user unresolved or root; pass --user NAME"
  local uid
  uid=$(getent passwd "$TARGET_USER" | cut -d: -f3) || die "user $TARGET_USER does not exist"
  (( uid >= 1000 && uid < 65534 )) || die "user $TARGET_USER has UID $uid (need a regular user, 1000-65533)"

  if [[ -z $STAGE ]]; then phase_done stage1_done && STAGE=2 || STAGE=1; fi
  local phases=("${STAGE1[@]}")
  [[ $STAGE == 2 ]] && phases=("${STAGE2[@]}")

  if (( DRY_RUN )); then
    echo "Stage $STAGE for user $TARGET_USER (reset-state: $RESET):"
    local p
    for p in "${phases[@]}"; do
      if (( !RESET )) && phase_done "$p"; then echo "  skip $p"; else echo "  run  $p"; fi
    done
    exit 0
  fi

  [[ $EUID -eq 0 ]] || die "run as root (sudo $0 ...)"
  mkdir -p "$STATE_DIR"
  (( RESET )) && rm -f "$STATE" "$STATE_DIR/stage1-boot-id"
  touch "$STATE" "$LOG"
  exec > >(tee -a "$LOG") 2>&1
  trap 'log "FAILED at line $LINENO: $BASH_COMMAND"' ERR
  log "postinstall-sid: stage $STAGE, user $TARGET_USER"

  local p
  for p in "${phases[@]}"; do run_phase "$p"; done
  if [[ $STAGE == 2 ]]; then
    verify
    log "Done. Reboot to start LightDM + XFCE."
  fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
