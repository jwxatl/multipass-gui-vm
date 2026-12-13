# multipass-gui-vm — The Veemer

Spin up a repeatable Ubuntu desktop VM on macOS via Canonical Multipass, with
the RDP password read from OpenBao at provision time, joined to your Tailscale
tailnet, and (optionally) a shared folder mounted from your Mac. The whole
thing is one script — "The Veemer" — that bootstraps a brand-new machine and
walks you through each step with prompts.

## Run it

    curl -fsSL https://github.com/jwxatl/multipass-gui-vm/archive/refs/heads/main.tar.gz | tar xz && cd multipass-gui-vm-main && ./veemer.sh

The script drives every step, prompting you where it needs you:

1. Asks for the VM name, CPU/memory/disk size, and (optionally) a shared folder
   to mount from your Mac — each with a sensible default you can accept.
2. Installs Homebrew (if missing) — prompts for your admin password.
3. Installs Multipass, the OpenBao CLI (`openbao`), and jq.
4. Installs Tailscale and walks you through joining your tailnet (browser login).
5. Connects to OpenBao — local by default; on a fresh machine it prompts for
   the OpenBao address (e.g. your OpenBao host's `.ts.net` name) and a token.
6. Reads the RDP password from OpenBao, renders cloud-init, launches the VM
   (lightweight XFCE desktop + xrdp + Firefox).
7. Installs Tailscale inside the VM and joins it to your tailnet as its own
   node (browser login), so it's reachable by MagicDNS from any device.

Then connect with Microsoft Remote Desktop ("Windows App") to the address it
prints — user `ubuntu`, password from OpenBao.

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

All overridable via environment variables (the interactive prompts use these as
defaults; when run without a terminal, they're used verbatim):

| Variable       | Default               | Purpose                                        |
|----------------|-----------------------|------------------------------------------------|
| VM_NAME        | ubuntu-gui            | VM name (also its MagicDNS hostname)           |
| IMAGE          | 24.04                 | Ubuntu image used when TEMPLATE_IMAGE is empty |
| VM_CPUS        | 2                     | vCPUs                                          |
| VM_MEM         | 4G                    | Memory                                         |
| VM_DISK        | 20G                   | Disk size                                      |
| BAO_ADDR       | http://127.0.0.1:8200 | OpenBao address                                |
| SECRET_PATH    | secret/vm-template    | KV v2 secret path                              |
| SECRET_KEY     | pw                    | Key holding the RDP password                   |
| AUTO_INSTALL   | 1                     | Auto-install missing tools                     |
| TAILSCALE_JOIN | 1                     | Install Tailscale in the VM and join the tailnet |
| TEMPLATE_IMAGE | (empty)               | Remote image name/URL — skips cloud-init when set |
| SHARED_DIR     | (empty)               | Mac folder to mount into the VM (empty = none) |
| MOUNT_TYPE     | native                | Shared mount: native (fast, one restart) or classic |

Example:

    VM_NAME=devbox VM_MEM=8G IMAGE=lts ./veemer.sh

## Connecting

From the Mac itself, use the local IP; from any other device on your tailnet,
use the VM's MagicDNS name:

    multipass info ubuntu-gui    # local IPv4 address (from the Mac)
    # RDP:  ubuntu-gui:3389      (user ubuntu, password from OpenBao)
    # SSH:  ssh ubuntu@ubuntu-gui

## Tailnet access

The Veemer installs Tailscale inside the VM and joins it as its own node — no
subnet routing (macOS can't forward to Multipass's vmnet bridge). The VM is a
regular tailnet node reachable by MagicDNS from any device on your tailnet.

## Shared folder

If you choose a shared folder, it's mounted at /home/ubuntu/Shared inside the
VM. Native mounts (default) are faster but need the VM briefly restarted;
classic mounts work without a restart.

## Teardown

    curl -fsSL https://raw.githubusercontent.com/jwxatl/multipass-gui-vm/main/teardown.sh -o teardown.sh && bash teardown.sh

Removes all Multipass instances, the daemon, the Multipass cask, and leftover
data. Keeps Homebrew, Tailscale, and the OpenBao CLI.

## Roadmap (future iterations)

- Pre-built template VM image (hook already in place: set TEMPLATE_IMAGE).
- Auto-create the secret if missing (needs a write-capable OpenBao token).
- Terraform / Ansible versions for plan/apply and fleet management.
