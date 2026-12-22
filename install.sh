#!/bin/bash
#
# Install Aptly for the current user and set up a repository signing key.

set -o errexit -o nounset -o pipefail

# Identity of the repository signing key (can be overridden from the environment)
GPG_NAME="${GPG_NAME:-APT Repo Signing Key}"
GPG_EMAIL="${GPG_EMAIL:-repo@example.com}"
GPG_EXPIRE="${GPG_EXPIRE:-1y}"

# === 1. Install Aptly ===
echo "[1/5] Installing aptly..."
sudo apt update
sudo apt install --yes gnupg curl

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

# === 2. Generate the GPG key (if not present) ===
echo "[2/5] Checking GPG key..."

find_key() {
  gpg --list-secret-keys --with-colons "$GPG_EMAIL" 2>/dev/null |
    awk 'BEGIN { FS = ":" } /^sec/ && !found { print $5; found = 1 }'
}

GPG_KEY_ID="$(find_key || true)"
if [ -z "$GPG_KEY_ID" ]; then
  echo "[!] Key not found, generating..."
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

echo "[✓] Using GPG key: $GPG_KEY_ID"

# === 3. Configure aptly.conf ===
echo "[3/5] Configuring ~/.aptly.conf..."

cat >~/.aptly.conf <<EOF
{
  "rootDir": "$HOME/.aptly",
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

# === 4. Prepare directories and export the public key ===
echo "[4/5] Creating directories..."
mkdir --parents ~/.aptly/public
gpg --batch --yes --armor --output ~/.aptly/public/repo.gpg --export "$GPG_KEY_ID"

# === 5. Final output ===
echo "[5/5] Done."
echo "Aptly has been installed and configured. GPG key: $GPG_KEY_ID"
echo "Public key for clients: ~/.aptly/public/repo.gpg"
echo "To mirror the X-Road repository, run:"
echo "  ./mirror_x_road_repo.sh --help"
echo "To publish your own packages, use commands like:"
echo "  aptly repo create myrepo"
echo "  aptly repo add myrepo ./path/to/packages"
echo "  aptly publish repo --architectures=amd64 --distribution=stable myrepo"
