#!/usr/bin/env bash
# Turn a fresh NixOS install (graphical or minimal installer) into one of the
# flake's hosts. Run as your user from the cloned repo; asks for sudo once.
#
#   nix-shell -p git --run 'git clone https://github.com/adenskyrp/nixos-config ~/nixos-config'
#   ~/nixos-config/scripts/adopt-host.sh desktop
#
# What it does, in order (stops at the first problem):
#   1. copies /etc/nixos/hardware-configuration.nix into hosts/<host>/
#   2. copies the installer's system.stateVersion into hosts/<host>/configuration.nix
#   3. checks the EFI partition is mounted at /boot (what the config expects)
#   4. git add -A (flakes ignore untracked files)
#   5. nixos-rebuild boot (NOT switch): the new system starts at the next boot,
#      and the installer's generation stays in the boot menu as a fallback.
#      Flakes and Chaotic's cache are passed on the command line, so the
#      installer's /etc/nixos/configuration.nix needs no editing.
set -euo pipefail

host=${1:?usage: adopt-host.sh <desktop|latitude|ideapad>}
repo=$(cd "$(dirname "$0")/.." && pwd)
etc=${ETC_NIXOS:-/etc/nixos} # override only for testing
hostdir="$repo/hosts/$host"

die() { echo "adopt-host: $*" >&2; exit 1; }

# git is not installed on a fresh system: re-run inside a shell that has it.
if ! command -v git >/dev/null; then
  exec nix-shell -p git --run "$(printf '%q ' "$0" "$@")"
fi

[ -f "$hostdir/configuration.nix" ] || die "no host '$host' in $repo/hosts"
[ -f "$etc/hardware-configuration.nix" ] || die "$etc/hardware-configuration.nix not found (run nixos-generate-config)"

if [ "$host" = ideapad ] && grep -q '^  sshKeys = \[\];' "$hostdir/configuration.nix"; then
  die "add your SSH public key to sshKeys in hosts/ideapad/configuration.nix first"
fi

# 1. hardware description
cp "$etc/hardware-configuration.nix" "$hostdir/hardware-configuration.nix"
echo "adopt-host: copied hardware-configuration.nix"

# 2. stateVersion from the installer's config
sv=$(sed -n 's/^[[:space:]]*system\.stateVersion[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$etc/configuration.nix" | head -n1)
[ -n "$sv" ] || die "could not read system.stateVersion from $etc/configuration.nix"
grep -q 'system\.stateVersion = "' "$hostdir/configuration.nix" || die "no system.stateVersion line in $hostdir/configuration.nix"
sed -i "s/system\.stateVersion = \"[^\"]*\";/system.stateVersion = \"$sv\";/" "$hostdir/configuration.nix"
echo "adopt-host: stateVersion = $sv"

# 3. EFI mount point: the host configs use the default (/boot)
if [ -z "${ETC_NIXOS:-}" ]; then
  if findmnt -n /boot/efi >/dev/null 2>&1; then
    die "EFI partition is mounted at /boot/efi, the config expects /boot. Stop here and ask before changing it."
  fi
  findmnt -n /boot >/dev/null 2>&1 || die "nothing mounted at /boot"
fi

# 4. make the new files visible to the flake
git -C "$repo" add -A
echo "adopt-host: staged changes (not committed)"

# 5. build into the next boot
if [ -n "${DRY_RUN:-}" ]; then
  echo "adopt-host: DRY_RUN set, skipping nixos-rebuild"
  exit 0
fi
sudo nixos-rebuild boot --flake "$repo#$host" \
  --option extra-experimental-features "nix-command flakes" \
  --option extra-substituters "https://nyx-cache.chaotic.cx/" \
  --option extra-trusted-public-keys "nyx-cache.chaotic.cx:dJxTrgMC3V3cFfyIiBQDQorG6k1LsqurH/srpMSq7qk="

echo
echo "adopt-host: done. Reboot into the new system: sudo reboot"
echo "adopt-host: if it misbehaves, pick the previous entry in the boot menu."
