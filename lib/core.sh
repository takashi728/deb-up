# shellcheck shell=bash
# Effect interpreter and checkpoints. Phases describe effects through x / put_file / as_user /
# apt_* / fail; this file decides what they mean: run them, or print them under --dry-run.
# Reads (grep, getent, dpkg-query, curl GETs) run directly in both modes: a plan needs facts.

readonly STATE_DIR=/var/lib/postinstall-sid
readonly STATE=$STATE_DIR/state
# shellcheck disable=SC2034 # used by the entrypoint
readonly LOG=/var/log/postinstall-sid.log

log() { printf '[%(%F %T)T] %s\n' -1 "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }
dry() { (( DRY_RUN )); }

# Run a command, or print it.
x() {
  if dry; then printf '+'; printf ' %q' "$@"; echo; else "$@"; fi
}

# Abort, or record that the real run would abort and keep planning.
fail() {
  if dry; then log "! would abort: $*"; else die "$*"; fi
}

# Write stdin to <dest> atomically; with <owner>, the file and its directory belong to that user.
put_file() { # dest [owner]
  local dest=$1 owner=${2:-} content tmp
  content=$(cat; echo .); content=${content%.}
  if dry; then
    printf '+ write %s%s\n' "$dest" "${owner:+ (owner $owner)}"
    printf '%s' "$content" | sed 's/^/|   /'
    return
  fi
  if [[ -n $owner ]]; then sudo -u "$owner" mkdir -p "$(dirname "$dest")"; else mkdir -p "$(dirname "$dest")"; fi
  tmp=$(mktemp "$dest.XXXXXX")
  printf '%s' "$content" >"$tmp"
  chmod 644 "$tmp"
  if [[ -n $owner ]]; then chown "$owner:" "$tmp"; fi
  mv -f "$tmp" "$dest"
}

# Contents of <file>, or nothing if it does not exist (for read-transform-write).
read_or_empty() { cat "$1" 2>/dev/null || true; }
# Contents of a file that must exist; a dry run on a foreign host gets nothing instead of failing.
read_src() { if dry; then read_or_empty "$1"; else cat "$1"; fi; }

as_user() { # script
  x sudo -u "$TARGET_USER" -H bash -euo pipefail -c "cd ~ && $1"
}
apt_get()     { x env DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold "$@"; }
apt_install() { apt_get install --no-install-recommends "$@"; }
in_dir()      { (cd "$1" && shift && "$@" </dev/null); }
debconf_preseed() { printf '%s\n' "$1" | debconf-set-selections; }
user_home()   { getent passwd "$1" | cut -d: -f6; }

phase_done() { [[ -f $STATE ]] && grep -qx "$1" "$STATE"; }
run_phase() {
  if (( !RESET )) && phase_done "$1"; then log "skip  $1 (done)"; return; fi
  log "=== phase: $1"
  "phase_$1"
  if ! dry; then echo "$1" >>"$STATE"; fi
}
