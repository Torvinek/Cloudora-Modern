#!/usr/bin/env bash
set -euo pipefail

sudo apt-get install -y -qq samba smbclient
root="$(mktemp -d "$RUNNER_TEMP/cloudora-smb.XXXXXXXX")"
mkdir -p "$root"/{run,state,lock,cache,private} "$root/share/Folder A"
printf 'Cloudora Samba integration\n' > "$root/share/Folder A/smb-test.txt"
export CLOUDORA_SMB_TEST_USER="$(id -un)"
export CLOUDORA_SMB_TEST_PASSWORD="$(openssl rand -hex 18)"
echo "::add-mask::$CLOUDORA_SMB_TEST_PASSWORD"
export CLOUDORA_SMB_TEST_URL="smb://127.0.0.1:1445/cloudora/Folder%20A"
cat > "$root/smb.conf" <<EOF
[global]
    server role = standalone server
    interfaces = 127.0.0.1
    bind interfaces only = yes
    smb ports = 1445
    server min protocol = SMB3
    server smb encrypt = required
    map to guest = Never
    passdb backend = tdbsam
    pid directory = $root/run
    state directory = $root/state
    lock directory = $root/lock
    cache directory = $root/cache
    private dir = $root/private
    log file = $root/samba.log
    log level = 2
[cloudora]
    path = $root/share
    valid users = $CLOUDORA_SMB_TEST_USER
    read only = yes
EOF
printf '%s\n%s\n' "$CLOUDORA_SMB_TEST_PASSWORD" "$CLOUDORA_SMB_TEST_PASSWORD" |
  sudo smbpasswd -c "$root/smb.conf" -s -a "$CLOUDORA_SMB_TEST_USER"
sudo smbd --daemon --configfile "$root/smb.conf"
trap 'if [[ -f "$root/run/smbd.pid" ]]; then sudo kill "$(cat "$root/run/smbd.pid")"; fi' EXIT
for n in {1..20}; do
    if bash -c '</dev/tcp/127.0.0.1/1445' 2>/dev/null; then break; fi
    sleep 1
done
# Match the app's Swift 5 language mode for the AMSMB2 dependency on Linux.
if ! PASSWD="$CLOUDORA_SMB_TEST_PASSWORD" smbclient //127.0.0.1/cloudora -p 1445 \
    -U "$CLOUDORA_SMB_TEST_USER" --client-protection=encrypt -c 'cd "Folder A"; ls'; then
    sudo tail -n 40 "$root/samba.log" || true
    exit 1
fi
if ! swift test --build-system native -Xswiftc -swift-version -Xswiftc 5 --filter SMBShareTests; then
    sudo tail -n 40 "$root/samba.log" || true
    exit 1
fi
