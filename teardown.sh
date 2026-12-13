#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# Teardown: remove the Multipass VM stack so veemer.sh can be re-run from a
# clean state. Keeps Homebrew, Tailscale, and the OpenBao CLI — this only
# tears down Multipass (instances, daemon, cask, leftover data) plus any cached
# OpenBao token.
#
# Run it download-then-run (NOT `curl | bash`) because it needs your sudo
# password interactively:
#
#   curl -fsSL https://raw.githubusercontent.com/jwxatl/multipass-gui-vm/main/teardown.sh -o teardown.sh && bash teardown.sh
# ============================================================================

die() { echo "ERROR: $*" >&2; exit 1; }

# 1. Purge all instances and stop them (if multipass is still installed).
if command -v multipass >/dev/null 2>&1; then
  echo "-> purging all Multipass instances ..."
  multipass delete --purge --all 2>/dev/null || true
  multipass stop --all 2>/dev/null || true
fi

# 2. Stop the daemon if it's running.
if pgrep -q -f multipassd; then
  echo "-> stopping multipassd ..."
  sudo pkill -f multipassd 2>/dev/null || true
fi

# 3. Uninstall the cask (removes the app + daemon + launchd entries).
if brew list --cask 2>/dev/null | grep -q '^multipass$'; then
  echo "-> uninstalling the Multipass cask (prompts for your password) ..."
  brew uninstall --cask multipass || die "multipass uninstall failed"
fi

# 4. Remove leftover data.
rm -rf "$HOME/Library/Application Support/multipass-client-certificate" 2>/dev/null || true
sudo rm -rf "/var/root/Library/Application Support/multipass"  2>/dev/null || true
sudo rm -rf "/var/root/Library/Application Support/multipassd" 2>/dev/null || true

# 5. Clear any cached OpenBao token so the next login prompts cleanly.
rm -f "$HOME/.vault-token" "$HOME/.bao-token" 2>/dev/null || true

echo
echo "Teardown complete. Start over with:"
echo "  curl -fsSL https://github.com/jwxatl/multipass-gui-vm/archive/refs/heads/main.tar.gz | tar xz && cd multipass-gui-vm-main && ./veemer.sh"
