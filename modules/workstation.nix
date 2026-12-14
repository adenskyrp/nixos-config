# modules/workstation.nix
#
# The interactive machines (desktop, latitude): Wi-Fi client settings,
# Hyprland session via greetd, PipeWire, Bluetooth, file manager, realtime PAM
# limits. Latency tuning that trades power for responsiveness is NOT here --
# that is latency.nix (desktop only), so the laptop starts from defaults.
{
  config,
  pkgs,
  lib,
  ...
}: {
  imports = [./local-options.nix];

  # ---------------------------------------------------------------------------
  # WI-FI CLIENT: IWD BACKEND & REGULATORY DOMAIN
  # ---------------------------------------------------------------------------
  # NetworkManager drives iwd (D-Bus activated; nixpkgs sets the
  # DefaultInterface quirk). The nixpkgs iwd module keeps the kernel interface
  # name (wlan0, not wlp4s0), so NM profiles must not set
  # connection.interface-name. iwd 3.12 has no multi-link (MLO): a Wi-Fi 7 AP
  # is joined on a single link.
  # Dropped with wpa_supplicant (2026-12-14): `disable_btm=1` has no iwd
  # equivalent short of disabling roaming (the desktop does, latency.nix);
  # `country=US` never reached ath12k's self-managed phy (`iw reg get`);
  # scanOnLowSignal only set a wpa_supplicant bgscan default.
  networking.networkmanager.wifi.backend = "iwd";
  hardware.wirelessRegulatoryDatabase = true;

  # --- REGULATORY DOMAIN (6 GHz UNLOCK) ---
  # Pin regulatory domain at module load so 6 GHz (Wi-Fi 6E/7) is permitted
  # before ath12k or iwlwifi evaluates band capabilities.
  boot.extraModprobeConfig = ''
    options cfg80211 ieee80211_regdom=US
  '';

  boot.kernelModules = ["uinput"];

  # ---------------------------------------------------------------------------
  # GRAPHICS, INPUT, SEAT ACCESS
  # ---------------------------------------------------------------------------
  hardware.graphics.enable = true;

  # --- hidraw SEAT ACCESS (priority 60, ahead of 73-seat-late.rules) ---
  services.udev.packages = [
    (pkgs.writeTextFile {
      name = "hidraw-uaccess-rules";
      destination = "/lib/udev/rules.d/60-hidraw-uaccess.rules";
      text = ''
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", TAG+="uaccess"
      '';
    })
    pkgs.swayosd
  ];

  hardware.uinput.enable = true;
  programs.dconf.enable = true;

  # ---------------------------------------------------------------------------
  # XDG PORTALS: THE PIECE HYPRLAND DOES NOT GIVE YOU FOR FREE
  # ---------------------------------------------------------------------------
  # Sandboxed apps (Flatpak, and screen sharing in browsers/Discord) reach the
  # desktop only through xdg-desktop-portal. Hyprland is configured purely from
  # home-manager (home/crazycat.nix); programs.hyprland is NOT set at the
  # system level, so nothing else wires portals up. services.flatpak (sober.nix)
  # also asserts xdg.portal.enable.
  xdg.portal = {
    enable = true;
    extraPortals = [
      pkgs.xdg-desktop-portal-hyprland # native: screencopy / screenshot
      pkgs.xdg-desktop-portal-gtk # fallback: file chooser, notifications
    ];
    # Try the hyprland backend for every interface, fall back to gtk for the
    # ones it does not implement (FileChooser, Notification).
    config.common.default = ["hyprland" "gtk"];
  };

  # ---------------------------------------------------------------------------
  # LOW-LATENCY AUDIO SUBSYSTEM (PipeWire: 256 realized = 5.33 ms @ 48 kHz)
  # ---------------------------------------------------------------------------
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;

    extraConfig.pipewire = {
      "10-clock-quantum" = {
        "context.properties" = {
          "default.clock.rate" = 48000;
          # 48 kHz only: every alsa_output is pinned to audio.rate = 48000 below,
          # so allowing 44.1 kHz just let osu! drag the graph to 44100 while the
          # device stayed at 48000 (pw-top: driver 256/44100 vs S32LE 48000, xruns).
          # 44.1 kHz streams are now resampled once, in their own adapter.
          "default.clock.allowed-rates" = [48000];
          "default.clock.quantum" = 512;
          "default.clock.min-quantum" = 128;
          "default.clock.max-quantum" = 4096;
        };
      };
      "99-realtime" = {
        "context.modules" = [
          {
            name = "libpipewire-module-rt";
            args = {
              "nice.level" = -15;
              "rt.prio" = 88;
              "rt.time.soft" = -1;
              "rt.time.hard" = -1;
            };
            flags = ["ifexists" "nofail"];
          }
        ];
      };
    };

    extraConfig.pipewire-pulse = {
      "10-pulse-latency" = {
        "pulse.properties" = {
          "server.address" = ["unix:native"];
        };
        "stream.properties" = {
          "node.latency" = "256/48000";
        };
      };
    };

    wireplumber.extraConfig = {
      "11-alsa-gpu-tuning" = {
        "monitor.alsa.rules" = [
          {
            matches = [{"node.name" = "~alsa_output.*";}];
            actions = {
              update-props = {
                "node.pause-on-idle" = false;
                "audio.format" = "S32LE";
                "audio.rate" = 48000;
                "api.alsa.period-size" = 256;
                "api.alsa.headroom" = 256;
                "api.alsa.disable-batch" = true;
              };
            };
          }
          {
            # HD-Audio is not a batch device and reports an exact hw pointer, so
            # it needs no headroom; the 256 frames above added a flat 5.33 ms to
            # every sound on HDA outputs (desktop ALC897, GPU HDMI/DP).
            matches = [
              {
                "node.name" = "~alsa_output.*";
                "alsa.driver_name" = "snd_hda_intel";
              }
            ];
            actions = {
              update-props = {
                "api.alsa.headroom" = 0;
              };
            };
          }
        ];
      };

      "12-blue-yeti-gain-lock" = {
        "monitor.alsa.rules" = [
          {
            matches = [{"node.name" = "~alsa_input.*Blue_Microphones.*";}];
            actions = {
              update-props = {
                "node.pause-on-idle" = false;
                "api.alsa.soft-mixer" = false;
              };
            };
          }
        ];
      };

      "10-bluetooth-policy" = {
        "wireplumber.settings" = {
          "bluetooth.autoswitch-to-headset-profile" = false;
        };
        "monitor.bluez.properties" = {
          "bluez5.enable-sbc-xq" = true;
          "bluez5.enable-msbc" = true;
          "bluez5.enable-hw-volume" = true;
          "bluez5.codecs" = ["sbc_xq" "sbc"];
          "bluez5.roles" = ["a2dp_sink" "a2dp_source"];
        };
      };
    };
  };

  # ---------------------------------------------------------------------------
  # USER PRIVILEGES & REALTIME PAM LIMITS
  # ---------------------------------------------------------------------------
  users.users.crazycat.extraGroups = ["video" "input" "audio" "render"];

  security.polkit.enable = true;
  security.pam.loginLimits = [
    {
      domain = "@users";
      item = "nofile";
      type = "-";
      value = "1048576";
    }
    {
      domain = "@users";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
    {
      domain = "@audio";
      item = "rtprio";
      type = "-";
      value = "95";
    }
    {
      domain = "@audio";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
    {
      domain = "@audio";
      item = "nice";
      type = "-";
      value = "-19";
    }
    {
      domain = "@wheel";
      item = "rtprio";
      type = "-";
      value = "99";
    }
    {
      domain = "@wheel";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
    {
      domain = "@wheel";
      item = "nice";
      type = "-";
      value = "-20";
    }
  ];

  # ---------------------------------------------------------------------------
  # SESSION: GREETD -> HYPRLAND
  # ---------------------------------------------------------------------------
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd 'start-hyprland'";
        user = "crazycat";
      };
    };
  };
  systemd.services.greetd = {
    wants = lib.mkForce [];
    after = lib.mkForce ["systemd-user-sessions.service"];
  };

  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };
  # On by default in NixOS; nothing here uses text-to-speech.
  services.speechd.enable = false;

  # ---------------------------------------------------------------------------
  # PERIPHERALS & DESKTOP SERVICES
  # ---------------------------------------------------------------------------
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = false;
    settings.General = {
      Experimental = true;
      FastConnectable = true;
    };
  };

  services.avahi.enable = true;
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.login.enableGnomeKeyring = true;
  security.pam.services.greetd.enableGnomeKeyring = true;

  programs.thunar = {
    enable = true;
    plugins = with pkgs; [
      thunar-archive-plugin
    ];
  };

  programs.xfconf.enable = true;
  services.tumbler.enable = true;
  services.gvfs.enable = true;

  environment.pathsToLink = ["/share/xdg-desktop-portal" "/share/applications"];

  environment.systemPackages = with pkgs; [
    iw
    alejandra
    nixd
    bluetui
    wireplumber
    pulsemixer
    kitty
    pavucontrol
    shared-mime-info
    cargo
    rustc
    gcc
    pkg-config
    systemd.dev
    libusb1
    ffmpegthumbnailer
    sshfs
    fastfetch
    acpi
    appimage-run
  ];
}
