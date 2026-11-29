# shellcheck shell=bash
# Stage 2: NVIDIA .run driver with open kernel modules (RTX 5090 / Blackwell).

readonly NV_DIR=/opt/nvidia-installer

sha256_ok() { (cd "$1" && sha256sum -c "$2.sha256sum"); } # dir run_file

phase_nvidia_driver() {
  local boot stage1_boot
  boot=$(read_or_empty /proc/sys/kernel/random/boot_id)
  stage1_boot=$(read_or_empty "$STATE_DIR/stage1-boot-id")
  if [[ -n $boot && $boot == "$stage1_boot" ]]; then
    fail "still on the Stage 1 boot; reboot into the Sid kernel first"
  fi
  if lsmod 2>/dev/null | grep -q '^nouveau'; then
    fail "nouveau is loaded; check /etc/modprobe.d/blacklist-nouveau.conf, run update-initramfs -u, reboot"
  fi
  if [[ ! -d /lib/modules/$(uname -r)/build ]]; then apt_install "linux-headers-$(uname -r)"; fi

  local kgcc cc
  kgcc=$(kernel_gcc_major 2>/dev/null </proc/version || true)
  cc=$(gcc_cc_override "$kgcc" "$(gcc -dumpversion 2>/dev/null | cut -d. -f1)")
  if [[ -n $cc ]]; then
    log "kernel built with gcc-$kgcc, default gcc differs; using gcc-$kgcc"
    apt_install "gcc-$kgcc"
  fi

  local ver run
  ver=$(resolve_nvidia_version "$NVIDIA_VERSION")
  run="NVIDIA-Linux-x86_64-$ver.run"
  log "NVIDIA driver version: $ver"
  x mkdir -p "$NV_DIR"
  if [[ ! -f $NV_DIR/$run ]]; then
    x fetch -o "$NV_DIR/$run.part" "$NV_BASE/$ver/$run"
    x mv "$NV_DIR/$run.part" "$NV_DIR/$run"
  fi
  if x fetch -o "$NV_DIR/$run.sha256sum" "$NV_BASE/$ver/$run.sha256sum"; then
    x sha256_ok "$NV_DIR" "$run" || fail "SHA256 mismatch for $run"
  else
    log "no published .sha256sum for $ver; relying on the installer's embedded checksum"
  fi
  x sh "$NV_DIR/$run" --check || fail "embedded integrity check failed for $run"
  x chmod +x "$NV_DIR/$run"

  local -a args
  mapfile -t args < <(nvidia_installer_args "$WITH_32BIT")
  x env ${cc:+"$cc"} "$NV_DIR/$run" "${args[@]}"
}
