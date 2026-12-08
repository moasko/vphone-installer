#!/usr/bin/env bash
# Inventaire, dans une distribution WSL, de ce qui existe déjà pour vphone (lu par l'assistant).
# Ne modifie rien. Une ligne "clé=valeur" par information.
#
#   probe.sh detect   outils, iPhone(s) en construction, firmwares en cache, sudo, build en cours
#   probe.sh status   suivi d'un build déjà lancé : en cours ?, état des VM, fin du journal
mode=${1:-detect}
DEV=$HOME/vphone-setup-work/devices

busy() { pgrep -f '[c]reate-vm.sh|[s]etup/setup.sh|[v]phone-build.sh' >/dev/null && echo 1 || echo 0; }
ours() { pgrep -f '[v]phone-build.sh' >/dev/null && echo 1 || echo 0; }
vms() {
  local d
  for d in "$DEV"/*/; do
    [ -e "$d/Disk.img" ] || continue
    echo "vm=$(basename "$d"):$(tr '\n' ',' < "$d/.create-state" 2>/dev/null)"
  done
}

if [ "$mode" = status ]; then
  echo "busy=$(busy)"
  echo "ours=$(ours)"
  vms
  log=$(ls -t "$HOME"/*.log "$DEV"/*/.runs-*/*.log 2>/dev/null | head -1)
  if [ -n "$log" ]; then
    echo "log=$log"
    tail -n 40 "$log" | sed 's/^/tail=/'
  fi
  exit 0
fi

echo "user=$(id -un)"
[ -d "$HOME/vphone-linux/.git" ] && echo "repo=$(git -C "$HOME/vphone-linux" describe --tags --always 2>/dev/null || echo 1)"
[ -x "$HOME/vphone-linux/qemu/build/qemu-system-aarch64" ] && echo "qemu=1"
ls "$HOME"/vphone-linux/linux-create/.build/out/out/Products/Release-linux-*/vphone-cli >/dev/null 2>&1 && echo "cli=1"
[ -f "$HOME/vphone-linux/.build/linux-apfs-rw/apfs.ko" ] && echo "apfs=1"
sudo -n true 2>/dev/null && echo "sudo=1"
vms
for f in "$HOME"/.cache/vphone/*.ipsw; do [ -s "$f" ] && echo "cache=$(basename "$f")"; done
echo "busy=$(busy)"
echo "ours=$(ours)"
