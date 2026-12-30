#!/bin/bash
#
# Mirror the NIIS X-Road Debian repository into the local Aptly repository.
# Run with --help for usage. Safe to run repeatedly: later runs download only
# new packages and switch the published repository to a fresh snapshot.

set -o errexit -o nounset -o pipefail

# === Configuration (every value can be overridden from the environment) ===
X_ROAD_REPO="${X_ROAD_REPO:-https://artifactory.niis.org/xroad-release-deb}"
X_ROAD_REPO_KEY="${X_ROAD_REPO_KEY:-https://artifactory.niis.org/api/gpg/key/public}"
# Fingerprint published in the X-Road Security Server installation guide
X_ROAD_REPO_KEY_FINGERPRINT="${X_ROAD_REPO_KEY_FINGERPRINT:-A01BFE41B9D8EAF4872FA3F1FB0D532C10F6EC5B}"
X_ROAD_KEYSERVER="${X_ROAD_KEYSERVER:-hkps://keyserver.ubuntu.com}"
# Ubuntu releases: jammy = 22.04, noble = 24.04, resolute = 26.04
X_ROAD_UBUNTU="${X_ROAD_UBUNTU:-jammy,noble,resolute}"
X_ROAD_CHANNEL="${X_ROAD_CHANNEL:-current}"
X_ROAD_FORK="${X_ROAD_FORK:-main}"
X_ROAD_ARCH="${X_ROAD_ARCH:-amd64}"
X_ROAD_LOCAL_REPO_NAME="${X_ROAD_LOCAL_REPO_NAME:-xroad}"
# X-Road instance code; empty means the root of the local repository.
# If it is not set at all, the script asks for it when run from a terminal.
ASK_INSTANCE_CODE="${X_ROAD_INSTANCE_CODE-yes}"
X_ROAD_INSTANCE_CODE="${X_ROAD_INSTANCE_CODE:-}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

  --instance-code CODE  Publish into the subdirectory CODE of the local repository,
                        http://<server>/CODE/. If omitted, the script asks for it;
                        without a terminal (e.g. cron) it uses the repository root
  --ubuntu LIST         Comma-separated Ubuntu releases, as codename or version:
                        jammy|22.04, noble|24.04, resolute|26.04
                        (default: $X_ROAD_UBUNTU)
  --channel NAME        NIIS suite suffix, <codename>-NAME: "current" holds every
                        released version (tens of GB), a version number such as
                        7.8.3 only that version (default: $X_ROAD_CHANNEL)
  --help                Show this help

A release that NIIS has not published yet is skipped with a warning.
EOF
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --instance-code | --ubuntu | --channel)
      # shellcheck disable=SC2015
      [ $# -ge 2 ] && [ -n "$2" ] || die "Option $1 needs a value."
      case "$1" in
        --instance-code) X_ROAD_INSTANCE_CODE="$2" ;;
        --ubuntu) X_ROAD_UBUNTU="$2" ;;
        --channel) X_ROAD_CHANNEL="$2" ;;
      esac
      shift 2
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "Unknown option: $1"
      ;;
  esac
done

if [ -z "$X_ROAD_INSTANCE_CODE" ] && [ "$ASK_INSTANCE_CODE" = "yes" ] && [ -t 0 ]; then
  read -r -p "X-Road instance code (leave empty to use the repository root): " X_ROAD_INSTANCE_CODE
fi

# The instance code becomes a directory name and a part of the URL
if [ -n "$X_ROAD_INSTANCE_CODE" ]; then
  [[ "$X_ROAD_INSTANCE_CODE" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    die "Invalid instance code '$X_ROAD_INSTANCE_CODE': use letters, digits, '.', '_' and '-'."
  case "$X_ROAD_INSTANCE_CODE" in
    dists | pool | repo.gpg) die "Instance code '$X_ROAD_INSTANCE_CODE' is reserved by the repository layout." ;;
  esac
fi

SUITES=()
IFS=',' read -r -a UBUNTU_RELEASES <<<"$X_ROAD_UBUNTU"
for release in "${UBUNTU_RELEASES[@]}"; do
  case "$release" in
    jammy | 22.04) codename="jammy" ;;
    noble | 24.04) codename="noble" ;;
    resolute | 26.04) codename="resolute" ;;
    *) die "Unsupported Ubuntu release '$release'. See --help." ;;
  esac
  SUITES+=("${codename}-${X_ROAD_CHANNEL}")
done

for tool in aptly curl gpg; do
  command -v "$tool" >/dev/null || die "'$tool' is not installed. Run one of the install scripts first."
done
if [ ! -f "$HOME/.aptly.conf" ]; then
  die "$HOME/.aptly.conf not found. Run as the user Aptly was set up for; after install_with_nginx.sh use: sudo --user=aptly --login"
fi

config_value() {
  sed --quiet "s|^ *\"$1\": \"\(.*\)\",\{0,1\}\$|\1|p" "$HOME/.aptly.conf"
}
APTLY_ROOT="$(config_value rootDir)"
GPG_KEY_ID="$(config_value gpgKey)"
# shellcheck disable=SC2015
[ -n "$APTLY_ROOT" ] && [ -n "$GPG_KEY_ID" ] || die "rootDir or gpgKey is missing in $HOME/.aptly.conf."

PUBLIC_DIR="$APTLY_ROOT/public"
KEYRING="$APTLY_ROOT/x-road-trustedkeys.gpg"
PREFIX="${X_ROAD_INSTANCE_CODE:-.}"
URL_PATH="${X_ROAD_INSTANCE_CODE:+$X_ROAD_INSTANCE_CODE/}"

WORK_DIR="$(mktemp --directory)"
trap 'rm --recursive --force "$WORK_DIR"' EXIT

echo "[1/4] Importing the X-Road repository key..."
KEY_HOME="$WORK_DIR/gnupg"
mkdir --mode=0700 "$KEY_HOME"
if curl --fail --silent --show-error --location --output "$WORK_DIR/x-road.key" "$X_ROAD_REPO_KEY"; then
  gpg --homedir "$KEY_HOME" --batch --quiet --import "$WORK_DIR/x-road.key"
else
  echo "Key download failed, trying $X_ROAD_KEYSERVER..."
  gpg --homedir "$KEY_HOME" --batch --keyserver "$X_ROAD_KEYSERVER" --recv-keys "$X_ROAD_REPO_KEY_FINGERPRINT"
fi
# Export only the expected key, so that nothing else becomes trusted
gpg --homedir "$KEY_HOME" --batch --export "$X_ROAD_REPO_KEY_FINGERPRINT" >"$WORK_DIR/keyring.gpg"
[ -s "$WORK_DIR/keyring.gpg" ] || die "The downloaded key does not have the fingerprint $X_ROAD_REPO_KEY_FINGERPRINT."
install --mode=0600 "$WORK_DIR/keyring.gpg" "$KEYRING"

echo "[2/4] Checking which releases are available in $X_ROAD_REPO..."
AVAILABLE=()
for suite in "${SUITES[@]}"; do
  status="$(curl --silent --show-error --location --output /dev/null --write-out '%{http_code}' \
    "$X_ROAD_REPO/dists/$suite/Release")" || die "Cannot reach $X_ROAD_REPO."
  case "$status" in
    200)
      echo "  $suite: available"
      AVAILABLE+=("$suite")
      ;;
    404) echo "  $suite: WARNING: not published by NIIS (yet), skipping" >&2 ;;
    *) die "Unexpected HTTP status $status for $X_ROAD_REPO/dists/$suite/Release." ;;
  esac
done
[ ${#AVAILABLE[@]} -gt 0 ] || die "None of the requested releases is available."

echo "[3/4] Mirroring and publishing..."
TIMESTAMP="$(date --utc +%Y%m%dT%H%M%SZ)"
for suite in "${AVAILABLE[@]}"; do
  mirror="${X_ROAD_LOCAL_REPO_NAME}-${suite}"
  snapshot="${mirror}-${TIMESTAMP}"

  if ! aptly mirror show "$mirror" >/dev/null 2>&1; then
    aptly mirror create --architectures="$X_ROAD_ARCH" --keyring="$KEYRING" \
      "$mirror" "$X_ROAD_REPO" "$suite" "$X_ROAD_FORK"
  fi
  aptly mirror update --keyring="$KEYRING" --max-tries=3 "$mirror"
  aptly snapshot create "$snapshot" from mirror "$mirror"

  if aptly publish list --raw | grep --quiet --line-regexp --fixed-strings "$PREFIX $suite"; then
    aptly publish switch --batch "$suite" "$PREFIX" "$snapshot"
  else
    aptly publish snapshot --batch --architectures="$X_ROAD_ARCH" --distribution="$suite" "$snapshot" "$PREFIX"
  fi
done

echo "[4/4] Exporting the public key of this repository..."
gpg --batch --yes --armor --output "$WORK_DIR/repo.gpg" --export "$GPG_KEY_ID"
install --mode=0644 "$WORK_DIR/repo.gpg" "$PUBLIC_DIR/repo.gpg"
if [ -n "$X_ROAD_INSTANCE_CODE" ]; then
  install --mode=0644 "$WORK_DIR/repo.gpg" "$PUBLIC_DIR/$X_ROAD_INSTANCE_CODE/repo.gpg"
fi

cat <<EOF

Published: ${AVAILABLE[*]}
Repository: http://<server>/$URL_PATH
Public key: http://<server>/${URL_PATH}repo.gpg

On each client (Ubuntu 22.04 or later), add the key:
  sudo mkdir --parents /etc/apt/keyrings
  curl --fail --silent --show-error --location http://<server>/${URL_PATH}repo.gpg | sudo gpg --dearmor --yes --output /etc/apt/keyrings/repo.gpg

and create /etc/apt/sources.list.d/${X_ROAD_LOCAL_REPO_NAME}.sources, with the suite for the client's Ubuntu release:
EOF
for suite in "${AVAILABLE[@]}"; do
  cat <<EOF

  Types: deb
  URIs: http://<server>/$URL_PATH
  Suites: $suite
  Components: $X_ROAD_FORK
  Architectures: $X_ROAD_ARCH
  Signed-By: /etc/apt/keyrings/repo.gpg
EOF
done
