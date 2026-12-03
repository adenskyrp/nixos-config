# Dell Latitude 3590 -- everyday laptop.
#
# Same Hyprland session and home profile as the desktop (base + workstation),
# none of the desktop's latency tuning (latency.nix, CPU isolation, IRQ pins,
# mitigations=off, pcie_aspm=off, CachyOS kernel). Power behaviour starts at
# kernel/NixOS defaults on purpose: measure battery life first, then add only
# what measurably helps.
#
# Every line that depends on the physical machine is marked VERIFY with the
# command that checks it. Nothing here has been checked against the hardware.
{
  config,
  pkgs,
  lib,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/base.nix
    ../../modules/workstation.nix
  ];

  networking.hostName = "latitude";

  # VERIFY: UEFI boot. From the installer: `ls /sys/firmware/efi` must list
  # files. If it does not exist the machine booted in legacy/CSM mode: switch
  # the BIOS to UEFI before installing rather than changing this to GRUB.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 15;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  # Stock NixOS kernel (no boot.kernelPackages): this machine has no latency
  # target that would justify an out-of-tree kernel and its cache dependency.

  # Hyprland: one catch-all rule, preferred mode on whatever connector exists.
  # VERIFY after first login: `hyprctl monitors` -- replace with an explicit
  # rule for the internal panel (e.g. eDP-1) once its name and mode are known.
  local.hardware.monitors = [
    ''hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })''
  ];

  # VERIFY at install: must equal the value nixos-generate-config writes into
  # /mnt/etc/nixos/configuration.nix on this machine. Never change it later.
  system.stateVersion = "26.11";
}
