# multipass-gui-vm

Spin up a repeatable Ubuntu desktop VM on macOS using Canonical Multipass,
with the RDP password pulled from OpenBao at provision time.

`clone -> authenticate -> spin up`:

    git clone <this-repo-url>
    cd multipass-gui-vm
    bao login            # authenticate to OpenBao
    ./setup.sh           # reads the secret, renders cloud-init, launches the VM

## What it does

- Launches an Ubuntu VM (default: 24.04, 2 CPU, 4G RAM, 20G disk) via Multipass.
- Inside the VM, cloud-init installs the Ubuntu desktop + xrdp, sets a password
  on the `ubuntu` user, and starts xrdp.
- You connect from macOS with Microsoft Remote Desktop to the VM's IP.

## Prerequisites

- macOS (built for Apple Silicon; Multipass also runs on Intel/Linux).
- `multipass` — `brew install --cask multipass` (installs a system daemon; needs
  your admin password).
- `bao` (OpenBao CLI).
- `jq` and `python3` (both present on macOS / with CommandLineTools).
- Microsoft Remote Desktop (free, Mac App Store) to view the desktop.

## One-time setup

1. Install Multipass:

       brew install --cask multipass

2. Store the RDP password in OpenBao (use YOUR token, which can write; replace
   the placeholder):

       bao kv put secret/multipass xrdp_password='replace-me-with-a-strong-password'

3. Install Microsoft Remote Desktop from the Mac App Store.

## Usage

From a clean machine:

    git clone <this-repo-url>
    cd multipass-gui-vm

    # authenticate to OpenBao (or: export BAO_TOKEN=... BAO_ADDR=...)
    bao login

    # spin up the VM
    ./setup.sh

    # connect: open Microsoft Remote Desktop -> add a PC with the printed IP,
    # user `ubuntu`, password = the secret from step 2.

## Configuration

All overridable via environment variables:

| Variable    | Default               | Purpose                      |
|-------------|-----------------------|------------------------------|
| VM_NAME     | ubuntu-gui            | Multipass instance name      |
| IMAGE       | 24.04                 | Ubuntu image (also `lts`)    |
| VM_CPUS     | 2                     | vCPUs                        |
| VM_MEM      | 4G                    | Memory                       |
| VM_DISK     | 20G                   | Disk size                    |
| BAO_ADDR    | http://127.0.0.1:8200 | OpenBao address              |
| SECRET_PATH | secret/multipass      | KV v2 secret path            |
| SECRET_KEY  | xrdp_password         | Key holding the RDP password |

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

- Publish a pre-built template VM image so the desktop is preinstalled (faster
  launches).
- Auto-create the secret if missing (needs a write-capable OpenBao token).
- Terraform / Ansible versions for plan/apply and fleet management.
