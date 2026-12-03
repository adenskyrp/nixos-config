# modules/base.nix
#
# Everything every host needs, including the headless ideapad: Nix itself,
# store maintenance, the user account, networking baseline and packet filter.
# No latency tuning and no desktop stack here -- those are workstation.nix and
# latency.nix, so a server never inherits a desktop setting by accident.
{
  config,
  pkgs,
  lib,
  ...
}: {
  imports = [./local-options.nix];

  assertions = [
    {
      assertion = !config.local.placeholderHardware;
      message = ''
        ${config.networking.hostName}: hosts/${config.networking.hostName}/hardware-configuration.nix is still the
        placeholder. Install with the NixOS installer, then replace that file with the one
        `nixos-generate-config` wrote to /mnt/etc/nixos/ on the machine.
      '';
    }
  ];

  # ---------------------------------------------------------------------------
  # REPOSITORY EVALUATION POLICIES & FLAKE STATE
  # ---------------------------------------------------------------------------
  nixpkgs.config.allowUnfree = true;

  nix.settings = {
    experimental-features = ["nix-command" "flakes"];
    trusted-users = ["root" "@wheel"];
    # 256 MiB: avoids "download buffer is full" stalls when substituting
    # large paths (kernel, mesa-git, proton) on a fast link.
    download-buffer-size = 268435456;
    # Defaults are 300 s stall / 15 s connect, each tried
    # filetransfer-retry-attempts (5) times: a stalled nyx-cache.chaotic.cx
    # cost 25 min per path during the 2026-12 desktop install. 30 s with no
    # bytes at all is a dead transfer.
    stalled-download-timeout = 30;
    connect-timeout = 5;
  };

  # ---------------------------------------------------------------------------
  # STORE MAINTENANCE (DEFERRED, NEVER CAUGHT UP MID-SESSION)
  # ---------------------------------------------------------------------------
  # All three timers MUST have persistent = false so a missed midnight/04:00
  # window while powered off or asleep is skipped rather than saturating NVMe
  # I/O immediately after login.
  #
  # GC is `nh clean all` with a keep-N floor, not nix.gc: weekly
  # `--delete-older-than 3d` could leave only the current generation, i.e. no
  # rollback entry in the boot menu. This always keeps the newest 5 system
  # generations plus everything from the last 7 days (and the same for gcroots
  # such as ./result links). nh's module hardcodes Persistent = true.
  nix.gc.automatic = false;
  programs.nh.clean = {
    enable = true;
    dates = "weekly";
    extraArgs = "--keep 5 --keep-since 7d";
  };
  systemd.timers.nh-clean.timerConfig.Persistent = lib.mkForce false;

  nix.optimise = {
    automatic = true;
    dates = ["04:00"];
    persistent = false;
  };

  services.fstrim.enable = true;
  systemd.timers.fstrim.timerConfig.Persistent = false;

  # High-speed memory compression
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 100;
  };

  # ---------------------------------------------------------------------------
  # NETWORKING BASELINE
  # ---------------------------------------------------------------------------
  networking.networkmanager = {
    enable = true;
    wifi.backend = "wpa_supplicant"; # Default, ensures iwd isn't used
  };
  networking.firewall.checkReversePath = "loose";

  # ---------------------------------------------------------------------------
  # PACKET FILTER BACKEND & PROTOCOL ATTACK SURFACE
  # ---------------------------------------------------------------------------
  networking.nftables.enable = true;
  boot.blacklistedKernelModules = [
    "dccp" # Datagram Congestion Control Protocol
    "sctp" # Stream Control Transmission Protocol
    "rds" # Reliable Datagram Sockets
    "tipc" # Transparent Inter-Process Communication
  ];

  # --- KERNEL NETWORK TUNING (FQ PACING + BBR) ---
  # `fq` is the required pacing companion for BBR. `sch_cake` is deliberately
  # absent (unshaped cake adds CPU overhead without shaping the ISP bottleneck).
  boot.kernelModules = ["tcp_bbr"];

  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";

    # Expand buffer ceilings for high-tick-rate UDP streams
    "net.core.rmem_max" = 16777216;
    "net.core.wmem_max" = 16777216;
    "net.core.rmem_default" = 262144;
    "net.core.wmem_default" = 262144;
    "net.ipv4.tcp_fastopen" = 3;
    "net.ipv4.tcp_rmem" = "4096 87380 16777216";
    "net.ipv4.tcp_wmem" = "4096 65536 16777216";
    "net.core.netdev_max_backlog" = 10000;
    "net.ipv4.tcp_window_scaling" = 1;

    # --- ANTI-SPOOFING / ANTI-AMPLIFICATION ---
    # No rp_filter sysctls: reverse-path filtering is the firewall's loose fib
    # check (checkReversePath above, IPv4 + IPv6). A strict all/default = 1 here
    # never took effect anyway (systemd sets every interface to 2; kernel uses max).
    "net.ipv4.icmp_echo_ignore_broadcasts" = 1;

    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;

    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;

    "net.ipv4.conf.all.accept_source_route" = 0;
    "net.ipv4.conf.default.accept_source_route" = 0;
    "net.ipv6.conf.all.accept_source_route" = 0;

    "net.ipv4.tcp_syncookies" = 1;
  };

  hardware.enableRedistributableFirmware = true;

  # ---------------------------------------------------------------------------
  # USER
  # ---------------------------------------------------------------------------
  users.users.crazycat = {
    isNormalUser = true;
    description = "Aden Sky";
    extraGroups = ["networkmanager" "wheel"];
    shell = pkgs.fish;
  };
  programs.fish.enable = true;

  # ---------------------------------------------------------------------------
  # BASE PACKAGES & ENVIRONMENT
  # ---------------------------------------------------------------------------
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  services.fwupd.enable = false;

  # `nh os switch` / `nh os build`: nixos-rebuild with an nvd package diff and
  # build tree. nh.clean (store maintenance above) owns GC.
  programs.nh = {
    enable = true;
    flake = "/home/crazycat/nixos-config";
  };

  environment.systemPackages = with pkgs; [
    vim
    btop
    wget
    ethtool
    git
    pciutils
    lm_sensors
    htop
    ripgrep
    fd
    dig # bind's dnsutils output (dig, nslookup, delv, nsupdate)
  ];
}
