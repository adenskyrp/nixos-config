# modules/latency.nix
#
# Desktop-only latency tuning that costs power or generality: C-state cap,
# RCU offload off the game cores, nix builds escaping the background cpuset,
# radio/USB/NVMe power-saving disabled, memory-compaction heuristics.
# Requires the host to declare its CPU layout in local.hardware.
{
  config,
  pkgs,
  lib,
  ...
}: let
  hw = config.local.hardware;
in {
  imports = [./local-options.nix];

  assertions = [
    {
      assertion = hw.gameCores != null && hw.backgroundCores != null && hw.allCores != null;
      message = "latency.nix needs local.hardware.{gameCores,backgroundCores,allCores} set for ${config.networking.hostName}.";
    }
  ];

  # ---------------------------------------------------------------------------
  # CPUIDLE C-STATE CEILING & RESUME HOOKS
  # ---------------------------------------------------------------------------
  # Without a cpuidle driver (firmware publishes no _CST, e.g. desktop BIOS with
  # Global C-state Control off) cores only ever HLT into C1, so there is nothing
  # to cap: warn instead of failing the unit, and start working as soon as the
  # firmware exposes C-states, with no config edit.
  systemd.services.cpu-idle-limit = lib.mkIf hw.capCstates {
    description = "Cap cpuidle (disable states with exit latency >= capCstatesLatency)";
    wantedBy = ["multi-user.target"];
    after = ["systemd-modules-load.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "cpu-idle-limit" ''
        read -r drv < /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null || drv=none
        if [ "$drv" = none ]; then
          echo "cpu-idle-limit: WARNING no cpuidle driver bound (firmware has no _CST); cores stay in C0/C1" >&2
          exit 0
        fi
        exec ${config.boot.kernelPackages.cpupower}/bin/cpupower idle-set -D ${toString hw.capCstatesLatency}
      '';
    };
  };

  powerManagement.resumeCommands = lib.mkIf hw.capCstates ''
    ${pkgs.systemd}/bin/systemctl restart cpu-idle-limit.service || true
  '';

  # ---------------------------------------------------------------------------
  # CPU SCHEDULER
  # ---------------------------------------------------------------------------
  # No sched-ext scheduler is loaded: the CachyOS kernel's own BORE
  # (Burst-Oriented Response Enhancer) EEVDF variant is used as-is, which
  # measured better on this machine than scx_lavd (tested 2026-08-20).
  # Hosts must select linuxPackages_cachyos-bore explicitly; plain
  # linuxPackages_cachyos became clang-LTO without BORE (found 2026-11-08,
  # so the 08-20 comparison may have been against a non-BORE kernel).

  # ---------------------------------------------------------------------------
  # NIX BUILDS: ALL CORES, HIGH PRIORITY
  # ---------------------------------------------------------------------------
  # Every system service inherits Manager.CPUAffinity = backgroundCores, and
  # system.slice is cpuset-confined to it, so builds ran on 4 threads (desktop).
  # Builds are run when nothing latency-sensitive is, so nix-daemon gets its
  # own top-level slice with every CPU and 10x the CPU/IO weight of
  # user.slice / system.slice (weight is what arbitrates between cgroups;
  # nice only orders tasks inside one).
  systemd.slices.nixbuild = {
    description = "Nix builds (all CPUs, high weight)";
    sliceConfig = {
      AllowedCPUs = hw.allCores;
      CPUWeight = 1000;
      IOWeight = 1000;
    };
  };
  systemd.services.nix-daemon.serviceConfig = {
    Slice = "nixbuild.slice";
    CPUAffinity = hw.allCores;
  };
  nix.daemonIOSchedClass = "best-effort";
  nix.daemonIOSchedPriority = 0;

  boot.kernelParams = [
    "8250.nr_uarts=0"
    # RCU callbacks for the game cores run in rcuo kthreads instead, which
    # irq-affinity.nix moves to kthreadCpus. nohz_full is deliberately not
    # used: it adds user/kernel accounting to every syscall (Wine is syscall-heavy).
    "rcu_nocbs=${hw.gameCores}"
  ];

  boot.kernel.sysctl = {
    # Memory compaction & swapping heuristics
    "vm.compaction_proactiveness" = 0;
    "vm.watermark_boost_factor" = 0;
    "vm.swappiness" = 10;
  };

  services.power-profiles-daemon.enable = false;

  # Stationary, one AP: never roam. This is also the only iwd setting that
  # ignores AP-directed BSS Transition requests (station_ap_directed_roam
  # returns early when roaming is disabled), which `disable_btm=1` did before.
  networking.wireless.iwd.settings = {
    Scan.DisableRoamingScan = true;
    Rank = {
      BandModifier6GHz = 10.0;
      BandModifier5GHz = 0.5;
    };
  };

  # ---------------------------------------------------------------------------
  # UDEV: POWER-SAVING OFF, PERIPHERAL ISOLATION
  # ---------------------------------------------------------------------------
  services.udev.extraRules = ''
    # No Wi-Fi power_save rule: it never ran (%k was still wlan0, `iw` exit 237
    # every boot), and an on/off A/B (3 rounds x 1000 gateway pings, 2026-12-14)
    # showed no p50/p99 difference beyond round-to-round noise.

    # Low-latency NVMe queue scheduler
    ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme[0-9]*n[0-9]*", ATTR{queue/scheduler}="none"

    # Auto-authorize Thunderbolt 4 endpoints
    ACTION=="add", SUBSYSTEM=="thunderbolt", ATTR{authorized}=="0", ATTR{authorized}="1"

    # USB: Force continuous active power state (eliminates first-input wake delay)
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{power/control}="on"

    # Blind the GameSir motion sensor to prevent 5000Hz gyro CPU overhead
    ACTION=="add|change", SUBSYSTEM=="input", ATTRS{name}=="Guangzhou Chicken Run Network Technology Co., Ltd. Wireless Controller Motion Sensors", MODE="0000", ENV{ID_INPUT_ACCELEROMETER}="0", ENV{ID_INPUT_JOYSTICK}="0"
  '';
}
