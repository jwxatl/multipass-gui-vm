# multipass-gui-vm

Spin up a repeatable Ubuntu desktop VM on macOS using Canonical Multipass,
with the RDP password pulled from OpenBao at provision time.

`clone -> authenticate -> spin up`:

    git clone <this-repo-url>
    cd multipass-gui-vm
    ./setup.sh    # installs prereqs if missing, prompts for OpenBao login, launches the VM

## What it does

- Bootstraps itself: on first run it installs Homebrew (if missing), Multipass,
  the OpenBao CLI, and jq — so it works on a brand-new macOS system.
- Launches an Ubuntu VM (default: 24.04, 2 CPU, 4G RAM, 20G disk) via Multipass.
- Inside the VM, cloud-init installs the Ubuntu desktop + xrdp, sets a password
  on the `ubuntu` user, and starts xrdp.
- You connect from macOS with Microsoft Remote Desktop to the VM's IP.

## Prerequisites

On a brand-new Mac you only need:

- macOS (built for Apple Silicon; Multipass also runs on Intel/Linux).
- internet access (to download Homebrew and the packages).
- your admin password (prompted once, to install Multipass).
- Microsoft Remote Desktop (free, Mac App Store) to view the desktop.

Set `AUTO_INSTALL=0` if you'd rather install Homebrew/Multipass/OpenBao/jq
yourself.

## One-time setup

1. Store the RDP password in OpenBao (use YOUR token, which can write; replace
   the placeholder):

       bao kv put secret/multipass xrdp_password='replace-me-with-a-strong-password'

2. Install Microsoft Remote Desktop from the Mac App Store.

## Usage

    git clone <this-repo-url>
    cd multipass-gui-vm

    # If you haven't exported a token, setup.sh will prompt `bao login`.
    # To use remote OpenBao: export BAO_ADDR=https://scrt.jwaix.com (see below).
    ./setup.sh

    # connect: open Microsoft Remote Desktop -> add a PC with the printed IP,
    # user `ubuntu`, password = the secret from step 1.

## Configuration

All overridable via environment variables:

| Variable     | Default               | Purpose                      |
|--------------|-----------------------|------------------------------|
| VM_NAME      | ubuntu-gui            | Multipass instance name      |
| IMAGE        | 24.04                 | Ubuntu image (also `lts`)    |
| VM_CPUS      | 2                     | vCPUs                        |
| VM_MEM       | 4G                    | Memory                       |
| VM_DISK      | 20G                   | Disk size                    |
| BAO_ADDR     | http://127.0.0.1:8200 | OpenBao address              |
| SECRET_PATH  | secret/multipass      | KV v2 secret path            |
| SECRET_KEY   | xrdp_password         | Key holding the RDP password |
| AUTO_INSTALL | 1                     | Auto-install missing tools   |

Example:

    VM_NAME=devbox VM_MEM=8G IMAGE=lts ./setup.sh

## Connecting

    multipass info ubuntu-gui    # shows the IPv4 address

Open Microsoft Remote Desktop -> add PC -> enter the IP -> user `ubuntu` ->
password from OpenBao.

## Remote OpenBao (scrt.jwaix.com)

The default `BAO_ADDR` is local. To use the Cloudflare Access-fronted endpoint,
set `BAO_ADDR=https://scrt.jwaix.com` and provide the Cloudflare Access
service-token headers (`CF-Access-Client-Id` / `CF-Access-Client-Secret`) plus a
valid OpenBao token. On the Mac where OpenBao runs, the local address is simpler
and needs no Cloudflare Access.

## Teardown

    multipass delete --purge ubuntu-gui

## Roadmap (future iterations)

- Pre-built template VM image so the desktop is preinstalled (faster launches).
- Auto-create the secret if missing (needs a write-capable OpenBao token).
- Terraform / Ansible versions for plan/apply and fleet management.
