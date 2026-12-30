{
  config,
  pkgs,
  lib,
  ...
}: let
  # ---------------------------------------------------------------------------
  # CCX PINNING WRAPPERS (STEAM LAUNCH-OPTION PREFIXES)
  # ---------------------------------------------------------------------------
  # Reads host-specific core masks from config.local.hardware:
  # - desktop (Ryzen 5 5600X):   gameCores = "1-2,4-5,7-8,10-11" (physical cores 1,2,4,5), gameCoresNoSmt = "1,2,4,5"
  zen5 = pkgs.writeShellScriptBin "zen5" ''
    exec ${pkgs.util-linux}/bin/taskset -c ${config.local.hardware.gameCores} "$@"
  '';

  # GAME_CPUS: the proton wrapper below re-pins every game to gameCores, so a
  # taskset here alone never reached Proton games (since 2026-10-26).
  # Confirm: `taskset -pc $(pgrep -nf RocketLeague.exe)` prints 1,2,4,5.
  zen5-nosmt = pkgs.writeShellScriptBin "zen5-nosmt" ''
    export GAME_CPUS=${config.local.hardware.gameCoresNoSmt}
    exec ${pkgs.util-linux}/bin/taskset -c "$GAME_CPUS" "$@"
  '';

  protonData = builtins.fromJSON (builtins.readFile ./proton-cachyos.json);
in {
  # Expose proton-cachyos-slr on pkgs so both Steam extraCompatPackages and
  # osuStableLauncher in home.nix consume the exact same derivation.
  nixpkgs.overlays = [
    (final: prev: {
      proton-cachyos-slr = final.stdenvNoCC.mkDerivation {
        pname = "proton-cachyos";
        inherit (protonData) version;

        src = final.fetchurl {
          inherit (protonData) url hash;
        };

        nativeBuildInputs = [final.xz final.gnutar];

        buildCommand = ''
                    mkdir -p $out
                    tar -xf $src -C $out --strip-components=1
                    if ! grep -q 'threads = os.cpu_count()' "$out/proton"; then
                      echo "ERROR: proton-cachyos upstream changed 'threads = os.cpu_count()' in $out/proton; sed patch would be a silent no-op!" >&2
                      exit 1
                    fi
                    sed -i 's/threads = os.cpu_count().*/threads = 4/' "$out/proton"

                    # Pin every Proton game to gameCores (desktop: 1-2,4-5,7-8,10-11)
                    # while Steam/Heroic web helpers stay on backgroundCores.
                    # zen5-nosmt overrides the list through GAME_CPUS.
                    mv "$out/proton" "$out/.proton-real"
                    cat << 'EOF' > "$out/proton"
          #!/bin/sh
          exec ${final.util-linux}/bin/taskset -c "''${GAME_CPUS:-${config.local.hardware.gameCores}}" "$(dirname "$0")/.proton-real" "$@"
          EOF
                    chmod +x "$out/proton"
        '';
      };
    })
  ];

  # ---------------------------------------------------------------------------
  # VIRTUAL MEMORY & SCHEDULER TUNING
  # ---------------------------------------------------------------------------
  boot.kernel.sysctl = {
    "vm.max_map_count" = 2147483642;
    # Fixed byte thresholds (64 MiB background / 256 MiB synchronous) instead of
    # 5%/10% ratios (which allowed 1.6 GiB / 3.2 GiB writeback stalls on 32 GB RAM).
    "vm.dirty_background_bytes" = 67108864;
    "vm.dirty_bytes" = 268435456;
    # Reduce per-CPU vmstat shepherd timer wakeups from 1Hz to 0.1Hz (every 10s).
    "vm.stat_interval" = 10;
  };

  # Kernel NT synchronization primitives (/dev/ntsync) for Proton's wineserver.
  boot.kernelModules = ["ntsync"];

  # ==========================================
  # 1. OpenTabletDriver & uinput (osu!)
  # ==========================================
  hardware.opentabletdriver = {
    enable = true;
    daemon.enable = true;
  };

  # The tablet report path shares backgroundCores with Discord, which renices
  # itself to -8, so at nice 0 the daemon lost to Discord during voice chat.
  # -15 beats every SCHED_OTHER desktop task but stays below PipeWire's RT
  # threads. Nice, not SCHED_FIFO: the .NET runtime's GC/JIT threads would
  # inherit RT and could starve the core. (User manager LimitNICE=40 allows it.)
  systemd.user.services.opentabletdriver.serviceConfig.Nice = -15;

  hardware.uinput.enable = true;

  # ---------------------------------------------------------------------------
  # STEAM & PROTON RUNTIME PIPELINE
  # ---------------------------------------------------------------------------
  programs.steam = {
    enable = true;
    protontricks.enable = true;
    remotePlay.openFirewall = false;
    dedicatedServer.openFirewall = false;
    extraCompatPackages = [pkgs.proton-cachyos-slr];
  };

  hardware.steam-hardware.enable = lib.mkForce false;

  # ---------------------------------------------------------------------------
  # LOW-LATENCY PROTON & DRIVER ENVIRONMENT
  # ---------------------------------------------------------------------------
  environment.sessionVariables = {
    AQ_NO_MODIFIERS = "1";
    MESA_VK_WSI_PRESENT_MODE = "immediate";
    # No SDL_VIDEO_WAYLAND_ALLOW_TEARING: SDL has no such hint (3.4.22, SDL2, main).
    vblank_mode = "0";
    # No PROTON_USE_NTSYNC / PROTON_NO_ESYNC: proton-cachyos never reads them; its
    # wineserver uses /dev/ntsync by default (opt-out: PROTON_NO_NTSYNC).
    PROTON_USE_SDL = "1";
    # Proton's explorer.exe starts xalia.exe (gamepad navigation for launcher
    # UIs) in every game unless this is set; the proton script only defaults it
    # to 1 when unset. In Rocket League it used 4:40 CPU per 59:43 played, on the
    # game cores at nice -2 (2026-12-14). Confirm: `pgrep -f xalia.exe` is empty
    # with a Proton game running. Per game back on: `PROTON_USE_XALIA=1 %command%`.
    PROTON_USE_XALIA = "0";
    PROTON_VKD3D_LOWLATENCY = "1";
    PROTON_DXVK_LOWLATENCY = "1";
    # No LOW_LATENCY_LAYER (Reflex/Anti-Lag layer, bundled in proton-cachyos): in
    # D3D11 games it can only replace the dxvk-low-latency pacer above, never add
    # to it. It is also blind here: the layer (v0.2.0-1-g3138b14) matches frames by
    # VkPresentIdKHR, DXVK on Mesa-git sends VkPresentId2KHR. Tested 2026-12-30 with
    # the bundled .so on llvmpipe: behind 100 ms of GPU work it held the next frame
    # 100.7 ms with the old id, 0.1 ms with the new one. To A/B it in one game:
    #   LOW_LATENCY_LAYER=1 LOW_LATENCY_LAYER_REFLEX=1 DXVK_CONFIG="dxvk.latencySleep = True; dxvk.enablePresentTiming = False" %command%
    # No PROTON_ENABLE_WAYLAND: Hyprland 0.57.2 cannot tear Wine Wayland games, they
    # present from a subsurface (hyprwm/Hyprland#16035). Fixed on main (f27119f);
    # retry per game once a release has it.
    # A Windows path, read by DXVK inside Wine. "/etc/dxvk.conf" never loaded:
    # Wine resolves a rooted path against the current drive, which is S: (the
    # Steam dir) for Steam games, and the Steam Linux Runtime container has no
    # host /etc anyway. It does see /nix and a /run/current-system link made at
    # each game launch, so a rebuilt dxvk.conf applies on the next launch.
    # Forward slashes: pam_env treats backslashes in values as escapes.
    # Confirm: PROTON_LOG=1 %command% -> ~/steam-<appid>.log has "Found config file".
    DXVK_CONFIG_FILE = "Z:/run/current-system/etc/dxvk.conf";
    MESA_SHADER_CACHE_MAX_SIZE = "16G";
    NIXOS_OZONE_WL = "1";
    DISABLE_VK_LAYER_VALVE_steam_overlay_1 = "1";
    # RADV only (skips lavapipe/other Mesa ICDs). Both arches: with only the
    # x86_64 JSON listed, 32-bit Vulkan clients (old-WoW64 Proton, i686 apps)
    # find no device at all; the loader skips the wrong-arch entry by library_arch.
    VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json:/run/opengl-driver-32/share/vulkan/icd.d/radeon_icd.i686.json";
    SDL_JOYSTICK_HIDAPI = "0";
    SDL_GAMECONTROLLERCONFIG = "";
  };

  # ---------------------------------------------------------------------------
  # DECLARATIVE DXVK ENGINE CONFIGURATION (/etc/dxvk.conf)
  # ---------------------------------------------------------------------------
  # Read through DXVK_CONFIG_FILE above. Until 2026-12-14 that path never
  # resolved, so none of these settings had applied in any Proton game.
  environment.etc."dxvk.conf".text = ''
    # --- PRESENTATION & FRAME QUEUE LATENCY ---
    # Every key here is verified against the option strings compiled into the
    # DXVK builds bundled in proton-cachyos 11.0-20261203 (dxvk 3.2.1,
    # dxvk-low-latency 3.1.1, which PROTON_DXVK_LOWLATENCY=1 selects).
    # Unknown keys are silently ignored, so dead ones are removed, not kept:
    # dxvk.enableAsync / d3d9.enableAsync (dxvk-async fork only; DXVK 2+ uses
    # graphics pipeline libraries instead), dxvk.syncInterval (never existed),
    # dxgi.nvapiHack (renamed dxgi.hideNvidiaGpu; irrelevant on AMD).
    dxvk.numCompilerThreads = 4
    dxvk.tearFree = False
    dxgi.syncInterval = 0
    d3d9.presentInterval = 0

    # Strict 1-frame queue depth: eliminates CPU buffer queuing lag
    dxgi.maxFrameLatency = 1
    d3d9.maxFrameLatency = 1

    # Prevents software thread sleep throttling in DXVK's swapchain loop
    dxgi.maxFrameRate = 0
    d3d9.maxFrameRate = 0

    # --- RDNA / RADV HARDWARE PIPELINE ---
    dxvk.useRawSsbo = True
    d3d11.relaxedBarriers = True
    dxvk.trackPipelineLifetime = False

    # Optimizes D3D9 sampler state setup for titles like osu! stable
    d3d9.samplerAnisotropy = 0
    d3d9.deferSurfaceCreation = True

    # --- PER-GAME SECTIONS: KEEP LAST ---
    # A [name.exe] header scopes every line after it, and is matched exactly
    # and case-sensitively against the exe basename (util/config/config.cpp).

    # Rocket League: DXVK's frame limiter instead of the in-game cap. The
    # dxvk-low-latency README recommends its limiter over in-game ones in the
    # low-latency pacing mode, which is the default. dxvk.maxFrameRate wins over
    # the global dxgi.maxFrameRate above. Only governs when the in-game Max FPS
    # is Uncapped; at an in-game 600 the game's own limiter still paces first.
    # UNMEASURED (added 2026-12-14): keep only if the DXVK HUD A/B on the same
    # replay shows lower renderlatency/latencydetails at equal or better jitter.
    [RocketLeague.exe]
    dxvk.maxFrameRate = 600
  '';

  # ---------------------------------------------------------------------------
  # SYSTEM PACKAGES & TELEMETRY
  # ---------------------------------------------------------------------------
  environment.systemPackages = with pkgs; [
    zen5
    zen5-nosmt
    lact
    heroic
    umu-launcher
    libnotify
    mangohud
    amdgpu_top
    usbutils
    evtest
    evhz
    lsof
  ];
}
