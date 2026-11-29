# shellcheck shell=bash
# Stage 2: user-space toolchains and the fish shell, all owned by TARGET_USER.

phase_devtools() {
  local nvm_tag
  nvm_tag=$(latest_nvm_tag)
  [[ $nvm_tag == v* ]] || fail "could not resolve latest nvm tag"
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

# Add a marked block to the user's ~/.profile once.
profile_add() { # marker content
  local f
  f="$(user_home "$TARGET_USER")/.profile"
  read_or_empty "$f" | profile_block "$1" "$2" | put_file "$f" "$TARGET_USER"
}

phase_fish() {
  x chsh -s /usr/bin/fish "$TARGET_USER"
  as_user 'mkdir -p ~/.local/bin
    ln -sfn /usr/bin/fdfind ~/.local/bin/fd
    ln -sfn /usr/bin/batcat ~/.local/bin/bat'
  put_file "$(user_home "$TARGET_USER")/.config/fish/conf.d/10-user-paths.fish" "$TARGET_USER" \
    <"$FILES/10-user-paths.fish"
  # shellcheck disable=SC2016 # $HOME/$PATH expand at login, not here
  profile_add paths 'export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.bun/bin:$PATH"'
}
