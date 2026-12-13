#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# Bootstrap + provision a repeatable Ubuntu GUI VM on macOS via Multipass.
#
# Designed for a brand-new machine: no git, no Homebrew, no Multipass, no
# Tailscale, no OpenBao CLI required. The script installs and drives all of it,
# walking you through each interactive step (admin password, Tailscale login,
# OpenBao login). The RDP password is read from OpenBao at provision time and
# injected into cloud-init — no secret is ever committed.
#
# Run it by downloading the repo and executing the script:
#
#   curl -fsSL https://github.com/<owner>/multipass-gui-vm/archive/refs/heads/main.tar.gz | tar xz
#   cd multipass-gui-vm-main
#   ./setup.sh
#
# (Download-then-run, NOT `curl | bash`, because this script needs your
# interactive input for Tailscale and OpenBao login.)
# ============================================================================

# --- Config (override via env vars) -------------------------------------
VM_NAME="${VM_NAME:-ubuntu-gui}"
IMAGE="${IMAGE:-24.04}"          # Ubuntu image; "lts" also works
VM_CPUS="${VM_CPUS:-2}"
VM_MEM="${VM_MEM:-4G}"
VM_DISK="${VM_DISK:-20G}"

BAO_ADDR="${BAO_ADDR:-http://127.0.0.1:8200}"
SECRET_PATH="${SECRET_PATH:-secret/vm-template}"
SECRET_KEY="${SECRET_KEY:-pw}"

# Set AUTO_INSTALL=0 to skip auto-installing missing tools (they must exist).
AUTO_INSTALL="${AUTO_INSTALL:-1}"

# Install Tailscale inside the VM and join it to your tailnet as its own node
# (reachable by MagicDNS from any device on the tailnet — no subnet routing).
# Set TAILSCALE_JOIN=0 to skip.
TAILSCALE_JOIN="${TAILSCALE_JOIN:-1}"

# cloud-init template: used from alongside this script when present; fetched
# from the repo only when running the script standalone (no local file).
CLOUD_INIT_URL="${CLOUD_INIT_URL:-https://raw.githubusercontent.com/jwxatl/multipass-gui-vm/main/cloud-init.yaml.tpl}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || pwd)"
TMPDIR_RENDER="$(mktemp -d)"
RENDERED="$TMPDIR_RENDER/cloud-init.yaml"

die() { echo "ERROR: $*" >&2; exit 1; }
trap 'rm -rf "$TMPDIR_RENDER"' EXIT

# --- Homebrew ------------------------------------------------------------
setup_brew() {
  command -v brew >/dev/null 2>&1 && return 0
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then
      eval "$("$b" shellenv)"
      return 0
    fi
  done
  echo "Homebrew not found — installing it now (prompts for your password, and may"
  echo "pop an Xcode Command Line Tools license dialog — accept it)."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then
      eval "$("$b" shellenv)"
      return 0
    fi
  done
  die "Homebrew install did not complete. Install it manually and re-run."
}

need() { # need <cmd> <brew-pkg> [cask]
  local cmd="$1" pkg="$2" mode="${3:-}"
  command -v "$cmd" >/dev/null 2>&1 && return 0
  echo "-> installing $pkg ..."
  if [ "$mode" = cask ]; then
    brew install --cask "$pkg" || die "failed to install cask $pkg"
  else
    brew install "$pkg" || die "failed to install $pkg"
  fi
}

# --- Tailscale -----------------------------------------------------------
find_tailscale() {
  local c
  for c in tailscale /usr/local/bin/tailscale /opt/homebrew/bin/tailscale "/Applications/Tailscale.app/Contents/MacOS/Tailscale"; do
    command -v "$c" >/dev/null 2>&1 && { command -v "$c"; return 0; }
  done
  return 1
}

ensure_tailscale() {
  local TS pid i
  if ! TS="$(find_tailscale)"; then
    if [ "$AUTO_INSTALL" = "1" ]; then
      echo "-> installing Tailscale ..."
      brew install --cask tailscale || die "failed to install Tailscale"
      open -a Tailscale 2>/dev/null || true
      for i in $(seq 1 30); do TS="$(find_tailscale)" && break; sleep 2; done
    fi
    TS="$(find_tailscale)" || die "Tailscale not found (AUTO_INSTALL=0 skips auto-install)."
  fi

  # Make sure the app/daemon is running.
  [ -d "/Applications/Tailscale.app" ] && open -a Tailscale 2>/dev/null || true
  for i in $(seq 1 30); do "$TS" status --json >/dev/null 2>&1 && break; sleep 2; done

  if "$TS" status --json 2>/dev/null | jq -e '.Self.UserID != null' >/dev/null 2>&1; then
    echo "Tailscale: connected."
    return 0
  fi

  echo
  echo "Tailscale login required. A browser window will open — log in there, then"
  echo "come back; this script waits for you."
  echo
  "$TS" up &
  pid=$!
  for i in $(seq 1 90); do
    if "$TS" status --json 2>/dev/null | jq -e '.Self.UserID != null' >/dev/null 2>&1; then
      wait "$pid" 2>/dev/null || true
      echo "Tailscale: connected."
      return 0
    fi
    sleep 2
  done
  kill "$pid" 2>/dev/null || true
  die "Timed out waiting for Tailscale login. Run 'tailscale up' manually, then re-run."
}

# --- Tailscale inside the VM ---------------------------------------------
# Join the VM to your tailnet as its own node so it's reachable from any
# device on the tailnet by MagicDNS (RDP/SSH). macOS subnet routing does NOT
# forward to Multipass's vmnet bridge (Tailscale issue #22938), so this is the
# reliable path.
join_vm_tailscale() {
  [ "$TAILSCALE_JOIN" = "1" ] || { echo "Skipping Tailscale-in-VM (TAILSCALE_JOIN=0)."; return 0; }

  local TS_URL TS_IP TS_DNS i
  echo
  echo "Installing Tailscale inside '$VM_NAME' ..."
  multipass exec "$VM_NAME" -- bash -c 'sudo curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg -o /usr/share/keyrings/tailscale-archive-keyring.gpg && sudo curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list -o /etc/apt/sources.list.d/tailscale.list && sudo apt-get update -qq && sudo apt-get install -y tailscale' \
    || die "failed to install Tailscale in the VM"

  # Start the login in the background; tailscaled persists the identity once
  # authenticated, so this process can exit on its own.
  multipass exec "$VM_NAME" -- bash -c 'sudo nohup tailscale up >/tmp/ts-up.log 2>&1 &' || true

  for i in $(seq 1 30); do
    TS_URL="$(multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null | jq -r '.AuthURL // empty' 2>/dev/null)"
    [ -n "$TS_URL" ] && break
    sleep 1
  done

  echo
  if [ -n "$TS_URL" ]; then
    echo "Add '$VM_NAME' to your tailnet — open this URL in a browser and log in:"
    echo "    $TS_URL"
  else
    echo "Run this in another terminal and open the printed URL to log in:"
    echo "    multipass exec $VM_NAME -- sudo tailscale up"
  fi
  echo
  echo "Waiting for you to authenticate ..."
  for i in $(seq 1 300); do
    if multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null \
         | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done

  if ! multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null \
         | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
    echo "WARNING: Tailscale login in the VM did not complete. Finish it manually:"
    echo "  multipass exec $VM_NAME -- sudo tailscale up"
    return 0
  fi

  TS_DNS="$(multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' 2>/dev/null)"
  TS_DNS="${TS_DNS%.}"
  TS_IP="$(multipass exec "$VM_NAME" -- sudo tailscale ip -4 2>/dev/null | head -1)"

  echo
  echo "Tailscale: '$VM_NAME' is on your tailnet."
  [ -n "$TS_DNS" ] && echo "  Address:  $TS_DNS"
  [ -n "$TS_IP" ]  && echo "  IP:       $TS_IP"
  echo "  From any device on your tailnet:"
  echo "    RDP:  ${TS_DNS:-$VM_NAME}:3389   (user 'ubuntu', password from OpenBao)"
  echo "    SSH:  ssh ubuntu@${TS_DNS:-$VM_NAME}"
}

# --- OpenBao address -----------------------------------------------------
resolve_bao_addr() {
  if curl -fsS -m 5 "$BAO_ADDR/v1/sys/health" >/dev/null 2>&1; then
    return 0
  fi
  echo "No OpenBao reachable at $BAO_ADDR."
  echo "On a fresh machine, reach your OpenBao over Tailscale, e.g."
  echo "  https://<your-openbao-host>.ts.net"
  read -rp "Enter the OpenBao address (leave blank to keep $BAO_ADDR): " entered
  [ -n "$entered" ] && BAO_ADDR="$entered"
  curl -fsS -m 5 "$BAO_ADDR/v1/sys/health" >/dev/null 2>&1 \
    || die "OpenBao not reachable at $BAO_ADDR. Check the address and that Tailscale is connected."
}

# ============================================================================
# Main
# ============================================================================

if [ "$AUTO_INSTALL" = "1" ]; then
  setup_brew
  need multipass multipass cask   # .pkg installer — prompts for your sudo password
  need bao       openbao          # formula that provides the `bao` CLI
  need jq        jq
fi

for c in multipass bao jq perl curl; do
  command -v "$c" >/dev/null 2>&1 || die "'$c' not found (AUTO_INSTALL=0 skips auto-install)."
done

ensure_tailscale
resolve_bao_addr

# --- Authenticate to OpenBao --------------------------------------------
export BAO_ADDR
if ! bao token lookup >/dev/null 2>&1; then
  # Clear any stale/corrupt cached token so `bao login` prompts cleanly —
  # a cached token with non-printable chars makes `bao login` abort instead
  # of prompting for a fresh one.
  rm -f "$HOME/.vault-token" "$HOME/.bao-token" 2>/dev/null || true
  unset VAULT_TOKEN BAO_TOKEN 2>/dev/null || true
  echo "Log in to OpenBao ($BAO_ADDR):"
  bao login -no-print || die "OpenBao login failed"
fi

# --- Read the RDP password from OpenBao ----------------------------------
PASSWORD="$(bao kv get -format=json "$SECRET_PATH" 2>/dev/null \
  | jq -r --arg k "$SECRET_KEY" '.data.data[$k] // empty')"
[ -n "$PASSWORD" ] || die "secret '$SECRET_PATH' has no key '$SECRET_KEY'. Create it with: bao kv put $SECRET_PATH $SECRET_KEY='<password>'"

# --- Resolve the cloud-init template --------------------------------------
TPL="$SCRIPT_DIR/cloud-init.yaml.tpl"
if [ ! -f "$TPL" ]; then
  echo "Fetching cloud-init template ..."
  curl -fsSL "$CLOUD_INIT_URL" -o "$TMPDIR_RENDER/cloud-init.yaml.tpl" || die "could not fetch cloud-init template"
  TPL="$TMPDIR_RENDER/cloud-init.yaml.tpl"
fi

# --- Render cloud-init from the template (password via env, not argv) ----
PERL_PASSWORD="$PASSWORD" perl -pe 's/__XDRP_PASSWORD__/$ENV{PERL_PASSWORD}/g' "$TPL" > "$RENDERED"

# --- Launch --------------------------------------------------------------
if multipass info "$VM_NAME" >/dev/null 2>&1; then
  die "instance '$VM_NAME' already exists. Remove it first: multipass delete --purge $VM_NAME"
fi

echo "Launching '$VM_NAME' ($IMAGE, ${VM_CPUS}c/${VM_MEM}/${VM_DISK}) ..."
echo "(first launch installs the full desktop; this can take several minutes)"
multipass launch "$IMAGE" \
  --name "$VM_NAME" \
  --cpus "$VM_CPUS" \
  --memory "$VM_MEM" \
  --disk "$VM_DISK" \
  --cloud-init "$RENDERED" \
  --timeout "${TIMEOUT:-3600}"

# --- Report --------------------------------------------------------------
IP="$(multipass info "$VM_NAME" --format json | jq -r --arg n "$VM_NAME" '.info[$n].ipv4[0] // "unknown"')"
echo
echo "Done. '$VM_NAME' is running."
echo "Connect with Microsoft Remote Desktop (or 'Windows App') to: $IP"
echo "  Username: ubuntu"
echo "  Password: (value in OpenBao at $SECRET_PATH / $SECRET_KEY)"

# --- Tailscale in the VM (reach it from the whole tailnet) ---------------
join_vm_tailscale
