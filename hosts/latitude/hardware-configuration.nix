# PLACEHOLDER -- not this machine's hardware description.
#
# Install with the NixOS installer, then replace this whole file with the
# hardware-configuration.nix that `nixos-generate-config --root /mnt` writes
# on the latitude itself (file systems by UUID, initrd modules, CPU microcode).
# Until then base.nix refuses to evaluate this host (local.placeholderHardware),
# so a build can never boot from the made-up device below.
{lib, ...}: {
  local.placeholderHardware = true;

  fileSystems."/" = {
    device = "/dev/disk/by-label/PLACEHOLDER";
    fsType = "ext4";
  };

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
