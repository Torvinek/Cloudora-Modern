#!/usr/bin/env bash
set -euo pipefail
export NC_TEST_PASSWORD="$(openssl rand -hex 24)"
echo "::add-mask::$NC_TEST_PASSWORD"
export CLOUDORA_TEST_SERVER=https://localhost:8443/cloud
docker run -d --name cloudora-test -p 127.0.0.1:8080:80 \
  -e NEXTCLOUD_ADMIN_USER=tester -e NEXTCLOUD_ADMIN_PASSWORD="$NC_TEST_PASSWORD" \
  -e SQLITE_DATABASE=cloud -e NEXTCLOUD_TRUSTED_DOMAINS=localhost \
  -e OVERWRITEHOST=localhost:8443 -e OVERWRITEPROTOCOL=https -e OVERWRITEWEBROOT=/cloud nextcloud:32-apache
sudo apt-get update -qq
sudo apt-get install -y -qq nginx
cert="$RUNNER_TEMP/localhost"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
  -addext "subjectAltName=DNS:localhost" -keyout "$cert.key" -out "$cert.crt" 2>/dev/null
sudo cp "$cert.crt" /usr/local/share/ca-certificates/cloudora-test.crt
sudo update-ca-certificates
sudo tee /etc/nginx/conf.d/cloudora.conf >/dev/null <<EOF
server {
    listen 8443 ssl;
    ssl_certificate $cert.crt;
    ssl_certificate_key $cert.key;
    location /cloud/ {
        proxy_set_header Host localhost:8443;
        proxy_pass http://127.0.0.1:8080/;
    }
}
EOF
sudo nginx -t
sudo systemctl restart nginx
for n in {1..120}; do
  if curl -fsS "$CLOUDORA_TEST_SERVER/status.php" 2>/dev/null | jq -e '.installed == true' >/dev/null; then break; fi
  sleep 2
done
docker exec -u www-data cloudora-test php occ user:setting tester files quota "250 GB"
python3 -m venv "$RUNNER_TEMP/browser"
source "$RUNNER_TEMP/browser/bin/activate"
pip -q install selenium
# Match the app's Swift 5 language mode for the AMSMB2 dependency on Linux.
if ! timeout -k 10s 10m stdbuf -oL -eL swift test --build-system native -Xswiftc -swift-version -Xswiftc 5 --filter ServerTests; then
  sudo awk '$7 ~ /^\/cloud\/remote.php\/dav\/(trashbin|versions)\// {print $6, $7, $9}' /var/log/nginx/access.log
  exit 1
fi
