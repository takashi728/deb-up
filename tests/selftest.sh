#!/usr/bin/env bash
# Offline tests for the parsing helpers; set LIVE=1 to also hit NVIDIA/GitHub.
set -euo pipefail
# shellcheck source=../postinstall-sid-xfce.sh
source "$(dirname "$0")/../postinstall-sid-xfce.sh"
set +e
fail=0
eq() { if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }

eq nvidia_lookup "$(printf '%s\n' '{"IDS":[{"downloadInfo":{"DisplayVersion":"620.73.04"}}]}' \
  '{"IDS":[{"downloadInfo":{"DisplayVersion":"615.78.08"}}]}' | pick_nvidia_from_lookup)" 620.73.04
eq nvidia_listing "$(printf "<a href='580.95.05/'>x</a><a href='620.73.04/'>y</a><a href='620.9.1/'>z</a><a href='../'>" \
  | nvidia_versions_from_listing | head -n1)" 620.73.04
lact='{"assets":[
 {"name":"lact-headless-0.10.1-0.amd64.debian-13.deb","browser_download_url":"H"},
 {"name":"lact-0.10.1-0.amd64.ubuntu-2404.deb","browser_download_url":"U"},
 {"name":"lact-0.10.1-0.amd64.debian-12.deb","browser_download_url":"D12"},
 {"name":"lact-0.10.1-0.amd64.debian-13.deb","browser_download_url":"D13"}]}'
eq lact_asset "$(pick_lact_asset <<<"$lact")" D13
eq kernel_gcc "$(kernel_gcc_major <<<'Linux version 6.17.8-amd64 (debian-kernel@lists.debian.org) (x86_64-linux-gnu-gcc-15 (Debian 15.2.0-7) 15.2.0, GNU ld 2.45)')" 15
eq kernel_gcc_alt "$(kernel_gcc_major <<<'Linux version 6.1.0 (root@x) (gcc version 12.2.0 (Debian 12.2.0-14))')" 12

if [[ ${LIVE:-0} == 1 ]]; then
  svc='https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&languageCode=1033&psid=133&pfid=1075&osID=12&isWHQL=0&dltype=-1&dch=0&upCRD=null&ctk=null&numberOfResults=1'
  echo "live nvidia: $({ curl -fsSL "$svc&beta=0&qnf=0&sort1="; curl -fsSL "$svc&beta=null&qnf=1&sort1=1"; } | pick_nvidia_from_lookup)"
  echo "live lact:   $(curl -fsSL https://api.github.com/repos/ilya-zlobintsev/LACT/releases/latest | pick_lact_asset)"
fi
exit $fail
