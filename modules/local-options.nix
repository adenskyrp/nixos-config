# modules/local-options.nix
#
# Per-host hardware description, the single source of truth consumed by
# latency.nix, gaming.nix, irq-affinity.nix, host configs and home/*.nix.
# CPU lists default to null = "this host does no CPU isolation"; consumers
# must then leave affinity alone (home/crazycat.nix wraps launchers in
# taskset only when backgroundCores is set).
{lib, ...}: {
  options.local.hardware = {
    gameCores = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Logical CPU list reserved for latency-critical game threads.";
    };
    gameCoresNoSmt = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "One logical thread per physical game core.";
    };
    backgroundCores = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Logical CPU list for background daemons, browsers, and desktop UI.";
    };
    allCores = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "0-11";
      description = "Every logical CPU. Used to let nix-daemon escape backgroundCores.";
    };
    monitors = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Hyprland monitor rules injected into hyprland.lua.";
    };
    capCstates = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Disable deep C-states (see capCstatesLatency) at boot and resume; warns if no cpuidle driver.";
    };
    capCstatesLatency = lib.mkOption {
      type = lib.types.ints.positive;
      default = 350;
      description = "With capCstates, disable every idle state whose exit latency is >= this many us.";
    };
  };

  # Set by the placeholder hardware-configuration.nix of a host that has not
  # been installed yet; base.nix refuses to build such a host.
  options.local.placeholderHardware = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "True while hosts/<host>/hardware-configuration.nix is a placeholder.";
  };
}
