topLevel: {
  flake.modules.nixos."hosts/nixberry" =
    {
      config,
      inputs,
      pkgs,
      ...
    }:
    let
      ipAddress = "192.168.178.2";
      sopsFile = ../../../secrets/secrets-nixberry.yaml;
    in
    {
      nixpkgs = {
        config.allowUnfree = true;
      };

      boot.loader.raspberry-pi.bootloader = "kernel";

      zramSwap.enable = true;

      # hack, homemanager needs it
      programs.dconf.enable = true;

      sops.secrets.tailscale_key = {
        inherit sopsFile;
      };

      local.attic.watchStore.enable = true;

      # the cached kernel is built by nixos-raspberrypi's older nixpkgs, which lacks these
      # and the module certificates newer aggregateModules expects
      nixpkgs.overlays = [
        (_: _: {
          inherit (inputs.nixos-raspberrypi.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system})
            aggregateModules
            ;
        })
      ];
      boot.kernelPackages =
        inputs.nixos-raspberrypi.packages.${pkgs.stdenv.hostPlatform.system}.linuxPackages_rpi5.extend
          (
            _: kprev: {
              kernel = kprev.kernel.overrideAttrs (old: {
                passthru = (old.passthru or { }) // {
                  target = "Image";
                  buildDTBs = true;
                };
              });
            }
          );

      local.circusAgent = {
        sopsFile = ../../../secrets/secrets-nixberry.yaml;
        # loptland over tailscale
        runnerUrl = "circus://100.86.250.97:8443";
        maxJobs = 2;
      };

      imports =
        with topLevel.config.flake.modules.nixos;
        with inputs.nixos-raspberrypi.nixosModules;
        [
          raspberry-pi-5.base
          raspberry-pi-5.display-vc4

          # System modules
          base
          server
          prometheus-exporters
          unbound-resolver
          bluetooth
          circus-agent

          cholli
          root
        ];

      services.tailscale = {
        enable = true;
        package = inputs.nixpkgs-master.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tailscale;
        useRoutingFeatures = "server";
        authKeyFile = config.sops.secrets.tailscale_key.path;
        extraUpFlags = [ "--advertise-exit-node" ];
        extraSetFlags = [ "--accept-dns=false" ];
      };

      networking = {
        interfaces.end0 = {
          ipv4.addresses = [
            {
              address = ipAddress;
              prefixLength = 24;
            }
          ];
          useDHCP = true;
        };
        defaultGateway = {
          address = "192.168.178.1";
          interface = "end0";
        };

        firewall.allowedTCPPorts = [
          # Sonos
          1400
          1443
        ];

        # loptland only exposes SMTPS over tailscale.
        hosts."100.86.250.97" = [ "mail.christophhollizeck.dev" ];
      };
    };
}
