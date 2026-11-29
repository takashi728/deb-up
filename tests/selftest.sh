#!/usr/bin/env bash
# Tests for lib/pure.sh: fixtures plus idempotency properties. LIVE=1 also hits NVIDIA/GitHub.
# shellcheck disable=SC2319 # `[[ ... ]]; rc name $?` reads the test status on purpose
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../lib/pure.sh
source "$here/../lib/pure.sh"

fail=0
eq() { if [[ $2 == "$3" ]]; then echo "ok   $1"; else printf 'FAIL %s\n  got:  %q\n  want: %q\n' "$1" "$2" "$3"; fail=1; fi; }
ok() { local name=$1; shift; if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fail=1; fi; }
rc() { if (( $2 == 0 )); then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; } # name status-of-previous-test
twice() { local f=$1; shift; "$f" "$@" | "$f" "$@"; } # f(f(x))

# --- parsers ---
eq nvidia_lookup "$(printf '%s\n' '{"IDS":[{"downloadInfo":{"DisplayVersion":"620.73.04"}}]}' \
  '{"IDS":[{"downloadInfo":{"DisplayVersion":"615.78.08"}}]}' | pick_nvidia_from_lookup)" 620.73.04
eq nvidia_listing "$(printf "<a href='580.95.05/'>x</a><a href='620.73.04/'>y</a><a href='620.9.1/'>z</a><a href='../'>" \
  | nvidia_versions_from_listing | head -n1)" 620.73.04
ok blackwell_yes nvidia_supports_blackwell 620.73.04
ok blackwell_no  bash -c "source '$here/../lib/pure.sh'; ! nvidia_supports_blackwell 565.77 && ! nvidia_supports_blackwell ''"
lact='{"assets":[
 {"name":"lact-headless-0.10.1-0.amd64.debian-13.deb","browser_download_url":"H"},
 {"name":"lact-0.10.1-0.amd64.ubuntu-2404.deb","browser_download_url":"U"},
 {"name":"lact-0.10.1-0.amd64.debian-12.deb","browser_download_url":"D12"},
 {"name":"lact-0.10.1-0.amd64.debian-13.deb","browser_download_url":"D13"}]}'
eq lact_asset "$(pick_lact_asset <<<"$lact")" D13
eq lact_none "$(pick_lact_asset <<<'{"assets":[]}')" ""
eq kernel_gcc "$(kernel_gcc_major <<<'Linux version 6.17.8-amd64 (debian-kernel@lists.debian.org) (x86_64-linux-gnu-gcc-15 (Debian 15.2.0-7) 15.2.0, GNU ld 2.45)')" 15
eq kernel_gcc_alt "$(kernel_gcc_major <<<'Linux version 6.1.0 (root@x) (gcc version 12.2.0 (Debian 12.2.0-14))')" 12

# --- decisions ---
eq cc_same "$(gcc_cc_override 15 15)" ""
eq cc_diff "$(gcc_cc_override 15 14)" CC=/usr/bin/gcc-15
eq cc_unknown "$(gcc_cc_override '' 14)" ""
args=$(nvidia_installer_args 0 | tr '\n' ' ')
[[ $args == *"--kernel-module-type=open --dkms"* && $args == *--no-install-compat32-libs* ]]; rc nv_args_open $?
[[ $args != *--install-libglvnd* ]]; rc nv_args_no_glvnd $?
[[ $(nvidia_installer_args 1) == *$'\n'--install-compat32-libs ]]; rc nv_args_32 $?
eq stage_fresh "$(stage_from_state </dev/null)" 1
eq stage_two "$(printf 'preflight\nstage1_done\n' | stage_from_state)" 2
eq stage_partial "$(printf 'preflight\nstage1_done_not\n' | stage_from_state)" 1
ok uid_regular regular_uid 1000
ok uid_reject bash -c "source '$here/../lib/pure.sh'; ! regular_uid 0 && ! regular_uid 999 && ! regular_uid 65534 && ! regular_uid abc"
eq preflight_ok "$(preflight_errors amd64 40 1)" ""
eq preflight_all "$(preflight_errors arm64 3 0 nvidia-driver | wc -l | tr -d ' ')" 4

# --- transforms + idempotency: f(f(x)) == f(x) ---
grub=$'GRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT="quiet"\nGRUB_CMDLINE_LINUX=""'
want=$'GRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT="quiet nvidia-drm.modeset=1"\nGRUB_CMDLINE_LINUX=""'
eq grub_add "$(grub_add_param nvidia-drm.modeset=1 <<<"$grub")" "$want"
eq grub_idem "$(twice grub_add_param nvidia-drm.modeset=1 <<<"$grub")" "$want"
eq grub_empty "$(grub_add_param p=1 <<<'GRUB_CMDLINE_LINUX_DEFAULT=""')" 'GRUB_CMDLINE_LINUX_DEFAULT="p=1"'
eq grub_untouched "$(grub_add_param p=1 <<<'GRUB_CMDLINE_LINUX="x"')" 'GRUB_CMDLINE_LINUX="x"'
eq fuse "$(fuse_allow_other <<<$'#mount_max = 1000\n#user_allow_other')" $'#mount_max = 1000\nuser_allow_other'
eq fuse_idem "$(twice fuse_allow_other <<<'# user_allow_other')" user_allow_other
prof=$'# ~/.profile\nexport X=1\n'
once=$(profile_block paths 'export P=1' <<<"$prof")
[[ $once == "$prof"* && $once == *'export P=1'* ]]; rc profile_keeps $?
eq profile_idem "$(printf '%s\n' "$once" | profile_block paths 'export P=1')" "$once"
eq profile_empty "$(profile_block m c </dev/null)" $'\n# >>> postinstall-sid: m >>>\nc\n# <<< postinstall-sid: m <<<'

# --- purity guard: lib/pure.sh must not perform effects ---
# file redirects (> /path, > "$var") or effectful commands outside comments
! grep -v '^[[:space:]]*#' "$here/../lib/pure.sh" |
  grep -nE ">[[:space:]]*[\"']?[\$/~]|(^|[^[:alnum:]_-])(rm|mv|cp|apt-get|systemctl|curl|wget|sudo|chmod|chown|mkdir|tee|touch)[[:space:]]"
rc pure_has_no_effects $?

if [[ ${LIVE:-0} == 1 ]]; then
  svc='https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&languageCode=1033&psid=133&pfid=1075&osID=12&isWHQL=0&dltype=-1&dch=0&upCRD=null&ctk=null&numberOfResults=1'
  echo "live nvidia: $({ curl -fsSL "$svc&beta=0&qnf=0&sort1="; curl -fsSL "$svc&beta=null&qnf=1&sort1=1"; } | pick_nvidia_from_lookup)"
  echo "live lact:   $(curl -fsSL https://api.github.com/repos/ilya-zlobintsev/LACT/releases/latest | pick_lact_asset)"
fi
exit $fail
