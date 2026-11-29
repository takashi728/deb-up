# shellcheck shell=bash
# Pure functions: inputs are arguments and stdin, output is stdout and the exit status.
# Nothing here reads globals, touches files, or runs commands with side effects.

# Highest of the NVIDIA Production / New Feature branches (lookup-service JSON docs on stdin).
pick_nvidia_from_lookup() {
  jq -r '.IDS[0].downloadInfo.DisplayVersion // empty' | sort -V | tail -n1
}

# Version directories from the download.nvidia.com listing (HTML on stdin), newest first.
nvidia_versions_from_listing() {
  grep -oE "href='[0-9]+\.[0-9]+(\.[0-9]+)?/'" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | sort -uVr
}

# Is <version> new enough for Blackwell (>= 570)?
nvidia_supports_blackwell() {
  [[ $1 =~ ^[0-9]+ ]] && (( BASH_REMATCH[0] >= 570 ))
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

# CC=... override when the kernel's GCC major differs from the default gcc's, else nothing.
gcc_cc_override() { # kernel_major default_major
  if [[ -n $1 && $1 != "$2" ]]; then echo "CC=/usr/bin/gcc-$1"; fi
}

# NVIDIA .run installer flags, one per line. libglvnd comes from Debian (libglvnd-dev), so
# --install-libglvnd is deliberately absent: it would overwrite dpkg-owned files.
nvidia_installer_args() { # with_32bit(0|1)
  printf '%s\n' --silent --kernel-module-type=open --dkms --no-x-check --no-nouveau-check --no-runlevel-check
  if (( $1 )); then echo --install-compat32-libs; else echo --no-install-compat32-libs; fi
}

# /etc/default/grub on stdin -> same file with <param> in GRUB_CMDLINE_LINUX_DEFAULT (idempotent).
grub_add_param() { # param
  awk -v p="$1" '
    /^GRUB_CMDLINE_LINUX_DEFAULT="/ && /"[[:space:]]*$/ && index($0, p) == 0 {
      sub(/"[[:space:]]*$/, "")
      $0 = ($0 ~ /="$/) ? $0 p "\"" : $0 " " p "\""
    }
    { print }'
}

# /etc/fuse.conf on stdin -> with user_allow_other enabled.
fuse_allow_other() {
  sed -E 's/^#[[:space:]]*user_allow_other/user_allow_other/'
}

# File on stdin -> same file with a marked block appended once (idempotent).
profile_block() { # marker content
  local m="# >>> postinstall-sid: $1 >>>" body
  body=$(cat; echo .); body=${body%.}
  printf '%s' "$body"
  if [[ $body != *"$m"* ]]; then printf '\n%s\n%s\n# <<< postinstall-sid: %s <<<\n' "$m" "$2" "$1"; fi
}

# Every preflight problem, one per line; no output means OK.
preflight_errors() { # arch avail_gb net_ok(0|1) installed_conflicting_pkg...
  local arch=$1 avail=$2 net=$3; shift 3
  [[ $arch == amd64 ]] || echo "amd64 required (got '${arch:-unknown}')"
  (( ${avail:-0} >= 15 )) || echo "need >= 15 GB free on /, have ${avail:-0} GB"
  (( net )) || echo "no network (deb.debian.org:443 unreachable)"
  local p
  for p in "$@"; do echo "APT package $p is installed; purge it first (conflicts with the .run installer)"; done
}

# State file contents on stdin -> the stage to run next.
stage_from_state() {
  if grep -qx stage1_done; then echo 2; else echo 1; fi
}

# Is <uid> a regular (non-system, non-nobody) user?
regular_uid() {
  [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 1000 && $1 < 65534 ))
}
