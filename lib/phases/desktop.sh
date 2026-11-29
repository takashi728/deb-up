# shellcheck shell=bash
# Stage 2: XFCE desktop, APT apps, Flatpak, LACT, cloud-drive tooling.

readonly XFCE_PKGS=(xorg lightdm lightdm-gtk-greeter dbus-user-session
  xfce4 xfce4-terminal
  network-manager network-manager-gnome
  pipewire-audio xfce4-pulseaudio-plugin pavucontrol
  xfce4-whiskermenu-plugin xfce4-screenshooter xfce4-clipman-plugin xfce4-notifyd
  gvfs thunar-volman thunar-archive-plugin file-roller
  polkitd pkexec lxpolkit
  fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji)
readonly APP_PKGS=(fish fd-find ripgrep bat nvtop btop vlc thunderbird chromium
  podman uidmap slirp4netns fuse-overlayfs pipx)
readonly CLOUD_PKGS=(rclone fuse3 davfs2 gvfs-backends gvfs-fuse)

phase_xfce() {
  apt_install "${XFCE_PKGS[@]}"
  x systemctl enable NetworkManager lightdm
}

phase_apps() {
  local kp=keepassxc-full
  apt-cache show keepassxc-full >/dev/null 2>&1 || kp=keepassxc
  apt_install "${APP_PKGS[@]}" "$kp"
  # rootless podman needs subordinate id ranges
  grep -qs "^$TARGET_USER:" /etc/subuid || x usermod --add-subuids 100000-165535 "$TARGET_USER"
  grep -qs "^$TARGET_USER:" /etc/subgid || x usermod --add-subgids 100000-165535 "$TARGET_USER"
}

phase_flatpak() {
  apt_install flatpak
  as_user "flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
}

phase_lact() {
  local url
  url=$(latest_lact_deb_url)
  [[ -n $url ]] || fail "no LACT Debian .deb in latest release; see https://github.com/ilya-zlobintsev/LACT/releases"
  log "LACT: $url"
  x fetch -o /tmp/lact.deb "$url"
  apt_install /tmp/lact.deb
  x rm -f /tmp/lact.deb
  x systemctl enable --now lactd
  x systemctl is-active --quiet lactd || fail "lactd is not active (journalctl -u lactd)"
}

phase_cloud() {
  # allow davfs2 user mounts for members of the davfs2 group
  x debconf_preseed 'davfs2 davfs2/suid_file boolean true'
  apt_install "${CLOUD_PKGS[@]}"
  local fuse
  fuse=$(read_src /etc/fuse.conf | fuse_allow_other)
  printf '%s\n' "$fuse" | put_file /etc/fuse.conf
  x usermod -aG davfs2 "$TARGET_USER"
  as_user 'mkdir -p ~/Cloud/GoogleDrive ~/Cloud/Nextcloud'
  put_file "$(user_home "$TARGET_USER")/.config/systemd/user/rclone-mount@.service" "$TARGET_USER" \
    <"$FILES/rclone-mount@.service"
}
