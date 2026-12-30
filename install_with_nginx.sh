#!/bin/bash
#
# Install Aptly under a dedicated 'aptly' user, set up a repository signing key
# and publish /srv/aptly/public over HTTP with NGINX.

set -o errexit -o nounset -o pipefail

# Identity of the repository signing key (can be overridden from the environment)
GPG_NAME="${GPG_NAME:-APT Repo Signing Key}"
GPG_EMAIL="${GPG_EMAIL:-repo@example.com}"
GPG_EXPIRE="${GPG_EXPIRE:-1y}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "[1/7] Creating system user aptly..."

# No password is set, so the user is reachable only through sudo
if ! id aptly >/dev/null 2>&1; then
  sudo useradd --system --create-home --home-dir /home/aptly --shell /bin/bash aptly
fi

echo "[2/7] Installing aptly, GnuPG and NGINX..."

sudo apt update
sudo apt install --yes gnupg curl nginx

# Add the Aptly repository for this Ubuntu/Debian release
# shellcheck source=/dev/null
CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
sudo mkdir --parents /etc/apt/keyrings
curl --fail --silent --show-error --location https://www.aptly.info/pubkey.txt |
  sudo tee /etc/apt/keyrings/aptly.asc >/dev/null
echo "deb [signed-by=/etc/apt/keyrings/aptly.asc] http://repo.aptly.info/release $CODENAME main" |
  sudo tee /etc/apt/sources.list.d/aptly.list
sudo apt update
sudo apt install --yes aptly

echo "[3/7] Creating directories..."

sudo mkdir --parents /srv/aptly/public
sudo chown aptly:aptly /srv/aptly /srv/aptly/public

echo "[4/7] Generating GPG key and configuring aptly..."

sudo --user=aptly --set-home bash -s -- "$GPG_NAME" "$GPG_EMAIL" "$GPG_EXPIRE" <<'APTLY_USER'
set -o errexit -o nounset -o pipefail
cd "$HOME"
GPG_NAME="$1"
GPG_EMAIL="$2"
GPG_EXPIRE="$3"

find_key() {
  gpg --list-secret-keys --with-colons "$GPG_EMAIL" 2>/dev/null |
    awk 'BEGIN { FS = ":" } /^sec/ && !found { print $5; found = 1 }'
}

GPG_KEY_ID="$(find_key || true)"
if [ -z "$GPG_KEY_ID" ]; then
  gpg --batch --generate-key <<EOF
%no-protection
Key-Type: RSA
Key-Length: 2048
Subkey-Type: RSA
Subkey-Length: 2048
Name-Real: $GPG_NAME
Name-Email: $GPG_EMAIL
Expire-Date: $GPG_EXPIRE
%commit
EOF
  GPG_KEY_ID="$(find_key)"
fi

cat >"$HOME/.aptly.conf" <<EOF
{
  "rootDir": "/srv/aptly",
  "downloadConcurrency": 4,
  "architectures": ["amd64"],
  "dependencyFollowSuggests": false,
  "dependencyFollowRecommends": false,
  "dependencyFollowAllVariants": false,
  "dependencyFollowSource": false,
  "gpgDisableSign": false,
  "gpgDisableVerify": false,
  "gpgProvider": "gpg",
  "gpgKey": "$GPG_KEY_ID"
}
EOF

gpg --batch --yes --armor --output /srv/aptly/public/repo.gpg --export "$GPG_KEY_ID"
APTLY_USER

echo "[5/7] Configuring nginx..."

sudo tee /etc/nginx/sites-available/aptly >/dev/null <<EOF
server {
    listen 80;
    server_name _;

    root /srv/aptly/public;
    index index.html;

    location / {
        autoindex on;
    }
}
EOF

sudo rm --force /etc/nginx/sites-enabled/default
sudo ln --symbolic --force /etc/nginx/sites-available/aptly /etc/nginx/sites-enabled/aptly
sudo nginx -t # nginx has no long form of this option
sudo systemctl reload-or-restart nginx

echo "[6/7] Setting permissions..."

# nginx needs read-only access to /srv/aptly/public
sudo chmod o+rx /srv/aptly
sudo chmod --recursive o+rX /srv/aptly/public

# The aptly user cannot read other users' home directories
sudo install --mode=0755 "$SCRIPT_DIR/mirror_x_road_repo.sh" /usr/local/bin/mirror_x_road_repo.sh

echo "[7/7] Done!"

cat <<'EOF'
To mirror the X-Road repository into the subdirectory of your X-Road instance (replace CODE with your instance code):
  sudo --user=aptly --login mirror_x_road_repo.sh --instance-code CODE

To publish your own packages:
  sudo --user=aptly --login
  aptly repo create myrepo
  aptly repo add myrepo /path/to/debs
  aptly publish repo --architectures=amd64 --distribution=stable myrepo

Repository: http://<server>/
Public key: http://<server>/repo.gpg

To add the key to a client (Ubuntu 22.04 or later):
  sudo mkdir --parents /etc/apt/keyrings
  curl --fail --silent --show-error --location http://<server>/repo.gpg | sudo gpg --dearmor --yes --output /etc/apt/keyrings/repo.gpg
EOF
