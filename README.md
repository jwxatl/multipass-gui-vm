# multipass-gui-vm

Spin up a repeatable Ubuntu desktop VM on macOS via Canonical Multipass, with
the RDP password read from OpenBao at provision time. The whole thing is one
script that bootstraps a brand-new machine — no git, no Homebrew, no Tailscale,
no OpenBao CLI required up front.

## Run it

    curl -fsSL https://github.com/jwxatl/multipass-gui-vm/archive/refs/heads/main.tar.gz | tar xz && cd multipass-gui-vm-main && ./setup.sh

The script drives every step, prompting you where it needs you:

1. Installs Homebrew (if missing) — prompts for your admin password, and may
   pop an Xcode Command Line Tools license dialog (accept it).
2. Installs Multipass, the OpenBao CLI (`openbao`), and jq.
3. Installs Tailscale and walks you through joining your tailnet (browser login).
4. Connects to OpenBao — local by default; on a fresh machine it prompts for
   the OpenBao address (e.g. your OpenBao host's `.ts.net` name) and then for
   a login token.
5. Reads the RDP password from OpenBao, renders cloud-init, launches the Ubuntu
   VM (default 24.04, 2 CPU, 4G RAM, 20G disk) with a lightweight XFCE desktop + xrdp.
6. Installs Tailscale inside the VM and joins it to your tailnet as its own
   node (browser login), so it's reachable by MagicDNS from any device.

Then connect from macOS with Microsoft Remote Desktop (the App Store app, now
called "Windows App") to the address it prints — user `ubuntu`, password from
OpenBao. (`multipass shell ubuntu-gui` works without any GUI client.)

## The only real prerequisites on a brand-new Mac

- macOS 14+ (Sonoma) — Multipass's floor.
- internet access.
- your admin password (for Homebrew + the Multipass installer).
- an OpenBao token that can read the secret below, and Tailscale access to your
  OpenBao host.

Everything else is either in macOS base (curl, tar, bash, perl) or installed by
the script (Homebrew, Multipass, OpenBao CLI, jq, Tailscale).

## One-time setup (on the OpenBao server)

Store the RDP password once — use a token that can write:

    bao kv put secret/vm-template pw='replace-me-with-a-strong-password'

## Configuration

All overridable via environment variables:

| Variable       | Default               | Purpose                                      |
|----------------|-----------------------|----------------------------------------------|
| VM_NAME        | ubuntu-gui            | Multipass instance name (also its MagicDNS name) |
| IMAGE          | 24.04                 | Ubuntu image (also `lts`)                    |
| VM_CPUS        | 2                     | vCPUs                                        |
| VM_MEM         | 4G                    | Memory                                       |
| VM_DISK        | 20G                   | Disk size                                    |
| BAO_ADDR       | http://127.0.0.1:8200 | OpenBao address                              |
| SECRET_PATH    | secret/vm-template    | KV v2 secret path                            |
| SECRET_KEY     | pw                    | Key holding the RDP password                 |
| AUTO_INSTALL   | 1                     | Auto-install missing tools                   |
| TAILSCALE_JOIN | 1                     | Install Tailscale in the VM and join the tailnet |

Example:

    VM_NAME=devbox VM_MEM=8G IMAGE=lts ./setup.sh

## Connecting

    multipass info ubuntu-gui    # shows the local IPv4 address (from the Mac)

Open Microsoft Remote Desktop -> add PC -> enter the address -> user `ubuntu` ->
password from OpenBao. From the Mac itself the local IP works; from any other
machine use the VM's tailnet name (see below).

## Tailnet access (SSH/RDP from other machines)

setup.sh installs Tailscale inside the VM and joins it to your tailnet as its
own node (browser login; set TAILSCALE_JOIN=0 to skip). No subnet routing —
macOS can't forward to Multipass's vmnet bridge, so the VM being its own node
is the reliable path. From any device on your tailnet:

    ssh ubuntu@ubuntu-gui
    # or RDP to ubuntu-gui:3389  (user ubuntu, password from OpenBao)

## Teardown

    curl -fsSL https://raw.githubusercontent.com/jwxatl/multipass-gui-vm/main/teardown.sh -o teardown.sh && bash teardown.sh

Removes all Multipass instances, the daemon, the Multipass cask, and leftover
data, so you can re-run setup.sh from a clean state. Keeps Homebrew, Tailscale,
and the OpenBao CLI.

## Roadmap (future iterations)

- Pre-built template VM image so the desktop is preinstalled (faster launches).
- Auto-create the secret if missing (needs a write-capable OpenBao token).
- Terraform / Ansible versions for plan/apply and fleet management.
