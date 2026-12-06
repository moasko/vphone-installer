#!/usr/bin/env bash
# Fixes vphone-installer applies on top of the pinned vphone-linux checkout for WSL2.
# Every fix is idempotent and checks that the code it changes is still the code it expects:
# when upstream changes it, the fix stops with a clear message instead of guessing.
#
#   fixes.sh <vphone-linux checkout>                  apply the source fixes
#   fixes.sh --repair-kernel <vphone-linux checkout>  repair a half-built WSL kernel tree
#
# Each fix below is a candidate for an upstream pull request; drop it here once merged.
set -euo pipefail

REPAIR=0
if [ "${1:-}" = --repair-kernel ]; then REPAIR=1; shift; fi
SRC=${1:?usage: fixes.sh [--repair-kernel] <vphone-linux checkout>}

# ----------------------------------------------------------------------------------------------
# Fix 1 - setup.sh: on WSL, always build linux-apfs-rw against the Microsoft kernel tree.
# Upstream only does so when /lib/modules/<release>/build is missing. On WSL that path can exist
# (a stub or a distro package for another kernel), and the module then builds against the wrong
# headers: it does not load (vermagic/CRC mismatch) and the iOS 27 fw patch step fails.
fix_apfs_on_wsl() {
  local f=$SRC/setup/setup.sh
  local old='if is_wsl && [ ! -e "/lib/modules/$(uname -r)/build" ]; then'
  local new='if is_wsl; then'
  if grep -qxF "  $new" "$f"; then
    echo "fix 1 (apfs on WSL): already applied"; return 0
  fi
  local n; n=$(grep -cF "$old" "$f" || true)
  [ "$n" = 1 ] || { echo "fix 1 (apfs on WSL): setup.sh changed upstream ($n matches): review the fix" >&2; return 1; }
  python3 - "$f" "$old" "$new" <<'PY'
import pathlib, sys
p, old, new = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
p.write_text(p.read_text().replace(old, new, 1))
PY
  echo "fix 1 (apfs on WSL): applied"
}

# ----------------------------------------------------------------------------------------------
# Fix 2 - the WSL kernel tree (tools/wsl-kernel-tree.sh). When its first build is interrupted
# (window closed, WSL shut down by Windows), net/wireless/shipped-certs.c is left truncated and
# every later build fails on it; the script never rebuilds a tree without Module.symvers either.
# Remove the generated file and finish the build with the same flags as the script.
repair_kernel() {
  local k
  for k in "$SRC"/.build/wsl-kernel-*; do
    [ -f "$k/Makefile" ] || continue
    [ -f "$k/Module.symvers" ] && { echo "fix 2 (kernel tree): $k is complete"; continue; }
    echo "fix 2 (kernel tree): finishing $k"
    rm -f "$k/net/wireless/shipped-certs.c" "$k/net/wireless/shipped-certs.o"
    make -C "$k" CC=gcc-13 HOSTCC=gcc-13 HOSTCFLAGS="-Wno-error=discarded-qualifiers" \
      -j"$(nproc)" LOCALVERSION= vmlinux modules
  done
}

if [ "$REPAIR" = 1 ]; then
  repair_kernel
else
  fix_apfs_on_wsl
fi
