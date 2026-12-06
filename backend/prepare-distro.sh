#!/usr/bin/env bash
# Runs once as root in the freshly installed build distro: a build user that never needs a
# password (setup.sh and create-vm.sh call sudo many times, unattended), systemd (udev rules
# and vhost_vsock need it) and that user as the default one. The distro is dedicated to
# building the phone, so password-less sudo there does not touch the user's own distros.
set -euo pipefail
USER_NAME=${1:-vphone}

if ! id "$USER_NAME" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "$USER_NAME"
fi
echo "$USER_NAME ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/$USER_NAME"
chmod 440 "/etc/sudoers.d/$USER_NAME"

cat > /etc/wsl.conf <<EOF
[boot]
systemd=true

[user]
default=$USER_NAME
EOF

# The build needs git, curl and python3 before setup.sh installs the rest.
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q git curl python3 ca-certificates util-linux procps
echo "prepare-distro: ok"
