#!/usr/bin/env bash
set -euo pipefail

root="$(mktemp -d "$RUNNER_TEMP/cloudora-sftp.XXXXXXXX")"
export CLOUDORA_SFTP_USER="cloudorasftp"
export CLOUDORA_SFTP_PASSWORD="$(openssl rand -hex 18)"
echo "::add-mask::$CLOUDORA_SFTP_PASSWORD"
export CLOUDORA_SFTP_URL="sftp://127.0.0.1:2222/share"

sudo apt-get update -qq
sudo apt-get install -y -qq openssh-server
jail="$(sudo mktemp -d /srv/cloudora-sftp.XXXXXXXX)"
sudo chmod 755 "$jail"
sudo mkdir -p /run/sshd "$jail/share"
sudo useradd --system --home-dir / --shell /usr/sbin/nologin "$CLOUDORA_SFTP_USER"
printf '%s:%s\n' "$CLOUDORA_SFTP_USER" "$CLOUDORA_SFTP_PASSWORD" | sudo chpasswd
sudo chown "$CLOUDORA_SFTP_USER" "$jail/share"
printf 'Cloudora SFTP integration\n' | sudo tee "$jail/share/sftp-test.txt" >/dev/null

ssh-keygen -q -t ed25519 -N '' -f "$root/host"
ssh-keygen -q -t ed25519 -N '' -f "$root/other"
export CLOUDORA_SFTP_HOST_KEY="$(cat "$root/host.pub")"
export CLOUDORA_SFTP_OTHER_HOST_KEY="$(cat "$root/other.pub")"
cat > "$root/sshd.conf" <<EOF
Port 2222
ListenAddress 127.0.0.1
HostKey $root/host
PidFile $root/sshd.pid
PasswordAuthentication yes
PermitRootLogin no
AllowUsers $CLOUDORA_SFTP_USER
ChrootDirectory $jail
ForceCommand internal-sftp
Subsystem sftp internal-sftp
EOF

sudo /usr/sbin/sshd -f "$root/sshd.conf" -E "$root/sshd.log"
trap 'if [[ -f "$root/sshd.pid" ]]; then sudo kill "$(cat "$root/sshd.pid")"; fi' EXIT
if ! timeout -k 10s 10m stdbuf -oL -eL swift test --build-system native -Xswiftc -swift-version -Xswiftc 5 --filter SFTPEndpointTests; then
    sudo tail -n 40 "$root/sshd.log" || true
    exit 1
fi
