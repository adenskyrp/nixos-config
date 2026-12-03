{
  description = "adenskyrp's Pure Declarative Infrastructure & System Configurations";

  # No nixConfig block: chaotic.nixosModules.default already adds
  # nyx-cache.chaotic.cx to nix.settings, and a flake-level nixConfig is
  # ignored (with two warnings per command) unless accept-flake-config is set.

  # ---------------------------------------------------------------------------
  # FLAKE INPUTS (CHANNELS & PACKAGES)
  # ---------------------------------------------------------------------------
  inputs = {
    # Chaotic Nyx: CachyOS BORE Kernel, git Mesa, and performance overlays
    chaotic.url = "github:chaotic-cx/nyx/nyxpkgs-unstable";

    # Unify root nixpkgs onto Chaotic's exact nixpkgs revision so kernel module
    # aggregation and Mesa-git never skew ahead of Chaotic's binary cache.
    nixpkgs.follows = "chaotic/nixpkgs";

    # Deadlock Mod Manager overlay -- unified onto root nixpkgs to avoid evaluating a second nixpkgs tree
    grimoire = {
      url = "github:Slush97/grimoire";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative user-space environment management
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative Flatpak state: remotes, installed refs, per-app sandbox
    # overrides. Consumed by modules/sober.nix.
    # NO `inputs.nixpkgs.follows` HERE, DELIBERATELY (nix-flatpak has zero inputs).
    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=v0.7.0";
  };

  # ---------------------------------------------------------------------------
  # FLAKE OUTPUTS (SYSTEM COMPILATION MATRICES)
  # ---------------------------------------------------------------------------
  outputs = {
    self,
    nixpkgs,
    chaotic,
    home-manager,
    grimoire,
    nix-flatpak,
    ...
  } @ inputs: let
    # home: home-manager modules for crazycat, or [] for a headless host.
    mkHost = {
      hostName,
      home ? [],
      extraModules ? [],
    }:
      nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {inherit inputs;};
        modules =
          [
            {
              nixpkgs.overlays = [
                grimoire.overlays.default
              ];
            }
            chaotic.nixosModules.default
            nix-flatpak.nixosModules.nix-flatpak
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users = nixpkgs.lib.optionalAttrs (home != []) {
                crazycat.imports = home;
              };
            }
            ./hosts/${hostName}/configuration.nix
          ]
          ++ extraModules;
      };
  in {
    nixosConfigurations = {
      # Custom AM4 Desktop (AMD Ryzen 5 5600X / Radeon RX 5700 XT Navi 10 / ASRock B550M-HDV / Qualcomm WCN785x)
      desktop = mkHost {
        hostName = "desktop";
        home = [./home/crazycat.nix ./home/gaming.nix];
      };

      # Dell Latitude 3590: everyday laptop (same Hyprland profile, no gaming/latency tuning)
      latitude = mkHost {
        hostName = "latitude";
        home = [./home/crazycat.nix];
      };

      # Lenovo IdeaPad Slim 3 14AMN8: headless home network hub (AdGuard Home)
      ideapad = mkHost {hostName = "ideapad";};
    };
  };
}
