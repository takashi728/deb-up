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
