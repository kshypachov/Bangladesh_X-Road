# Aptly-based Debian Repository for NIIS X-Road

This repository contains scripts for deploying a Debian package repository infrastructure based on [Aptly](https://www.aptly.info/), including mirroring the official NIIS X-Road repository into a local Aptly-managed repository.

## Contents

- `install.sh` — installs Aptly and sets up GPG signing keys.
- `install_with_nginx.sh` — installs both Aptly and NGINX. Aptly is used for package signing and repository management, while NGINX serves the repository files over HTTP(S).
- `mirror_x_road_repo.sh` — clones (mirrors) the official NIIS X-Road repository into the local Aptly repository.

---

## 📦 Installing Aptly

### Script: `install.sh`

Installs Aptly and configures GPG keys required for signing packages in the local repository.

Example usage:

```bash
./install.sh
```

---

## 🌐 Installing Aptly with NGINX

### Script: `install_with_nginx.sh`

Additionally installs and configures NGINX, allowing Aptly to publish repository contents over HTTP(S).

Example usage:

```bash
./install_with_nginx.sh
```

---

## 🔁 Mirroring the X-Road Repository

### Script: `mirror_x_road_repo.sh`

After Aptly (and optionally NGINX) is installed, this script mirrors the official [NIIS X-Road](https://artifactory.niis.org/xroad-release-deb) repository into the local Aptly-managed repository and publishes it, signed with your own key.

After `install_with_nginx.sh`, run it as the `aptly` user, replacing `CODE` with your X-Road instance code:

```bash
sudo --user=aptly --login mirror_x_road_repo.sh --instance-code CODE
```

After `install.sh`, run it as the same user that ran the installation:

```bash
./mirror_x_road_repo.sh --instance-code CODE
```

If you leave out `--instance-code`, the script asks for the code. Without a terminal, for example from cron, it does not ask and publishes into the repository root.

Run the same command again to update. It downloads only new packages and switches the published repository to a new snapshot. Older snapshots are kept; list them with `aptly snapshot list`, and remove the ones you no longer need with `aptly snapshot drop <name>` followed by `aptly db cleanup`.

### Options

| Option | Meaning | Default |
|---|---|---|
| `--instance-code CODE` | Publish into the subdirectory `CODE` (your X-Road instance code) | asked; repository root if left empty |
| `--ubuntu LIST` | Comma-separated Ubuntu releases, as codename or version | `jammy,noble,resolute` |
| `--channel NAME` | NIIS suite suffix, giving `<codename>-NAME` | `current` |

| Ubuntu release | Codename | NIIS suite |
|---|---|---|
| 22.04 LTS | `jammy` | `jammy-current` |
| 24.04 LTS | `noble` | `noble-current` |
| 26.04 LTS | `resolute` | `resolute-current` (skipped with a warning until NIIS publishes it) |

**Disk space:** a `current` suite contains every X-Road version released for that Ubuntu release. In December 2026 that was about 23 GB for `jammy` and 16 GB for `noble`. To mirror a single version (under 1 GB for each Ubuntu release), name it as the channel; the suites are then `jammy-7.8.3` and so on:

```bash
sudo --user=aptly --login mirror_x_road_repo.sh --instance-code CODE --channel 7.8.3
```

The suite name for 26.04 is an assumption based on the naming of the earlier releases.

The remaining settings, such as `X_ROAD_REPO` and `X_ROAD_REPO_KEY`, are variables at the top of the script and can be overridden from the environment. The NIIS key is accepted only if its fingerprint matches `X_ROAD_REPO_KEY_FINGERPRINT`.

### Repository layout

With `--instance-code CODE`:

```text
http://<server>/repo.gpg          public key of your repository
http://<server>/CODE/repo.gpg     the same key, next to the instance repository
http://<server>/CODE/dists/       jammy-current, noble-current, ...
http://<server>/CODE/pool/        packages
```

One server can hold several instances: run the script once for each instance code.

### Client configuration

```bash
sudo mkdir --parents /etc/apt/keyrings
curl --fail --silent --show-error --location http://<server>/CODE/repo.gpg | sudo gpg --dearmor --yes --output /etc/apt/keyrings/repo.gpg
```

Create `/etc/apt/sources.list.d/xroad.sources`, with the suite that matches the client's Ubuntu release:

```text
Types: deb
URIs: http://<server>/CODE/
Suites: jammy-current
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/repo.gpg
```

---

## 🔑 Repository signing key

The install scripts generate a signing key that expires after one year. Set your own identity and validity before the first installation:

```bash
GPG_NAME="Example Repo Signing Key" GPG_EMAIL="repo@example.org" GPG_EXPIRE="2y" ./install_with_nginx.sh
```

Before the key expires, extend it as the user that runs Aptly with `gpg --quick-set-expire <fingerprint> 1y`, run the mirror script again, and have the clients download `repo.gpg` again.

---

## ⬆️ Upgrading from the earlier scripts

The public key file is now `repo.gpg` instead of `aptly.gpg`. Run the install script again; it keeps the existing signing key and leaves the old `aptly.gpg` file in place, so existing clients keep working.

---

## 🗝️ Requirements

- Ubuntu 22.04, 24.04 or 26.04, or Debian 11 or later, for the repository server
- `sudo` privileges
- Internet access
- GPG (for signing the repository)
- Optionally: NGINX for publishing

---

## 📄 License

MIT 

---

## 📬 Contact

For questions or suggestions, open an [Issue](https://github.com/kshypachov/Bangladesh_X-Road/issues) or contact the maintainer directly.
