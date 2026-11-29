# shellcheck shell=bash
# Post-install checks: each is a named predicate; verify maps over them and reports.

chk_sid()          { grep -q sid /etc/debian_version; }
chk_rtx5090()      { nvidia-smi -L | grep -q 'RTX 5090'; }
chk_open_module()  { grep -q 'Open Kernel Module' /proc/driver/nvidia/version; }
chk_dkms()         { dkms status | grep -q nvidia; }
chk_lactd()        { systemctl is-enabled lactd && systemctl is-active lactd; }
chk_lightdm()      { systemctl is-enabled lightdm; }
chk_graphical()    { [[ $(systemctl get-default) == graphical.target ]]; }
chk_fish_shell()   { getent passwd "$TARGET_USER" | grep -q ':/usr/bin/fish$'; }
chk_cli_tools() {
  # shellcheck disable=SC2016 # $c is fish's
  sudo -u "$TARGET_USER" -H fish -lc 'for c in fd bat rg uv node bun cargo pipx podman; command -q $c; or exit 1; end'
}
chk_flathub()      { sudo -u "$TARGET_USER" -H flatpak remotes --user | grep -q flathub; }
chk_cloud_tools()  { rclone version && command -v mount.davfs && dpkg -s gvfs-backends; }
chk_whitesur() {
  [[ -d /usr/share/themes/WhiteSur-Dark && -d /usr/share/icons/WhiteSur-dark && -d /usr/share/icons/WhiteSur-cursors ]] &&
    grep -q WhiteSur-Dark /etc/lightdm/lightdm-gtk-greeter.conf
}
chk_no_libreoffice() { ! dpkg -l 'libreoffice*' 2>/dev/null | grep -q '^ii'; }

readonly CHECKS=(
  "chk_sid|Debian sid"
  "chk_rtx5090|nvidia-smi sees RTX 5090"
  "chk_open_module|open kernel module"
  "chk_dkms|dkms lists nvidia"
  "chk_lactd|lactd enabled+active"
  "chk_lightdm|lightdm enabled"
  "chk_graphical|graphical.target default"
  "chk_fish_shell|fish login shell"
  "chk_cli_tools|CLI tools in fish"
  "chk_flathub|flathub user remote"
  "chk_cloud_tools|cloud mount tools"
  "chk_whitesur|WhiteSur dark suite"
  "chk_no_libreoffice|no LibreOffice"
)

# Prints PASS/FAIL per check; returns the number of failures (capped at 255 by the shell).
verify() {
  local entry fails=0
  for entry in "${CHECKS[@]}"; do
    if "${entry%%|*}" >/dev/null 2>&1; then log "PASS  ${entry#*|}"; else log "FAIL  ${entry#*|}"; fails=$((fails + 1)); fi
  done
  return "$fails"
}
