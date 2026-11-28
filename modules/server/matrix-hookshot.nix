{
  flake.modules.nixos.matrix-hookshot =
    { pkgs, ... }:
    let
      matrixDomain = "alwayssleepy.online";
      appservicePort = 9993;
      webhookPort = 9000;
      stateDir = "/var/lib/matrix-hookshot";
      registration = "${stateDir}/registration.yaml";
    in
    {
      # Tokens are generated on the host once, like hookshot's own passkey, so no secret has to
      # be provisioned before the first deploy.
      systemd.services.matrix-hookshot-registration = {
        description = "Generate the matrix-hookshot appservice registration";
        before = [
          "matrix-hookshot.service"
          "matrix-synapse.service"
        ];
        requiredBy = [
          "matrix-hookshot.service"
          "matrix-synapse.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "matrix-hookshot";
        };
        path = [ pkgs.openssl ];
        script = ''
          [ -f ${registration} ] && exit 0
          umask 027
          cat > ${registration}.tmp <<EOF
          id: matrix-hookshot
          as_token: $(openssl rand -hex 32)
          hs_token: $(openssl rand -hex 32)
          namespaces:
            rooms: []
            aliases: []
            users:
              - regex: "@hookshot:${matrixDomain}"
                exclusive: true
              - regex: "@_webhooks_.*:${matrixDomain}"
                exclusive: true
          sender_localpart: hookshot
          url: "http://127.0.0.1:${toString appservicePort}"
          rate_limited: false
          EOF
          chgrp matrix-synapse ${registration}.tmp
          mv ${registration}.tmp ${registration}
        '';
      };

      services.matrix-synapse.settings.app_service_config_files = [ registration ];

      services.matrix-hookshot = {
        enable = true;
        registrationFile = registration;
        settings = {
          bridge = {
            domain = matrixDomain;
            url = "http://localhost:8008";
            mediaUrl = "https://matrix.${matrixDomain}";
            port = appservicePort;
            bindAddress = "127.0.0.1";
          };
          passFile = "${stateDir}/passkey.pem";
          logging.level = "info";
          permissions = [
            {
              actor = "@daholli:${matrixDomain}";
              services = [
                {
                  service = "*";
                  level = "admin";
                }
              ];
            }
          ];
          bot.displayname = "Hookshot";
          generic = {
            enabled = true;
            urlPrefix = "https://hooks.${matrixDomain}/webhook/";
            # Needed to turn circus' build JSON into a message and drop successful builds.
            allowJsTransformationFunctions = true;
          };
          listeners = [
            {
              port = webhookPort;
              bindAddress = "127.0.0.1";
              resources = [ "webhooks" ];
            }
          ];
        };
      };

      systemd.services.matrix-hookshot.serviceConfig.StateDirectory = "matrix-hookshot";
    };
}
