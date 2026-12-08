#!/usr/bin/env bash
# vphone-installer backend: runs inside the dedicated WSL2 distro as the build user and turns it
# into a finished iPhone VM folder on a Windows drive, with no question asked.
#
#   vphone-build.sh --out /mnt/g/vphone/vm --status-dir /mnt/g/vphone/logs \
#                   [--ipsw /mnt/.../iPhone17,3_27.0.1_24A446_Restore.ipsw] \
#                   [--cloudos /mnt/.../cloudOS-23E5207q.ipsw]
#
# Re-runnable: every stage skips what is already done (vphone-linux's own scripts keep state),
# so a re-run after a reboot, a crash or a closed window resumes where it stopped.
#
# Progress protocol (read by the Windows GUI): build.log in --status-dir gets every line of
# output; lines starting with "@@" are for the GUI:
#   @@STAGE <key>        a stage of this script starts
#   @@DONE <vm folder>   finished
#   @@FAILED <message>   stopped; a re-run resumes
set -uo pipefail

# ---------------------------------------------------------------- settings --
# Pinned upstream: a tag that is known to build. Bump together with fixes.sh.
VPHONE_LINUX_REPO=${VPHONE_LINUX_REPO:-https://github.com/YahiaAngelo/vphone-linux.git}
VPHONE_LINUX_REF=${VPHONE_LINUX_REF:-v0.6}
DEVICE=${DEVICE:-iPhone17,3}
IOS=${IOS:-27.0.1}
VM_NAME=${VM_NAME:-ios27}
SCALE=${SCALE:-2}
CREATE_ATTEMPTS=${CREATE_ATTEMPTS:-3}

OUT= STATUS_DIR= IPSW= CLOUDOS=
while [ $# -gt 0 ]; do
  case $1 in
    --out)        OUT=$2; shift ;;
    --status-dir) STATUS_DIR=$2; shift ;;
    --ipsw)       IPSW=$2; shift ;;
    --cloudos)    CLOUDOS=$2; shift ;;
    --name)       VM_NAME=$2; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac; shift
done
[ -n "$OUT" ] && [ -n "$STATUS_DIR" ] || { echo "usage: $0 --out DIR --status-dir DIR [--ipsw F] [--cloudos F]" >&2; exit 2; }

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$HOME/vphone-linux
CACHE=$HOME/.cache/vphone
DEVICES=$HOME/vphone-setup-work/devices
VM=$DEVICES/$VM_NAME
mkdir -p "$STATUS_DIR" "$CACHE"
LOG=$STATUS_DIR/build.log
LOCK=$HOME/.vphone-build.lock

# Everything below goes to the log the GUI reads (and to stdout for a terminal run).
exec > >(tee -a "$LOG") 2>&1

exec 9>"$LOCK"
if ! flock -n 9; then
  echo "@@FAILED another build is already running in this distro"
  exit 3
fi

stage() { echo "@@STAGE $1"; printf '\033[1;34m==>\033[0m [%s] %s\n' "$(date '+%H:%M:%S')" "$2"; }
fail()  { echo "@@FAILED $*"; exit 1; }

# Tools already built by an earlier run (of this script or of setup.sh by hand)?
tools_ready() {
  [ -x "$SRC/qemu/build/qemu-system-aarch64" ] || return 1
  ls "$SRC"/linux-create/.build/out/out/Products/Release-linux-*/vphone-cli >/dev/null 2>&1 || return 1
  local ko=$SRC/.build/linux-apfs-rw/apfs.ko
  [ -f "$ko" ] || return 1
  # apfs.ko must match the running WSL kernel (a WSL update changes it: then setup.sh rebuilds).
  [ "$(modinfo -F vermagic "$ko" 2>/dev/null | cut -d' ' -f1)" = "$(uname -r)" ]
}
# A build started by hand (setup.sh / create-vm.sh in a terminal) must not run twice at once.
wait_foreign() { # wait_foreign <pgrep pattern> <what>
  local n=0
  while pgrep -f "$1" >/dev/null; do
    [ "$n" -eq 0 ] && echo "waiting for the $2 already running in this distro to finish"
    n=$((n + 1)); sleep 60
  done
}

# ------------------------------------------------------------------ sources --
stage sources "Fetching vphone-linux $VPHONE_LINUX_REF"
if [ ! -d "$SRC/.git" ]; then
  git clone "$VPHONE_LINUX_REPO" "$SRC" || fail "could not clone $VPHONE_LINUX_REPO (network?)"
fi
if tools_ready; then
  # An existing, built checkout is kept as it is (with the user's own changes): its tools and
  # VMs belong to that version.
  echo "reusing $SRC as it is ($(git -C "$SRC" describe --tags --always 2>/dev/null)): tools already built"
elif [ "$(git -C "$SRC" describe --tags --exact-match 2>/dev/null)" != "$VPHONE_LINUX_REF" ]; then
  git -C "$SRC" fetch --tags origin || fail "could not fetch vphone-linux tags"
  # fixes.sh edits tracked files: stash them so the checkout of the pin is clean.
  git -C "$SRC" stash -q 2>/dev/null || true
  git -C "$SRC" checkout -q "$VPHONE_LINUX_REF" || fail "tag $VPHONE_LINUX_REF not found"
fi

# -------------------------------------------------------------------- fixes --
stage fixes "Applying the vphone-installer fixes for WSL"
bash "$HERE/fixes.sh" "$SRC" || fail "a fix could not be applied (see above)"

# -------------------------------------------------------------------- setup --
# Dependencies, Swift, Rust, QEMU, the WSL kernel tree for linux-apfs-rw... (1-2 h, once).
stage setup "Building the tools (once; 1-2 hours)"
wait_foreign '[s]etup/setup.sh' 'setup.sh'
run_setup() { ( cd "$SRC" && ./setup/setup.sh -y ); }
if tools_ready; then
  echo "tools already built: setup.sh skipped"
elif ! run_setup; then
  # Known failure: an interrupted kernel build leaves a broken generated certificate file.
  # Remove it, finish the kernel build the way tools/wsl-kernel-tree.sh does, then retry.
  echo "setup.sh failed: retrying once after repairing the WSL kernel tree"
  bash "$HERE/fixes.sh" --repair-kernel "$SRC" || true
  run_setup || fail "setup.sh failed twice (see the log above)"
fi

# ----------------------------------------------------------------- firmware --
# Firmware the user already has on Windows is copied into the cache instead of downloaded.
stage firmware "Preparing the Apple firmware"
seed() { # seed <windows copy> <cache name>
  local from=$1 to=$CACHE/$2
  [ -n "$from" ] && [ -s "$from" ] || return 0
  if [ -s "$to" ] && [ "$(stat -c %s "$to")" = "$(stat -c %s "$from")" ]; then return 0; fi
  echo "copying $(basename "$from") into the cache ($(( $(stat -c %s "$from") / 1048576 )) MiB)"
  cp -f "$from" "$to.part" && mv -f "$to.part" "$to"
}
[ -z "$IPSW" ] || seed "$IPSW" "$(basename "$IPSW")"
if [ -n "$CLOUDOS" ]; then
  # create-vm.sh names the cloudOS file after vphone-cli's catalog (e.g. cloudOS-26.4.ipsw, not
  # the name Apple's URL gives it): ask the catalog, the same way create-vm.sh does.
  VC=$(find "$SRC/linux-create/.build" -type f -name vphone-cli -perm -u+x -path '*Release*' 2>/dev/null | head -1)
  pair_cloudos=$(python3 "$SRC/setup/lib/json_query.py" find "$DEVICE" "$IOS" 2>/dev/null | cut -f2)
  cname=
  if [ -n "$VC" ] && [ -n "$pair_cloudos" ]; then
    cname=$(python3 "$SRC/setup/lib/get-firmware.py" "$VC" "$DEVICE" "$IOS" "$pair_cloudos" 2>/dev/null |
            sed -n 2p | cut -f1 || true)
  fi
  if [ -n "$cname" ]; then
    seed "$CLOUDOS" "$cname"
  else
    echo "could not resolve the cloudOS cache name: it will be downloaded from Apple instead"
  fi
fi

# ---------------------------------------------------------------- create-vm --
# Download (what is missing), GPU driver, firmware patch, restore, CFW and first boot.
# create-vm.sh keeps a state file per VM, so each attempt resumes after the last good step.
stage create "Building the iPhone (several hours, mostly waiting)"
wait_foreign '[c]reate-vm.sh' 'create-vm.sh'
cpus=$(nproc)
smp=$(( cpus > 2 ? cpus - 2 : 1 )); [ "$smp" -le 8 ] || smp=8
attempt=0 rc=1
while [ "$attempt" -lt "$CREATE_ATTEMPTS" ] && [ "$rc" -ne 0 ]; do
  attempt=$((attempt + 1))
  if [ "$attempt" -gt 1 ]; then
    echo "create-vm.sh failed (rc $rc): attempt $attempt of $CREATE_ATTEMPTS in 30 s"
    ( cd "$SRC" && ./setup/start-vm.sh --stop "$VM_NAME" ) >/dev/null 2>&1 || true
    sleep 30
  fi
  ( cd "$SRC" && WINDOW=0 SMP=$smp LP_NUM_THREADS=2 ./setup/create-vm.sh \
      --device "$DEVICE" --ios "$IOS" --scale "$SCALE" --name "$VM_NAME" -y )
  rc=$?
done
[ "$rc" -eq 0 ] || fail "create-vm.sh failed $CREATE_ATTEMPTS times (see the log above)"

# --------------------------------------------------------------------- stop --
stage stop "Shutting the iPhone down in WSL"
( cd "$SRC" && ./setup/start-vm.sh --stop "$VM_NAME" ) || true
for _ in $(seq 1 120); do
  pgrep -f "file=$VM/Disk.img" >/dev/null || break
  sleep 5
done
pgrep -f "file=$VM/Disk.img" >/dev/null && fail "the VM did not shut down; close it and re-run"

# --------------------------------------------------------------------- copy --
# Only what vphone-windows needs: the restore trees and run logs stay in WSL (several GB).
stage copy "Copying the phone folder to Windows"
DEST=$OUT/$VM_NAME
TMP=$OUT/.$VM_NAME.copy
mkdir -p "$OUT"
if [ -e "$DEST/Disk.img" ] && [ "$DEST/Disk.img" -nt "$VM/Disk.img" ]; then
  echo "already copied: $DEST"
else
  rm -rf "$TMP"; mkdir -p "$TMP"
  for f in "$VM"/* "$VM"/.create-state; do
    [ -e "$f" ] || continue
    case $(basename "$f") in
      *_Restore|*_Restore.incomplete-*|FirmwareOriginals*|.runs-*) continue ;;
    esac
    cp -r --sparse=always "$f" "$TMP/" || fail "copy failed: $f (disk full?)"
  done
  sync
  rm -rf "$DEST.old"; [ ! -e "$DEST" ] || mv "$DEST" "$DEST.old"
  mv "$TMP" "$DEST" || fail "could not move $TMP to $DEST"
  rm -rf "$DEST.old"
fi
for f in Disk.img nvram.bin ecid config.plist SEPStorage; do
  [ -s "$DEST/$f" ] || fail "the copied folder has no $f"
done

echo "@@DONE $DEST"
