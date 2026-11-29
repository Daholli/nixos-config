topLevel: {
  flake.modules.nixos."hosts/loptland" =
    {
      config,
      lib,
      inputs,
      pkgs,
      ...
    }:
    let
      domainName = "christophhollizeck.dev";
      matrixDomain = "alwayssleepy.online";
      livekitPort = 7880;
      lkJwtPort = 8089;
      nixberry = "100.90.93.35"; # tailscale ip

      allowedCountries = [
        "AD"
        "AL"
        "AT"
        "AU"
        "BA"
        "BE"
        "BG"
        "CH"
        "CY"
        "CZ"
        "DE"
        "DK"
        "EE"
        "ES"
        "FI"
        "FR"
        "GB"
        "GI"
        "GR"
        "HR"
        "HU"
        "IE"
        "IS"
        "IT"
        "LI"
        "LT"
        "LU"
        "LV"
        "MC"
        "MD"
        "ME"
        "MK"
        "MT"
        "NL"
        "NO"
        "NZ"
        "PL"
        "PT"
        "RO"
        "RS"
        "SE"
        "SI"
        "SK"
        "SM"
        "UA"
        "US"
        "VA"
        "XK"
      ];

      geoFence = ''
        if ($geo_blocked) {
          return 403;
        }
      '';

      anubis = name: "http://unix:${config.services.anubis.instances.${name}.settings.BIND}";

      websocket = ''
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
      '';
    in
    {
      services.anubis.instances = {
        forgejo = lib.mkIf config.services.forgejo.enable {
          settings.TARGET = "http://localhost:3000";
        };
        homeassistant = {
          settings.TARGET = "http://${nixberry}:8123";
          policy.extraBots = [
            {
              name = "home-assistant-app";
              user_agent_regex = "Home ?Assistant/";
              action = "ALLOW";
            }
          ];
        };
        immich.settings.TARGET = "http://${nixberry}:2283";
      };

      users.users.nginx.extraGroups = [ config.users.groups.anubis.name ];

      # Access logs contain visitor IPs; keep 14 days instead of the 26-week
      # NixOS default, matching the website's Datenschutzerklärung.
      services.logrotate.settings.nginx = {
        frequency = "daily";
        rotate = 14;
      };

      services.nginx.package =
        inputs.nixpkgs-master.legacyPackages.${pkgs.stdenv.hostPlatform.system}.nginxStable;

      # block the SCTP root-escalation chain until the kernel is patched
      boot.extraModprobeConfig = "install sctp /bin/false";

      services.nginx = {
        enable = true;
        recommendedProxySettings = true;
        recommendedTlsSettings = true;
        additionalModules = [ pkgs.nginxModules.geoip2 ];

        appendHttpConfig = ''
          geoip2 ${pkgs.dbip-country-lite}/share/dbip/dbip-country-lite.mmdb {
            $geoip2_country_code source=$remote_addr country iso_code;
          }

          map $geoip2_country_code $geo_blocked {
            default 1;
            "" 0;
            ${lib.concatMapStringsSep "\n" (country: "${country} 0;") allowedCountries}
          }
        '';

        virtualHosts = {
          "attic.${domainName}" = lib.mkIf config.services.atticd.enable {
            forceSSL = true;
            useACMEHost = domainName;
            extraConfig = geoFence;

            locations."/" = {
              proxyPass = "http://localhost:8181";
              extraConfig = ''
                client_max_body_size 0;
                proxy_request_buffering off;
              '';
            };
          };

          ${config.local.circus.domain} = lib.mkIf config.services.circus.enable {
            forceSSL = true;
            useACMEHost = domainName;
            extraConfig = geoFence;

            locations."/" = {
              proxyPass = "http://127.0.0.1:${toString config.local.circus.port}";
              proxyWebsockets = true;
            };
          };

          "git-old.${domainName}" = lib.mkIf config.services.forgejo.enable {
            forceSSL = true;
            useACMEHost = domainName;

            locations =
              lib.genAttrs
                [
                  "/api/"
                  "/v2/"
                  "~ ^/[^/]+/[^/]+\\.git/"
                  "~ /(info/refs|git-upload-pack|git-receive-pack)$"
                  "~ ^/[^/]+/[^/]+/badges/"
                ]
                (_: {
                  proxyPass = "http://localhost:3000";
                  extraConfig = ''
                    client_max_body_size 200M;
                  '';
                })
              // {
                "/" = {
                  proxyPass = anubis "forgejo";
                  extraConfig = ''
                    client_max_body_size 200M;
                  '';
                };
                "/metrics".return = "404";
              };
          };

          # no anubis or geofence: the tangled appview and git clients talk to the knot directly.
          # knot paths start with xrpc, .well-known, a did or a dotted handle; the rest is forgejo's
          "git.${domainName}" = lib.mkIf config.services.tangled.knot-rs.enable {
            forceSSL = true;
            useACMEHost = domainName;

            locations =
              lib.genAttrs
                [
                  "= /"
                  "/xrpc/"
                  "/.well-known/"
                  "~ ^/did:"
                  "~ ^/[^/]+\\.[^/]+/"
                ]
                (_: {
                  proxyPass = "http://${config.services.tangled.knot-rs.settings.server.listen_addr}";
                  proxyWebsockets = true;
                  extraConfig = ''
                    client_max_body_size 200M;
                  '';
                })
              // {
                "/".return = "308 https://git-old.${domainName}$request_uri";
              };
          };

          "ha.${domainName}" = {
            forceSSL = true;
            useACMEHost = domainName;
            extraConfig = geoFence;

            locations =
              lib.genAttrs [ "/api/" "/auth/" ] (_: {
                proxyPass = "http://${nixberry}:8123";
                extraConfig = websocket;
              })
              // {
                "/".proxyPass = anubis "homeassistant";
              };
          };

          "immich.${domainName}" = {
            forceSSL = true;
            useACMEHost = domainName;
            extraConfig = geoFence;

            locations =
              lib.genAttrs [ "/api/" "/.well-known/immich" ] (_: {
                proxyPass = "http://${nixberry}:2283";
                extraConfig = websocket + ''
                  client_max_body_size 50000M;
                '';
              })
              // {
                "/".proxyPass = anubis "immich";
              };
          };

          "matrix.${matrixDomain}" = lib.mkIf config.services.matrix-synapse.enable {
            forceSSL = true;
            useACMEHost = matrixDomain;

            # Regex locations are matched before the "/" prefix below.
            locations."~ ^/_matrix/client/(.*)/(login|logout|refresh)" = {
              proxyPass = "http://localhost:8080";
            };

            # MSC4143: advertise LiveKit as the RTC transport since Synapse doesn't implement this yet
            locations."= /_matrix/client/unstable/org.matrix.msc4143/rtc/transports" = {
              extraConfig = ''
                default_type application/json;
                add_header 'Access-Control-Allow-Origin' '*' always;
                add_header 'Access-Control-Allow-Methods' 'GET, POST, OPTIONS' always;
                add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type' always;
                if ($request_method = OPTIONS) {
                  return 204;
                }
                return 200 '{"rtc_transports":[{"type":"livekit","livekit_service_url":"https://call.${matrixDomain}/livekit/jwt"}]}';
              '';
            };

            locations."/" = {
              proxyPass = "http://localhost:${toString 8008}";
              extraConfig = ''
                client_max_body_size 50M;
              '';
            };
          };

          # Public https because circus refuses plain-http or internal webhook targets.
          "hooks.${matrixDomain}" = lib.mkIf config.services.matrix-hookshot.enable {
            forceSSL = true;
            useACMEHost = matrixDomain;
            locations."/webhook/".proxyPass = "http://127.0.0.1:9000";
          };

          "auth.${matrixDomain}" = lib.mkIf config.services.matrix-authentication-service.enable {
            forceSSL = true;
            useACMEHost = matrixDomain;

            locations."/" = {
              proxyPass = "http://localhost:8080";
            };
          };

          "call.${matrixDomain}" = lib.mkIf config.services.lk-jwt-service.enable {
            forceSSL = true;
            useACMEHost = matrixDomain;

            # Proxy lk-jwt-service for token generation
            locations."/livekit/jwt/" = {
              proxyPass = "http://localhost:${toString lkJwtPort}/";
            };

            # Proxy LiveKit SFU websocket
            locations."/livekit/sfu/" = {
              proxyPass = "http://localhost:${toString livekitPort}/";
              extraConfig = ''
                proxy_http_version 1.1;
                proxy_set_header Upgrade $http_upgrade;
                proxy_set_header Connection "upgrade";
                proxy_read_timeout 120s;
              '';
            };
          };

          # atproto handle verification for daholli.alwayssleepy.online
          "daholli.${matrixDomain}" = {
            forceSSL = true;
            useACMEHost = matrixDomain;

            locations."= /.well-known/atproto-did".extraConfig = ''
              default_type text/plain;
              return 200 "${topLevel.config.flake.meta.users.cholli.atprotoDid}";
            '';
            locations."/".return = "404";
          };

          # .well-known Matrix delegation so Matrix IDs are @user:alwayssleepy.online
          "alwayssleepy.online" = {
            forceSSL = true;
            useACMEHost = matrixDomain;

            locations."/.well-known/matrix/server" = {
              extraConfig = ''
                default_type application/json;
                return 200 '{"m.server":"matrix.${matrixDomain}:443"}';
              '';
            };

            locations."/.well-known/matrix/client" = {
              extraConfig = ''
                default_type application/json;
                add_header 'Access-Control-Allow-Origin' '*';
                return 200 '{"m.homeserver":{"base_url":"https://matrix.${matrixDomain}"},"org.matrix.msc4143.rtc_foci":[{"type":"livekit","livekit_service_url":"https://call.${matrixDomain}/livekit/jwt"}],"org.matrix.msc2965.authentication":{"issuer":"https://auth.${matrixDomain}/","account":"https://auth.${matrixDomain}/account"}}';
              '';
            };
          };

          "cholli.de" = {
            forceSSL = true;
            useACMEHost = "cholli.de";
            globalRedirect = domainName;
          };

          "~^(?<subdomain>.+)\\.cholli\\.de$" = {
            forceSSL = true;
            useACMEHost = "cholli.de";
            locations."/" = {
              extraConfig = ''
                return 301 https://$subdomain.${domainName}$request_uri;
              '';
            };
          };

          "_" = {
            default = true;
            forceSSL = true;
            useACMEHost = domainName;

            locations."/".return = "404";
          };
        };
      };

    };
}
