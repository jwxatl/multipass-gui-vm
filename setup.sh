#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# Spin up a repeatable Ubuntu GUI VM with Multipass + OpenBao-backed password.
#
# Bootstraps Homebrew, Multipass, the OpenBao CLI and jq if they are missing,
# so it works on a brand-new macOS system. The RDP password is read from
# OpenBao at provision time and injected into cloud-init; no secret is ever
# committed to this repo.
# ============================================================================

# --- Config (override via env vars) -------------------------------------
VM_NAME="${VM_NAME:-ubuntu-gui}"
IMAGE="${IMAGE:-24.04}"          # Ubuntu image; "lts" also works
VM_CPUS="${VM_CPUS:-2}"
VM_MEM="${VM_MEM:-4G}"
VM_DISK="${VM_DISK:-20G}"

BAO_ADDR="${BAO_ADDR:-http://127.0.0.1:8200}"
SECRET_PATH="${SECRET_PATH:-secret/multipass}"
SECRET_KEY="${SECRET_KEY:-xrdp_password}"

# Set AUTO_INSTALL=0 to skip auto-installing missing tools (they must exist).
AUTO_INSTALL="${AUTO_INSTALL:-1}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/cloud-init.yaml.tpl"
TMPDIR_RENDER="$(mktemp -d)"
RENDERED="$TMPDIR_RENDER/cloud-init.yaml"

die() { echo "ERROR: $*" >&2; exit 1; }

# Never leave the rendered file (contains the plaintext password) behind.
trap 'rm -rf "$TMPDIR_RENDER"' EXIT

# --- Bootstrap prerequisites ---------------------------------------------
setup_brew() {
  command -v brew >/dev/null 2>&1 && return 0
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then
      eval "$("$b" shellenv)"
      return 0
    fi
  done
  echo "Homebrew not found — installing it now (this prompts for your password)."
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

if [ "$AUTO_INSTALL" = "1" ]; then
  setup_brew
  need multipass multipass cask   # .pkg installer — prompts for your sudo password
  need bao       openbao          # formula that provides the `bao` CLI
  need jq        jq
fi

for c in multipass bao jq perl; do
  command -v "$c" >/dev/null 2>&1 || die "'$c' not found (AUTO_INSTALL=0 skips auto-install)."
done

# --- Authenticate to OpenBao --------------------------------------------
export BAO_ADDR
if ! bao token lookup >/dev/null 2>&1; then
  echo "Not authenticated to OpenBao ($BAO_ADDR). Log in now:"
  bao login || die "OpenBao login failed"
fi

# --- Read the RDP password from OpenBao ----------------------------------
PASSWORD="$(bao kv get -format=json "$SECRET_PATH" 2>/dev/null \
  | jq -r --arg k "$SECRET_KEY" '.data.data[$k] // empty')"
[ -n "$PASSWORD" ] || die "secret '$SECRET_PATH' has no key '$SECRET_KEY'. Create it with: bao kv put $SECRET_PATH $SECRET_KEY='<password>'"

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
  --timeout 1800

# --- Report --------------------------------------------------------------
IP="$(multipass info "$VM_NAME" --format json | jq -r --arg n "$VM_NAME" '.info[$n].ipv4[0] // "unknown"')"
echo
echo "Done. '$VM_NAME' is running."
echo "Connect with Microsoft Remote Desktop to: $IP"
echo "  Username: ubuntu"
echo "  Password: (value in OpenBao at $SECRET_PATH / $SECRET_KEY)"
