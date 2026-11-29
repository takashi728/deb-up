# shellcheck shell=bash
# Stage 2: WhiteSur dark GTK theme, icons and cursors, applied to XFCE, GTK 3/4 and LightDM.

readonly THEME_PKGS=(sassc optipng libglib2.0-dev-bin libxml2-utils gtk2-engines-murrine gtk2-engines-pixbuf)
readonly WS_GTK=/tmp/whitesur-gtk WS_ICONS=/tmp/whitesur-icons WS_CURSORS=/tmp/whitesur-cursors

phase_whitesur() {
  apt_install "${THEME_PKGS[@]}"
  x rm -rf "$WS_GTK" "$WS_ICONS" "$WS_CURSORS"
  x git clone --depth=1 https://github.com/vinceliuice/WhiteSur-gtk-theme.git "$WS_GTK"
  x git clone --depth=1 https://github.com/vinceliuice/WhiteSur-icon-theme.git "$WS_ICONS"
  x git clone --depth=1 https://github.com/vinceliuice/WhiteSur-cursors.git "$WS_CURSORS"
  x chmod -R a+rX "$WS_GTK"

  x in_dir "$WS_GTK" ./install.sh -d /usr/share/themes -c Dark
  # upstream refuses --libadwaita under sudo; it writes ~/.config/gtk-4.0 for the user
  # shellcheck disable=SC2016 # $$ expands in the user's shell
  as_user 'cp -r /tmp/whitesur-gtk /tmp/whitesur-gtk-user-$$ && cd /tmp/whitesur-gtk-user-$$ && ./install.sh -l -c Dark </dev/null; rm -rf /tmp/whitesur-gtk-user-$$'
  x in_dir "$WS_ICONS" ./install.sh -d /usr/share/icons
  x rm -rf /usr/share/icons/WhiteSur-cursors
  x cp -pr "$WS_CURSORS/dist" /usr/share/icons/WhiteSur-cursors

  local home xf f
  home=$(user_home "$TARGET_USER")
  xf=$home/.config/xfce4/xfconf/xfce-perchannel-xml
  for f in xsettings.xml xfwm4.xml; do
    if [[ -f $xf/$f ]]; then x cp -a "$xf/$f" "$xf/$f.bak"; fi
    put_file "$xf/$f" "$TARGET_USER" <"$FILES/$f"
  done
  put_file "$home/.config/gtk-3.0/settings.ini" "$TARGET_USER" <"$FILES/gtk-settings.ini"
  put_file "$home/.config/gtk-4.0/settings.ini" "$TARGET_USER" <"$FILES/gtk-settings.ini"
  profile_add gtk-theme 'export GTK_THEME=WhiteSur-Dark'

  put_file /etc/lightdm/lightdm-gtk-greeter.conf <"$FILES/lightdm-gtk-greeter.conf"
  x rm -rf "$WS_GTK" "$WS_ICONS" "$WS_CURSORS"
}
