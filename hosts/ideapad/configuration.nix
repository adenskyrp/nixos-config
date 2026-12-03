# Lenovo IdeaPad Slim 3 14AMN8 -- headless home network hub.
#
# Role: DNS server for the whole LAN via AdGuard Home, on a wired link (USB /
# USB-C Ethernet adapter). The router's DHCP hands out this machine's address
# as the DNS server, and gives this machine a fixed address via a DHCP
# reservation (no static IP here, so no interface name has to be guessed).
#
# Priorities differ from the desktop: uptime and recoverability, not latency.
# Stock NixOS kernel, no tuning, nothing that could stop it booting unattended.
#
# Every line that depends on the physical machine is marked VERIFY with the
# command that checks it. Nothing here has been checked against the hardware.
{
  config,
  pkgs,
  lib,
  ...
}: let
  # Public SSH keys allowed to log in as crazycat (public keys are not secret).
  # Must contain at least one key: password login is disabled below, and the
  # assertion refuses to build a configuration that would lock you out.
  # Get one from the desktop with:  cat ~/.ssh/id_ed25519.pub
  # (create it first with `ssh-keygen -t ed25519` if that file does not exist).
  sshKeys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP5O3B0XgEX7Mo75AbVVRc109tOK40ZOXDUC4Zm/jojt crazycat@desktop"];
in {
  imports = [
    ./hardware-configuration.nix
    ../../modules/base.nix
  ];

  networking.hostName = "ideapad";

  # VERIFY: UEFI boot. From the installer: `ls /sys/firmware/efi` must list files.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 15;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  # Blank the text console after 60 s without input (kernel default 0 = never).
  boot.kernelParams = ["consoleblank=60"];

  # ---------------------------------------------------------------------------
  # WIRED ONLY: WI-FI OFF
  # ---------------------------------------------------------------------------
  # The LAN link is the USB Ethernet adapter. The MT7921 radio (lspci
  # 14c3:7961, driver mt7921e) is never loaded, so no wlp2s0 and no rfkill or
  # NetworkManager radio state to drift; NetworkManager's wpa_supplicant goes
  # too. If the adapter dies, recover from the console or an older generation.
  boot.blacklistedKernelModules = ["mt7921e"];
  networking.wireless.enable = lib.mkForce false;

  # ---------------------------------------------------------------------------
  # REMOTE ACCESS: SSH, KEYS ONLY
  # ---------------------------------------------------------------------------
  services.openssh = {
    enable = true;
    # Port 22 is opened for the LAN only, in the firewall section below.
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  users.users.crazycat.openssh.authorizedKeys.keys = sshKeys;

  assertions = [
    {
      assertion = config.users.users.crazycat.openssh.authorizedKeys.keys != [];
      message = "ideapad: add at least one public key to sshKeys in hosts/ideapad/configuration.nix (SSH password login is disabled).";
    }
    {
      # A service's openFirewall (or a stray allowed*Ports) would open its
      # port to every source, including the global IPv6 addresses.
      assertion = with config.networking.firewall;
        allowedTCPPorts == [] && allowedUDPPorts == [] && allowedTCPPortRanges == [] && allowedUDPPortRanges == [];
      message = "ideapad: open ports LAN-only in networking.firewall.extraInputRules, not allowed{TCP,UDP}Port(Range)s (check services' openFirewall).";
    }
  ];

  # ---------------------------------------------------------------------------
  # ADGUARD HOME
  # ---------------------------------------------------------------------------
  # No `settings`: on first start AdGuard Home runs its setup wizard at
  # http://<ideapad-ip>:3000, which creates the admin login. Declaring settings
  # here would mean either a web UI with no login or a password hash in a
  # public repo. In the wizard keep the admin interface on port 3000 and DNS on
  # port 53 (the firewall below opens exactly those, to the LAN).
  #
  # Its configuration then lives in /var/lib/AdGuardHome/AdGuardHome.yaml
  # (filters, upstreams, clients): outside the Nix store and outside rollbacks.
  # Back that file up; it is the only state on this machine worth keeping.
  services.adguardhome.enable = true;
  # The module leaves StateDirectoryMode at systemd's 0755; AdGuard's startup
  # permcheck wants 0700 and warns otherwise. systemd re-applies the mode on
  # every start.
  systemd.services.adguardhome.serviceConfig.StateDirectoryMode = "0700";

  # ---------------------------------------------------------------------------
  # FIREWALL: LAN ONLY
  # ---------------------------------------------------------------------------
  # SSH (22/tcp), DNS (53/udp+tcp) and the AdGuard web UI (3000/tcp) accept
  # only LAN sources. The machine also holds global IPv6 addresses (SLAAC in
  # the /64 Spectrum delegates, which can change), so allowedTCPPorts would
  # offer these ports to the whole internet wherever the router lets inbound
  # IPv6 through. Matching on source ranges instead of the GUA prefix means
  # nothing here goes stale when the prefix changes:
  #   192.168.1.0/24  the LAN; the router forwards clients' DNS from 192.168.1.1
  #   fe80::/10       IPv6 link-local
  #   fd00::/8        ULA (the router's fd00:2e67:bef6:7401::/64, among others)
  # Loopback is always accepted by the NixOS ruleset.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.1.0/24 tcp dport { 22, 53, 3000 } accept
    ip saddr 192.168.1.0/24 udp dport 53 accept
    ip6 saddr { fe80::/10, fd00::/8 } tcp dport { 22, 53, 3000 } accept
    ip6 saddr { fe80::/10, fd00::/8 } udp dport 53 accept
  '';

  # ---------------------------------------------------------------------------
  # ALWAYS-ON LAPTOP
  # ---------------------------------------------------------------------------
  # Runs with the lid closed and never sleeps: a suspended DNS server takes the
  # whole LAN's name resolution down with it.
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # Battery held at a partial charge while on mains permanently. A laptop
  # battery kept at 100% around the clock ages fastest and can swell.
  # Mechanism (I believe; VERIFY): the ideapad_laptop driver exposes Lenovo's
  # "conservation mode" (stop charging at ~60%) as a sysfs attribute.
  # VERIFY: `ls /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode`
  # must list one file, and after boot `cat` on it must print 1. The unit fails
  # (visible in `systemctl --failed`) if the attribute is missing or the write
  # does not stick, rather than silently doing nothing.
  systemd.services.battery-conservation = {
    description = "IdeaPad battery conservation mode (stop charging at ~60%)";
    wantedBy = ["multi-user.target"];
    after = ["systemd-modules-load.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "battery-conservation" ''
        shopt -s nullglob
        attrs=(/sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode)
        if [ ''${#attrs[@]} -ne 1 ]; then
          echo "battery-conservation: ERROR expected 1 conservation_mode attribute, found ''${#attrs[@]}" >&2
          exit 1
        fi
        echo 1 > "''${attrs[0]}"
        read -r now < "''${attrs[0]}"
        if [ "$now" != 1 ]; then
          echo "battery-conservation: ERROR wrote 1, read back $now" >&2
          exit 1
        fi
        echo "battery-conservation: enabled (''${attrs[0]})"
      '';
    };
  };

  # VERIFY at install: must equal the value nixos-generate-config writes into
  # /mnt/etc/nixos/configuration.nix on this machine. Never change it later.
  system.stateVersion = "26.05";
}
