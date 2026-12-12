#!/usr/bin/env bash
set -euo pipefail

# Spin up a repeatable Ubuntu GUI VM with Multipass.
# The RDP password is read from OpenBao at provision time and injected into
# cloud-init, so no secret is ever committed to this repo.

# --- Config (override via env vars) -------------------------------------
VM_NAME="${VM_NAME:-ubuntu-gui}"
IMAGE="${IMAGE:-24.04}"          # Ubuntu image; "lts" also works
VM_CPUS="${VM_CPUS:-2}"
VM_MEM="${VM_MEM:-4G}"
VM_DISK="${VM_DISK:-20G}"

BAO_ADDR="${BAO_ADDR:-http://127.0.0.1:8200}"
SECRET_PATH="${SECRET_PATH:-secret/multipass}"
SECRET_KEY="${SECRET_KEY:-xrdp_password}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/cloud-init.yaml.tpl"
TMPDIR_RENDER="$(mktemp -d)"
RENDERED="$TMPDIR_RENDER/cloud-init.yaml"

die() { echo "ERROR: $*" >&2; exit 1; }

# Never leave the rendered file (contains the plaintext password) behind.
trap 'rm -rf "$TMPDIR_RENDER"' EXIT

# --- Prereqs ------------------------------------------------------------
command -v multipass >/dev/null 2>&1 || die "multipass not found. Install: brew install --cask multipass"
command -v bao        >/dev/null 2>&1 || die "bao (OpenBao CLI) not found."
command -v jq         >/dev/null 2>&1 || die "jq not found."
command -v python3    >/dev/null 2>&1 || die "python3 not found."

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
XDRP_PASSWORD="$PASSWORD" python3 - <<'PY'
import os, sys
tpl = open(os.environ["TPL"], encoding="utf-8").read()
out = tpl.replace("__XDRP_PASSWORD__", os.environ["XDRP_PASSWORD"])
open(os.environ["RENDERED"], "w", encoding="utf-8").write(out)
PY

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
