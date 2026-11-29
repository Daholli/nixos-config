topLevel: {
  flake.modules.nixos."hosts/loptland" =
    {
      config,
      pkgs,
      modulesPath,
      ...
    }:
    {
      nixpkgs.config.allowUnfree = true;
      services.qemuGuest.enable = true;

      # TODO: dunno why I need this packge
      environment.systemPackages = [ pkgs.dconf ];

      imports = with topLevel.config.flake.modules.nixos; [
        (modulesPath + "/profiles/qemu-guest.nix")

        # System modules
        base
        server
        prometheus-exporters
        unbound-resolver
        loptland-acme
        forgejo
        forgejo-runner
        tangled-knot
        infra-automation
        circus

        # services
        attic
        matrix-synapse
        matrix-authentication-service
        mautrix-signal
        matrix-hookshot
        matrix-rtc
        sable-web
        website

        # game server
        # minecraft-server
        factorio-server

        # apps

        # Users
        cholli
        root
      ];

      services.tailscale = {
        enable = true;
        useRoutingFeatures = "client";
        extraSetFlags = [ "--accept-dns=false" ];
      };

      networking = {
        firewall.allowedTCPPorts = [
          80
          443
        ];
        # SMTPS for the nixberry CI runner's audit mails.
        firewall.interfaces.tailscale0.allowedTCPPorts = [ 465 ];

        interfaces.ens3.ipv6.addresses = [
          {
            address = "2a03:4000:15:115:b849:e2ff:fe9a:60d1";
            prefixLength = 64;
          }
        ];
        defaultGateway6 = {
          address = "fe80::1";
          interface = "ens3";
        };
        dhcpcd.extraConfig = "noipv4ll";
      };

      sops.secrets."modern-recorder/deploy-key" = {
        sopsFile = ../../../secrets/secrets-loptland.yaml;
        mode = "0440";
        owner = "root";
        group = "secrets-access";
      };

      programs.ssh = {
        extraConfig = ''
          Host git.christophhollizeck.dev git-old.christophhollizeck.dev
            IdentityFile ${config.sops.secrets."modern-recorder/deploy-key".path}
            IdentitiesOnly yes
        '';
        knownHosts.knot = {
          hostNames = [ "[git.christophhollizeck.dev]:2222" ];
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOnO9cd6GmjsQgy8upDPMZPxO9E6/NZ/+weQ3K8hQUY7";
        };
        knownHosts."git.christophhollizeck.dev" = {
          extraHostNames = [ "git-old.christophhollizeck.dev" ];
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAxMv6Fxv+4Kgf0Uv6qBPqz2DXHt0yE9BE86X3rgubGC";
        };
      };

      # lets circus evaluate nixberry: its eval-time (IFD) builds are aarch64
      sops.secrets."remotebuild/private-key".sopsFile = ../../../secrets/secrets.yaml;
      programs.ssh.knownHosts.nixberry = {
        hostNames = [ "100.90.93.35" ];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILfoc3gy5bS88zEj5B7KUmtwskAaG5zoIMcDrHfkxjGl";
      };
      nix = {
        distributedBuilds = true;
        settings.builders-use-substitutes = true;
        buildMachines = [
          {
            # nixberry over tailscale
            hostName = "100.90.93.35";
            sshUser = "remotebuild";
            sshKey = config.sops.secrets."remotebuild/private-key".path;
            systems = [ "aarch64-linux" ];
            protocol = "ssh-ng";
          }
        ];
      };

      local.circus = {
        sopsFile = ../../../secrets/secrets-loptland.yaml;
        domain = "ci.christophhollizeck.dev";
        notifyWebhook = true;
        workers = 2;
        joinTokens.nixberry = "2731b449d3bba05def4f5400c2022b44f7f465681fe9369b4600f3fe4bf0ffa7";
        projects.nixos-config = {
          forge = "none";
          url = "https://git.christophhollizeck.dev/daholli.alwayssleepy.online/infra";
          branch = "develop";
          promoteJobsets = [ "nixosConfigurations" ];
          jobsets = [
            "nixosConfigurations"
            "packages"
            "devShells"
            "checks"
          ];
        };
      };

      local.forgejoRunner = {
        sopsFile = ../../../secrets/secrets-loptland.yaml;
        name = "Loptland";
        uuid = "dace2c49-4ed9-4d8f-9afa-7e75afa0fe01";
        maxJobs = 1;

        container = {
          sopsFile = ../../../secrets/secrets-loptland.yaml;
          name = "Loptland container";
          uuid = "389bf7c2-6081-4d95-8f0a-7e0469d9d753";
          labels = [ "container:docker://node:20-bookworm" ];
        };
      };

      local.infraAutomation = {
        enable = true;
        sopsFile = ../../../secrets/secrets-loptland.yaml;
        repoUrl = "ssh://daholli.alwayssleepy.online@git.christophhollizeck.dev:2222/daholli.alwayssleepy.online/infra";
      };

      local.tangledKnot = {
        sopsFile = ../../../secrets/secrets-loptland.yaml;
        hostname = "git.christophhollizeck.dev";
        admins = [ topLevel.config.flake.meta.users.cholli.atprotoDid ];
        contactEmail = topLevel.config.flake.meta.users.cholli.email;
      };
    };
}
