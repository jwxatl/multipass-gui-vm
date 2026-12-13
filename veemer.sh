#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# THE VEEMER — the vm-with-a-gui setter upper
#
# Bootstraps and provisions a repeatable Ubuntu GUI VM on macOS via Multipass,
# joins it to your Tailscale tailnet, and (optionally) mounts a shared folder
# from your Mac into the VM. Works on a brand-new machine: no git, Homebrew,
# Multipass, Tailscale, or OpenBao CLI required up front.
#
#   curl -fsSL https://github.com/jwxatl/multipass-gui-vm/archive/refs/heads/main.tar.gz | tar xz
#   cd multipass-gui-vm-main && ./veemer.sh
#
# Download-then-run (NOT `curl | bash`) — it needs your interactive input.
# ============================================================================

# --- Config (override via env vars; the prompts use these as defaults) ----
VM_NAME="${VM_NAME:-ubuntu-gui}"
IMAGE="${IMAGE:-24.04}"             # Ubuntu image used when no template is set
VM_CPUS="${VM_CPUS:-2}"
VM_MEM="${VM_MEM:-4G}"
VM_DISK="${VM_DISK:-20G}"

BAO_ADDR="${BAO_ADDR:-http://127.0.0.1:8200}"
SECRET_PATH="${SECRET_PATH:-secret/vm-template}"
SECRET_KEY="${SECRET_KEY:-pw}"

AUTO_INSTALL="${AUTO_INSTALL:-1}"   # 0 = don't auto-install missing tools
TAILSCALE_JOIN="${TAILSCALE_JOIN:-1}" # 0 = don't join the VM to the tailnet

TEMPLATE_IMAGE="${TEMPLATE_IMAGE:-}"  # remote image name/URL — skips cloud-init when set
SHARED_DIR="${SHARED_DIR:-}"          # Mac folder to mount into the VM (empty = none)
MOUNT_TYPE="${MOUNT_TYPE:-native}"    # native (fast, one restart) | classic

# OpenBao machine identity (AppRole) for the VM. Set both ROLE_ID and SECRET_ID
# to install the bao agent in the VM (auto-auth, keeps a fresh token); empty = skip.
VM_BAO_ADDR="${VM_BAO_ADDR:-https://macbook-air-m1.tail4d2327.ts.net}"  # tailnet route
VM_BAO_ROLE_ID="${VM_BAO_ROLE_ID:-}"
VM_BAO_SECRET_ID="${VM_BAO_SECRET_ID:-}"
BAO_VERSION="${BAO_VERSION:-2.7.3}"   # OpenBao client version to install in the VM

CLOUD_INIT_URL="${CLOUD_INIT_URL:-https://raw.githubusercontent.com/jwxatl/multipass-gui-vm/main/cloud-init.yaml.tpl}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || pwd)"
TMPDIR_RENDER="$(mktemp -d)"
RENDERED="$TMPDIR_RENDER/cloud-init.yaml"
trap 'rm -rf "$TMPDIR_RENDER"' EXIT

# --- Output styling (colors only when stdout is a terminal) ---------------
if [ -t 1 ]; then
  C_RESET=$'\e[0m';  C_BOLD=$'\e[1m';   C_DIM=$'\e[2m'
  C_CYAN=$'\e[36m';  C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'
  C_RED=$'\e[31m';   C_MAGENTA=$'\e[35m'
else
  C_RESET=''; C_BOLD=''; C_DIM=''; C_CYAN=''; C_GREEN=''; C_YELLOW=''; C_RED=''; C_MAGENTA=''
fi

rule() { printf '%s\n' "${C_DIM}────────────────────────────────────────────────────────${C_RESET}"; }
step() { printf '\n%s\n' "${C_CYAN}${C_BOLD}◆ $*${C_RESET}"; }
ok()   { printf '%s\n' "${C_GREEN}${C_BOLD}✓ $*${C_RESET}"; }
warn() { printf '%s\n' "${C_YELLOW}${C_BOLD}! $*${C_RESET}"; }
info() { printf '   %s\n' "${C_DIM}$*${C_RESET}"; }
die()  { printf '%s\n' "${C_RED}${C_BOLD}✗ $*${C_RESET}" >&2; exit 1; }

# askv <var-name> <prompt> <default> — prompt (to stderr) and assign the answer.
askv() {
  local var="$1" text="$2" default="$3" shown='' ans
  [ -n "$default" ] && shown=" ${C_DIM}[$default]${C_RESET}"
  printf '   %s%s%s%s: ' "${C_BOLD}" "$text" "${C_RESET}" "$shown"
  IFS= read -r ans
  [ -z "$ans" ] && ans="$default"
  printf -v "$var" '%s' "$ans"
}

# ask_secret <var-name> <prompt> <default> — like askv but hides input (secrets).
ask_secret() {
  local var="$1" text="$2" default="$3" shown='' ans
  [ -n "$default" ] && shown=" ${C_DIM}[set]${C_RESET}"
  printf '   %s%s%s%s: ' "${C_BOLD}" "$text" "${C_RESET}" "$shown"
  IFS= read -rs ans
  printf '\n'
  [ -z "$ans" ] && ans="$default"
  printf -v "$var" '%s' "$ans"
}

validate_name() {
  [[ "$1" =~ ^[a-zA-Z][a-zA-Z0-9-]*[a-zA-Z0-9]$ ]]
}

banner() {
  printf '\n'
  printf '  %s\n' "${C_CYAN}${C_BOLD}  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
  printf '  %s\n' "${C_BOLD}   T H E   V E E M E R${C_RESET}"
  printf '  %s\n' "${C_DIM}   the vm-with-a-gui setter upper${C_RESET}"
  printf '  %s\n' "${C_CYAN}${C_BOLD}  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
  printf '  %s\n' "${C_DIM}   jwaix · multipass-gui-vm${C_RESET}"
  printf '\n'
}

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
  info "Homebrew not found — installing it (prompts for your password, and may pop an Xcode Command Line Tools license dialog)."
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
  info "installing $pkg ..."
  if [ "$mode" = cask ]; then
    brew install --cask "$pkg" || die "failed to install cask $pkg"
  else
    brew install "$pkg" || die "failed to install $pkg"
  fi
}

# --- Tailscale (on the Mac) ----------------------------------------------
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
      info "installing Tailscale ..."
      brew install --cask tailscale || die "failed to install Tailscale"
      open -a Tailscale 2>/dev/null || true
      for i in $(seq 1 30); do TS="$(find_tailscale)" && break; sleep 2; done
    fi
    TS="$(find_tailscale)" || die "Tailscale not found (AUTO_INSTALL=0 skips auto-install)."
  fi

  [ -d "/Applications/Tailscale.app" ] && open -a Tailscale 2>/dev/null || true
  for i in $(seq 1 30); do "$TS" status --json >/dev/null 2>&1 && break; sleep 2; done

  if "$TS" status --json 2>/dev/null | jq -e '.Self.UserID != null' >/dev/null 2>&1; then
    ok "Tailscale connected"
    return 0
  fi

  echo
  echo "  Tailscale login required. A browser window will open — log in there, then"
  echo "  come back; this script waits for you."
  echo
  "$TS" up &
  pid=$!
  for i in $(seq 1 90); do
    if "$TS" status --json 2>/dev/null | jq -e '.Self.UserID != null' >/dev/null 2>&1; then
      wait "$pid" 2>/dev/null || true
      ok "Tailscale connected"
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
  [ "$TAILSCALE_JOIN" = "1" ] || { info "Skipping Tailscale-in-VM (TAILSCALE_JOIN=0)."; return 0; }

  local TS_URL TS_IP TS_DNS i
  step "Installing Tailscale inside the VM"
  multipass exec "$VM_NAME" -- bash -c 'sudo curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg -o /usr/share/keyrings/tailscale-archive-keyring.gpg && sudo curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list -o /etc/apt/sources.list.d/tailscale.list && sudo apt-get update -qq && sudo apt-get install -y tailscale' \
    || die "failed to install Tailscale in the VM"

  multipass exec "$VM_NAME" -- bash -c 'sudo nohup tailscale up >/tmp/ts-up.log 2>&1 &' || true

  for i in $(seq 1 30); do
    TS_URL="$(multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null | jq -r '.AuthURL // empty' 2>/dev/null)"
    [ -n "$TS_URL" ] && break
    sleep 1
  done

  echo
  if [ -n "$TS_URL" ]; then
    printf '   %sOpen this URL in a browser to add the VM to your tailnet:%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}"
    printf '   %s\n' "$TS_URL"
  else
    echo "  Run this in another terminal and open the printed URL to log in:"
    echo "    multipass exec $VM_NAME -- sudo tailscale up"
  fi
  echo
  info "Waiting for you to authenticate ..."
  for i in $(seq 1 300); do
    if multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null \
         | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done

  if ! multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null \
         | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
    warn "Tailscale login in the VM did not complete. Finish it manually: multipass exec $VM_NAME -- sudo tailscale up"
    return 0
  fi

  TS_DNS="$(multipass exec "$VM_NAME" -- sudo tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' 2>/dev/null)"
  TS_DNS="${TS_DNS%.}"
  TS_IP="$(multipass exec "$VM_NAME" -- sudo tailscale ip -4 2>/dev/null | head -1)"

  ok "'$VM_NAME' is on your tailnet"
  [ -n "$TS_DNS" ] && info "Address:  $TS_DNS"
  [ -n "$TS_IP" ]  && info "IP:       $TS_IP"
}

# --- Shared folder mount -------------------------------------------------
mount_shared() {
  local src="$SHARED_DIR" i
  mkdir -p "$src"
  step "Mounting shared folder"
  info "$src  ->  $VM_NAME:/home/ubuntu/Shared"
  if [ "$MOUNT_TYPE" = "native" ]; then
    multipass set local.privileged-mounts=true >/dev/null 2>&1 || true
    info "Native mount needs the VM stopped — restarting it once ..."
    multipass stop "$VM_NAME" >/dev/null 2>&1 || die "failed to stop VM for native mount"
    multipass mount --type native "$src" "$VM_NAME:/home/ubuntu/Shared" || die "native mount failed"
    multipass start "$VM_NAME" >/dev/null 2>&1 || die "failed to start VM after native mount"
    for i in $(seq 1 90); do
      if multipass exec "$VM_NAME" -- true >/dev/null 2>&1; then break; fi
      sleep 2
    done
  else
    multipass mount "$src" "$VM_NAME:/home/ubuntu/Shared" || die "mount failed"
  fi
  ok "Mounted at /home/ubuntu/Shared"
}

# --- OpenBao agent in the VM (AppRole auto-auth) --------------------------
# Installs the bao client, drops an agent config that logs in with AppRole and
# keeps a fresh token at /var/run/veemer/bao-token (renews + re-authenticates
# automatically). Needs the tailnet up, so it's called after join_vm_tailscale.
setup_openbao_agent() {
  [ -n "$VM_BAO_ROLE_ID" ] && [ -n "$VM_BAO_SECRET_ID" ] || { info "Skipping OpenBao agent (VM_BAO_ROLE_ID/VM_BAO_SECRET_ID not set)."; return 0; }

  local i
  step "Installing OpenBao client in the VM"
  multipass exec "$VM_NAME" -- bash -c "curl -fsSL -o /tmp/bao.tar.gz 'https://github.com/openbao/openbao/releases/download/v${BAO_VERSION}/openbao_${BAO_VERSION}_linux_arm64.tar.gz' && sudo tar -xzf /tmp/bao.tar.gz -C /usr/local/bin bao && rm -f /tmp/bao.tar.gz" \
    || die "failed to install bao in the VM"
  multipass exec "$VM_NAME" -- bao version >/dev/null 2>&1 || die "bao binary not functional in the VM"

  # Credentials — written to temp files and transferred so the secret never
  # appears on a command line.
  printf '%s' "$VM_BAO_ROLE_ID"   > "$TMPDIR_RENDER/role-id"
  printf '%s' "$VM_BAO_SECRET_ID" > "$TMPDIR_RENDER/secret-id"
  chmod 600 "$TMPDIR_RENDER/secret-id"
  multipass transfer "$TMPDIR_RENDER/role-id"   "$VM_NAME:/tmp/role-id"
  multipass transfer "$TMPDIR_RENDER/secret-id" "$VM_NAME:/tmp/secret-id"
  multipass exec "$VM_NAME" -- bash -c 'sudo mkdir -p /etc/veemer && sudo install -m 0644 /tmp/role-id /etc/veemer/role-id && sudo install -m 0600 /tmp/secret-id /etc/veemer/secret-id && rm -f /tmp/role-id /tmp/secret-id'

  # Agent config (the top-level block is still named `vault`, not `openbao`).
  cat > "$TMPDIR_RENDER/bao-agent.hcl" <<EOF
vault {
  address = "$VM_BAO_ADDR"
}

auto_auth {
  method "approle" {
    config = {
      role_id_file_path   = "/etc/veemer/role-id"
      secret_id_file_path = "/etc/veemer/secret-id"
    }
  }

  sink "file" {
    config = {
      path = "/var/run/veemer/bao-token"
    }
  }
}
EOF

  cat > "$TMPDIR_RENDER/bao-agent.service" <<'EOF'
[Unit]
Description=OpenBao Agent (auto-auth)
After=network-online.target
Wants=network-online.target

[Service]
ExecStartPre=/bin/mkdir -p /var/run/veemer
ExecStart=/usr/local/bin/bao agent -config=/etc/veemer/bao-agent.hcl
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  multipass transfer "$TMPDIR_RENDER/bao-agent.hcl"    "$VM_NAME:/tmp/bao-agent.hcl"
  multipass transfer "$TMPDIR_RENDER/bao-agent.service" "$VM_NAME:/tmp/bao-agent.service"
  multipass exec "$VM_NAME" -- bash -c 'sudo install -m 0644 /tmp/bao-agent.hcl /etc/veemer/bao-agent.hcl && sudo install -m 0644 /tmp/bao-agent.service /etc/systemd/system/bao-agent.service && rm -f /tmp/bao-agent.hcl /tmp/bao-agent.service && sudo systemctl daemon-reload && sudo systemctl enable bao-agent'

  step "Starting the OpenBao agent"
  multipass exec "$VM_NAME" -- sudo systemctl start bao-agent
  for i in $(seq 1 15); do
    if multipass exec "$VM_NAME" -- test -s /var/run/veemer/bao-token 2>/dev/null; then break; fi
    sleep 2
  done

  if multipass exec "$VM_NAME" -- test -s /var/run/veemer/bao-token 2>/dev/null; then
    ok "OpenBao agent logged in; token refreshed at /var/run/veemer/bao-token"
  else
    warn "Agent hasn't produced a token yet — check: multipass exec $VM_NAME -- journalctl -u bao-agent -n 20"
  fi
}

# --- OpenBao address -----------------------------------------------------
resolve_bao_addr() {
  if curl -fsS -m 5 "$BAO_ADDR/v1/sys/health" >/dev/null 2>&1; then
    return 0
  fi
  echo "  No OpenBao reachable at $BAO_ADDR."
  echo "  On a fresh machine, reach your OpenBao over Tailscale, e.g."
  echo "    https://<your-openbao-host>.ts.net"
  read -rp "  Enter the OpenBao address (leave blank to keep $BAO_ADDR): " entered
  [ -n "$entered" ] && BAO_ADDR="$entered"
  curl -fsS -m 5 "$BAO_ADDR/v1/sys/health" >/dev/null 2>&1 \
    || die "OpenBao not reachable at $BAO_ADDR. Check the address and that Tailscale is connected."
}

# ============================================================================
# Main
# ============================================================================

banner

# --- Interactive prompts (only when stdin is a terminal) ------------------
if [ -t 0 ]; then
  step "Configuration"
  NAME_DEFAULT="$VM_NAME"
  askv VM_NAME "VM name" "$NAME_DEFAULT"
  while ! validate_name "$VM_NAME"; do
    warn "Invalid name — letters, numbers, hyphens; start with a letter; end alphanumeric."
    askv VM_NAME "VM name" "$NAME_DEFAULT"
  done
  askv VM_CPUS "CPUs" "$VM_CPUS"
  askv VM_MEM "Memory" "$VM_MEM"
  askv VM_DISK "Disk size" "$VM_DISK"

  askv SHARED_YN "Mount a shared folder from this Mac into the VM" "n"
  case "$SHARED_YN" in
    y|Y|yes|YES)
      askv SHARED_DIR "  Folder to share" "${SHARED_DIR:-$HOME/Shared}"
      askv MOUNT_TYPE "  Mount type — native (fast, one restart) or classic (no restart)" "${MOUNT_TYPE:-native}"
      ;;
    *) SHARED_DIR=""; ;;
  esac

  askv BAO_YN "Set up OpenBao machine identity (AppRole agent) in the VM" "n"
  case "$BAO_YN" in
    y|Y|yes|YES)
      askv VM_BAO_ROLE_ID "  AppRole role ID" "$VM_BAO_ROLE_ID"
      ask_secret VM_BAO_SECRET_ID "  AppRole secret ID" "$VM_BAO_SECRET_ID"
      ;;
    *) VM_BAO_ROLE_ID=""; VM_BAO_SECRET_ID=""; ;;
  esac
else
  info "Non-interactive run — using configured/default values."
fi

# --- Bootstrap tools -----------------------------------------------------
if [ "$AUTO_INSTALL" = "1" ]; then
  step "Ensuring tools"
  setup_brew
  need multipass multipass cask   # .pkg installer — prompts for your sudo password
  need bao       openbao          # formula that provides the `bao` CLI
  need jq        jq
fi
for c in multipass bao jq perl curl; do
  command -v "$c" >/dev/null 2>&1 || die "'$c' not found (AUTO_INSTALL=0 skips auto-install)."
done

ensure_tailscale

# --- Launch (template image, or cloud-init build) -------------------------
if multipass info "$VM_NAME" >/dev/null 2>&1; then
  die "instance '$VM_NAME' already exists — remove it first: multipass delete --purge $VM_NAME"
fi

if [ -n "$TEMPLATE_IMAGE" ]; then
  step "Launching VM from template image"
  info "Template: $TEMPLATE_IMAGE"
  multipass launch "$TEMPLATE_IMAGE" \
    --name "$VM_NAME" --cpus "$VM_CPUS" --memory "$VM_MEM" --disk "$VM_DISK" \
    --timeout "${TIMEOUT:-3600}"
  warn "Template image used — desktop and password are assumed pre-installed/known."
else
  step "Connecting to OpenBao"
  resolve_bao_addr
  export BAO_ADDR
  if ! bao token lookup >/dev/null 2>&1; then
    # Clear any stale/corrupt cached token so `bao login` prompts cleanly.
    rm -f "$HOME/.vault-token" "$HOME/.bao-token" 2>/dev/null || true
    unset VAULT_TOKEN BAO_TOKEN 2>/dev/null || true
    info "Log in to OpenBao ($BAO_ADDR):"
    bao login -no-print || die "OpenBao login failed"
  fi

  PASSWORD="$(bao kv get -format=json "$SECRET_PATH" 2>/dev/null \
    | jq -r --arg k "$SECRET_KEY" '.data.data[$k] // empty')"
  [ -n "$PASSWORD" ] || die "secret '$SECRET_PATH' has no key '$SECRET_KEY'. Create it: bao kv put $SECRET_PATH $SECRET_KEY='<password>'"

  TPL="$SCRIPT_DIR/cloud-init.yaml.tpl"
  if [ ! -f "$TPL" ]; then
    info "Fetching cloud-init template ..."
    curl -fsSL "$CLOUD_INIT_URL" -o "$TMPDIR_RENDER/cloud-init.yaml.tpl" || die "could not fetch cloud-init template"
    TPL="$TMPDIR_RENDER/cloud-init.yaml.tpl"
  fi
  PERL_PASSWORD="$PASSWORD" perl -pe 's/__XDRP_PASSWORD__/$ENV{PERL_PASSWORD}/g' "$TPL" > "$RENDERED"

  step "Launching VM"
  info "First launch installs the desktop — this takes a few minutes."
  multipass launch "$IMAGE" \
    --name "$VM_NAME" --cpus "$VM_CPUS" --memory "$VM_MEM" --disk "$VM_DISK" \
    --cloud-init "$RENDERED" \
    --timeout "${TIMEOUT:-3600}"
  ok "'$VM_NAME' launched"
fi

# --- Shared folder -------------------------------------------------------
if [ -n "$SHARED_DIR" ]; then
  mount_shared
fi

# --- Tailscale in the VM --------------------------------------------------
if [ "$TAILSCALE_JOIN" = "1" ]; then
  join_vm_tailscale
fi

# --- OpenBao agent in the VM (needs the tailnet up) -----------------------
setup_openbao_agent

# --- Summary -------------------------------------------------------------
IP="$(multipass info "$VM_NAME" --format json | jq -r --arg n "$VM_NAME" '.info[$n].ipv4[0] // "unknown"')"
printf '\n'
rule
printf '  %s\n' "${C_GREEN}${C_BOLD}✓ $VM_NAME is ready${C_RESET}"
rule
printf '   %sRDP (this Mac):           %s%s:3389%s\n' "${C_DIM}" "${C_BOLD}" "$IP" "${C_RESET}"
if [ "$TAILSCALE_JOIN" = "1" ]; then
  printf '   %sRDP (any tailnet device): %s%s:3389%s\n' "${C_DIM}" "${C_BOLD}" "$VM_NAME" "${C_RESET}"
  printf '   %sSSH (any tailnet device): %sssh ubuntu@%s%s\n' "${C_DIM}" "${C_BOLD}" "$VM_NAME" "${C_RESET}"
fi
if [ -n "$SHARED_DIR" ]; then
  printf '   %sShared folder:            %s/home/ubuntu/Shared%s\n' "${C_DIM}" "${C_BOLD}" "${C_RESET}"
fi
printf '\n'
printf '   %sUsername: %subuntu%s\n' "${C_DIM}" "${C_BOLD}" "${C_RESET}"
if [ -z "$TEMPLATE_IMAGE" ]; then
  printf '   %sPassword: %sin OpenBao at %s / %s%s\n' "${C_DIM}" "${C_BOLD}" "$SECRET_PATH" "$SECRET_KEY" "${C_RESET}"
else
  printf '   %sPassword: %sthe template image%s\n' "${C_DIM}" "${C_BOLD}" "${C_RESET}"
fi
printf '\n'
