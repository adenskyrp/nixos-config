# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A personal NixOS flake configuration for adenskyrp's machines, tuned aggressively for low-latency
desktop/gaming use (Hyprland on Wayland with native Lua config, CachyOS BORE kernel, Mesa-git RADV,
PipeWire realtime audio, static IRQ/CPU isolation, per-game Hyprland/DXVK rules). There is no
application code or test suite — this repo *is* the system and home-manager configuration.

## Hosts

- **`desktop`** — AM4 desktop, reinstalled with NixOS 2026-12-02 after ~3 weeks on Gentoo
  (Ryzen 5 5600X: 6x Zen 3, SMT siblings are `N`/`N+6`; Radeon RX 5700 XT `gfx1010` Navi 10 8 GB
  (a 7800 XT swap was trialled and reverted); ASRock B550M-HDV, BIOS P4.10; 32 GB DDR4; Qualcomm
  WCN785x Wi-Fi 7 via `ath12k_wifi7_pci`; no wired NIC enabled; FiiO K7 USB DAC/amp on the chipset
  xHCI is the audio output). Hardware, IRQ placement and the missing cpufreq/cpuidle drivers were
  re-checked on the reinstalled machine 2026-12-03; the boost bins and 4.84 GHz figure below were
  measured before the reinstall and not repeated.
  CPU layout (from measured per-core boost bins, see the host file): physical cores 1,2,4,5
  (`1-2,4-5,7-8,10-11`) games; core 0 (`0,6`) Wi-Fi (ath12k hard-pins its single MSI to cpu0),
  mouse xHCI, default IRQs, kthreads; core 3 (`3,9`, worst bin) GPU IRQ/CRTC, K7 xHCI, PipeWire.
  CPPC and Global C-state Control are **deliberately Disabled** in BIOS (2026-11-11). Setting
  them to Enabled made no difference: the BIOS published no `_CPC`/`_CST` and no `cppc` CPUID
  flag either way. So there is no cpufreq or cpuidle driver; the SMU handles boost on its own
  (4.84 GHz single-core) and cores only HLT into C1. `cpufreq-performance` and `cpu-idle-limit`
  log their expected warning every boot and do nothing. They take effect automatically if the
  firmware ever exposes those objects.
  **Kernel**: `linuxPackages_cachyos-bore`. Plain `linuxPackages_cachyos` is now the clang-LTO
  build with BORE compiled out; check with `sysctl kernel.sched_bore`.
- **`latitude`** — Dell Latitude 3590, everyday laptop. Same Hyprland session and home profile as
  the desktop, none of its latency tuning, stock NixOS kernel, power at defaults until measured.
  **Not installed yet**: `hardware-configuration.nix` is a placeholder and the host refuses to
  evaluate (`local.placeholderHardware`) until it is replaced with the generated file.
- **`ideapad`** — Lenovo IdeaPad Slim 3 14AMN8, headless home network hub: AdGuard Home as DNS for
  the whole LAN over a wired USB Ethernet adapter, router DHCP reservation for its address, SSH
  keys only, lid ignored, never sleeps, battery conservation mode. Stock kernel, no tuning.
  Installed 2026-12-03 (generated hardware file; the desktop's key is in `sshKeys`).
  SSH, DNS and the AdGuard UI accept LAN source ranges only (`networking.firewall.extraInputRules`),
  because the machine has global IPv6 addresses. An assertion rejects any `allowed*Ports`, so a
  service's `openFirewall = true` fails evaluation: add ports to the LAN rules instead.
  AdGuard state lives in `/var/lib/AdGuardHome/AdGuardHome.yaml` (setup wizard, not Nix): back it up.
- No machine facts for `latitude` are recorded yet; every hardware-dependent line in its host
  file is marked `VERIFY` with the command that checks it. The ideapad host file still carries
  `VERIFY` comments from before its install; check them on the machine before relying on them.

## Commands

```fish
sysdeploy "message"                        # git add, verify lock as user, rebuild+switch, commit, push
sudo nixos-rebuild switch --no-write-lock-file --flake .#(hostname)
nh os build                                # build current host, show nvd package diff, no switch
nix flake check                            # evaluates ALL hosts; fails by design while latitude
                                           # still has its placeholder hardware file
nix-diff <old.drv> <new.drv>               # refactor check: what really changed in a closure
nix build --no-link .#nixosConfigurations.desktop.config.system.build.toplevel  # build, no ./result
nix flake update                           # bump flake.lock
alejandra <file>                           # format; avoid `alejandra .` (reflows untouched home.nix)
```

`sysdeploy` is a fish function in `home/crazycat.nix` (desktop and latitude). It commits and
pushes on success, so only use it when that is wanted.

## Architecture

- **`flake.nix`** — inputs: `chaotic` (Chaotic-Nyx: cached `linuxPackages_cachyos`, `mesa-git`; its
  module also configures the `nyx-cache.chaotic.cx` substituter), `nixpkgs` follows `chaotic/nixpkgs`
  so the kernel/Mesa always hit that cache, `grimoire`, `home-manager`, `nix-flatpak` (pinned tag,
  zero inputs). `mkHost { hostName; home ? []; }` produces `nixosConfigurations.{desktop,latitude,ideapad}`;
  `home` is the list of home-manager modules for `crazycat` (`[]` = headless, no profile).
- **Module layers** (hosts import what they need; nothing is global):
  - `base.nix` — every host: Nix settings/GC/optimise (timers `persistent = false`), zram, fstrim,
    NetworkManager, nftables + protocol blacklist, `fq`+`bbr` and anti-spoofing sysctls, the user,
    fish, nh, a few CLI tools, and the placeholder-hardware assertion.
  - `workstation.nix` — desktop + latitude: Wi-Fi client (NetworkManager with the iwd backend,
    interface named `wlan0`, NM profiles not bound to an interface name; regdom), greetd → Hyprland,
    XDG portals, PipeWire/WirePlumber low-latency config, realtime PAM limits, Bluetooth, Thunar.
  - `latency.nix` — desktop only: C-state cap, `rcu_nocbs`, nix-daemon escaping the background
    cpuset, vm compaction sysctls, power-saving-off udev rules (USB, NVMe), PPD off, iwd roaming
    off (`DisableRoamingScan`, which also ignores AP BSS Transition requests).
  - `local-options.nix` — `options.local.hardware` (`gameCores`, `gameCoresNoSmt`,
    `backgroundCores`, `allCores`, `monitors`, `capCstates`, `capCstatesLatency`): the single source of
    truth for CPU topology and Hyprland monitor rules. CPU lists default to `null` = no isolation;
    consumers must then leave affinity alone.
- **`hosts/<host>/configuration.nix`** — per-host root. `desktop` adds `local.hardware`,
  `local.irqAffinity` (IRQ pin table), kernel params, tmpfiles sysfs writes, systemd
  `CPUAffinity`/`AllowedCPUs` = `backgroundCores`, `hardware.amdgpu` (initrd KMS, overdrive
  `0xfffd7fff`) and `services.lact` (mutable `/etc/lact/config.yaml`, keyed per GPU PCI ID+slot).
- **`home/`** — `crazycat.nix` is the shared user profile (Hyprland Lua, waybar, fuzzel, Neovim,
  Firefox policies, desktop entries; launchers go through `bg`, which wraps in `taskset` only when
  `backgroundCores` is set). `gaming.nix` (desktop only): `osuStableLauncher`, osu!lazer wrapper,
  per-game Hyprland window rules, game desktop entries, `update-proton-cachyos`.
- **`modules/`** (feature modules, desktop):
  - `irq-affinity.nix` — shared `local.irqAffinity` module: pins keyed by PCI address,
    `driver:<name>` (preferred — survives GPU swaps and bus renumbering) or `pci:<vendor>:<device>`
    (for two controllers on one driver, e.g. the desktop's xHCIs), `defaultCpus` sweep (needed
    because the kernel always adds cpu0 to `irqaffinity=`), CRTC worker / kthread pinning, optional
    xHCI IRQ-thread FIFO priority, re-run on resume and on NetworkManager Wi-Fi `up` (ath12k resets
    its IRQ affinity hint to cpu0 on firmware start).
  - `gaming.nix` — `pkgs.proton-cachyos-slr` overlay from `proton-cachyos.json` (wrapped to
    `taskset -c gameCores`), Steam, ntsync, OpenTabletDriver, Proton/Mesa session vars,
    `/etc/dxvk.conf` (keys verified against the bundled DXVK; unknown keys are silently ignored),
    `zen5`/`zen5-nosmt` wrappers.
  - `minecraft.nix` (Prism + Temurin/Zulu 21), `sober.nix` (Flatpak Sober), `webcam.nix`
    (Pixel via `v4l2loopback`/scrcpy), `diagnostics.nix` (opt-in frametime/PSI telemetry).

## Conventions

- Prefer settings that fail loudly over silent no-ops; when a knob is verified dead (env var, dxvk
  key, sysfs path), remove it and leave a one-line note rather than keeping it "just in case".
- Verify hardware claims against the live machine (`lspci -nnk`, `/proc/interrupts`,
  `/sys/bus/pci/drivers/*`) before encoding PCI addresses or CPU numbers.
