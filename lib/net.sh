# shellcheck shell=bash
# Network reads. Each function fetches, then hands the response to a pure parser in pure.sh.

readonly NV_BASE=https://download.nvidia.com/XFree86/Linux-x86_64
readonly NV_LOOKUP='https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&languageCode=1033&psid=133&pfid=1075&osID=12&isWHQL=0&dltype=-1&dch=0&upCRD=null&ctk=null&numberOfResults=1'
readonly CURL=(curl --fail --retry 3 --retry-delay 2 --connect-timeout 15 -sSL)

fetch() { "${CURL[@]}" "$@"; }

gh_api() { # owner/repo/path
  local auth=()
  if [[ -n ${GITHUB_TOKEN:-} ]]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
  fetch "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$1" \
    || die "GitHub API failed for $1 (rate limit? set GITHUB_TOKEN, or see https://github.com/$1)"
}

# Pinned version, else the official Unix-drivers page backend (PB, NFB), else the directory listing.
resolve_nvidia_version() { # pinned_version
  if [[ -n $1 ]]; then echo "$1"; return; fi
  local v
  v=$({ fetch "$NV_LOOKUP&beta=0&qnf=0&sort1=" || true; fetch "$NV_LOOKUP&beta=null&qnf=1&sort1=1" || true; } \
        | pick_nvidia_from_lookup 2>/dev/null || true)
  if nvidia_supports_blackwell "$v"; then echo "$v"; return; fi
  log "NVIDIA lookup service gave '${v}'; falling back to $NV_BASE/ listing" >&2
  for v in $(fetch "$NV_BASE/" | nvidia_versions_from_listing); do
    if fetch -o /dev/null -I "$NV_BASE/$v/NVIDIA-Linux-x86_64-$v.run"; then echo "$v"; return; fi
  done
  die "could not determine NVIDIA driver version; pass --nvidia-version"
}

latest_lact_deb_url() { gh_api ilya-zlobintsev/LACT/releases/latest | pick_lact_asset; }
latest_nvm_tag()      { gh_api nvm-sh/nvm/releases/latest | jq -r .tag_name; }
