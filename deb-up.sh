#!/usr/bin/env bash
# deb-up.sh — Debian Testing netinst -> Sid + minimal XFCE + RTX 5090 (.run, open modules).
# See spec.md / README.md. Two stages separated by a reboot; phases are checkpointed and resumable.
# Layout: lib/pure.sh (pure core) · lib/core.sh (effect interpreter) · lib/net.sh · lib/phases/* · files/
set -Eeuo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
readonly ROOT FILES=$ROOT/files
# shellcheck source-path=SCRIPTDIR
source "$ROOT/lib/pure.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/lib/net.sh"
source "$ROOT/lib/verify.sh"
source "$ROOT/lib/phases/system.sh"
source "$ROOT/lib/phases/nvidia.sh"
source "$ROOT/lib/phases/desktop.sh"
source "$ROOT/lib/phases/user.sh"
source "$ROOT/lib/phases/theme.sh"

readonly STAGE1=(preflight sid_switch build_prereqs stage1_done)
readonly STAGE2=(nvidia_driver xfce apps flatpak lact cloud devtools fish whitesur finalize)

usage() {
  echo "Usage: $0 [--user NAME] [--nvidia-version VER] [--no-32bit] [--stage 1|2] [--reset-state] [--dry-run]"
}

# argv -> config globals, frozen right after (readonly) so nothing downstream can mutate them.
parse_args() {
  TARGET_USER=${SUDO_USER:-$(id -un)} NVIDIA_VERSION="" WITH_32BIT=1 STAGE="" RESET=0 DRY_RUN=0
  while (($#)); do
    case $1 in
      --user) TARGET_USER=${2:?}; shift 2 ;;
      --nvidia-version) NVIDIA_VERSION=${2:?}; shift 2 ;;
      --no-32bit) WITH_32BIT=0; shift ;;
      --stage) STAGE=${2:?}; [[ $STAGE == [12] ]] || die "--stage must be 1 or 2"; shift 2 ;;
      --reset-state) RESET=1; shift ;;
      --dry-run) DRY_RUN=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage; die "unknown argument: $1" ;;
    esac
  done
  if [[ -z $STAGE ]]; then
    if (( RESET )); then STAGE=1; else STAGE=$(read_or_empty "$STATE" | stage_from_state); fi
  fi
}

main() {
  parse_args "$@"
  # Non-root: re-run the same command through sudo (asks for the password), keeping the target user.
  if ! dry && (( EUID != 0 )); then
    command -v sudo >/dev/null || die "sudo is not installed; run Stage 1 as root once (su -), it installs sudo"
    log "not root; re-running with sudo"
    exec sudo --preserve-env=GITHUB_TOKEN -- "$ROOT/deb-up.sh" --user "$TARGET_USER" "$@"
  fi
  readonly TARGET_USER NVIDIA_VERSION WITH_32BIT STAGE RESET DRY_RUN

  [[ -n $TARGET_USER && $TARGET_USER != root ]] || die "target user unresolved or root; pass --user NAME"
  local uid
  uid=$(getent passwd "$TARGET_USER" | cut -d: -f3) || die "user $TARGET_USER does not exist"
  regular_uid "$uid" || die "user $TARGET_USER has UID $uid (need a regular user, 1000-65533)"

  local -a phases=("${STAGE1[@]}")
  [[ $STAGE == 2 ]] && phases=("${STAGE2[@]}")

  if dry; then
    log "DRY RUN: stage $STAGE, user $TARGET_USER; commands are printed, not run"
  else
    mkdir -p "$STATE_DIR"
    if (( RESET )); then rm -f "$STATE" "$STATE_DIR/stage1-boot-id"; fi
    touch "$STATE" "$LOG"
    exec > >(tee -a "$LOG") 2>&1
    trap 'log "FAILED at line $LINENO: $BASH_COMMAND"' ERR
    log "postinstall-sid: stage $STAGE, user $TARGET_USER"
  fi

  local p
  for p in "${phases[@]}"; do run_phase "$p"; done
  if [[ $STAGE == 2 ]] && ! dry; then
    local fails=0
    verify || fails=$?
    if (( fails )); then log "$fails check(s) failed; see $LOG"; else log "All checks passed."; fi
    log "Done. Reboot to start LightDM + XFCE."
  fi
}

main "$@"
