{
  flake.modules.nixos.tangled-knot =
    {
      config,
      lib,
      inputs,
      ...
    }:
    let
      cfg = config.local.tangledKnot;
    in
    {
      imports = [ inputs.tangled.nixosModules.knot-rs ];

      options.local.tangledKnot = {
        sopsFile = lib.mkOption {
          type = lib.types.path;
          description = "sops file holding tangled/knot/master-key (base64, 32+ bytes).";
        };
        hostname = lib.mkOption {
          type = lib.types.str;
          description = "Public hostname, which is also the knot's did:web identity.";
        };
        admins = lib.mkOption {
          type = lib.types.nonEmptyListOf lib.types.str;
          description = "DIDs with knot-admin authority; the first is the advertised owner.";
        };
        contactEmail = lib.mkOption {
          type = lib.types.str;
          description = "Operator contact served publicly by describeKnot.";
        };
      };

      config = {
        sops.secrets."tangled/knot/master-key" = {
          inherit (cfg) sopsFile;
          restartUnits = [ "knot-rs.service" ];
        };

        sops.templates."knot.env".content = ''
          KNOT_MASTER_KEY=${config.sops.placeholder."tangled/knot/master-key"}
        '';

        services.tangled.knot-rs = {
          enable = true;
          environmentFile = config.sops.templates."knot.env".path;
          settings = {
            server = {
              inherit (cfg) hostname admins;
            };
            atproto.plc_directory = "https://plc.directory";
            contact.email = cfg.contactEmail;
            # nginx's recommendedProxySettings overwrites this with $remote_addr
            xrpc.trusted_proxy_header = "x-real-ip";
          };
        };
      };
    };
}
