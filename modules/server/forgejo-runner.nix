{
  flake.modules.nixos.forgejo-runner =
    {
      config,
      pkgs,
      lib,
      inputs,
      ...
    }:
    {
      options.local.forgejoRunner = {
        sopsFile = lib.mkOption {
          type = lib.types.path;
          description = "Path to the sops secrets file containing forgejo/runner/token.";
        };
        uuid = lib.mkOption {
          type = lib.types.str;
          description = "UUID of the runner as registered on the Forgejo instance.";
        };
        name = lib.mkOption {
          type = lib.types.str;
          description = "Display name of the runner shown in Forgejo.";
        };
        labels = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Extra runner labels in addition to native:host and <system>:host.";
        };
        maxJobs = lib.mkOption {
          type = lib.types.int;
          default = 1;
          description = "Max parallel nix builds (passed via NIX_CONFIG to the runner).";
        };

        container = lib.mkOption {
          default = null;
          description = "A second runner instance that executes jobs in ephemeral podman containers instead of on the host.";
          type = lib.types.nullOr (
            lib.types.submodule {
              options = {
                sopsFile = lib.mkOption {
                  type = lib.types.path;
                  description = "Path to the sops secrets file containing forgejo/runner/container/token.";
                };
                uuid = lib.mkOption {
                  type = lib.types.str;
                  description = "UUID of the container runner as registered on the Forgejo instance.";
                };
                name = lib.mkOption {
                  type = lib.types.str;
                  description = "Display name of the container runner shown in Forgejo.";
                };
                labels = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ "container:docker://node:20-bookworm" ];
                  description = "Runner labels, each mapping a `runs-on` value to a docker image.";
                };
              };
            }
          );
        };
      };

      config =
        let
          effectiveLabels = [
            "native:host"
            "${pkgs.stdenv.hostPlatform.system}:host"
          ]
          ++ config.local.forgejoRunner.labels;
          containerCfg = config.local.forgejoRunner.container;
          runnerSettings = labels: uuid: {
            log.level = "info";
            runner = {
              capacity = 1;
              timeout = "24h";
              shutdown_timeout = "5s";
              fetch_timeout = "10s";
              fetch_interval = "5s";
              inherit labels;
            };
            server.connections.forgejo = {
              url = "https://git-old.christophhollizeck.dev/";
              inherit uuid;
            };
          };
        in
        lib.mkMerge [
          {
            sops.secrets."forgejo/runner/token" = {
              sopsFile = config.local.forgejoRunner.sopsFile;
            };

            services.forgejo-runner.instances.native = {
              enable = true;
              settings = runnerSettings effectiveLabels config.local.forgejoRunner.uuid;
              secrets.server.connections.forgejo.token_url = config.sops.secrets."forgejo/runner/token".path;
              hostPackages = with pkgs; [
                bash
                attic
                coreutils
                curl
                gawk
                gitMinimal
                gnugrep
                gnused
                jq
                nodejs
                openssh
                tack
                wget
                config.nix.package
                inputs.omnix.packages.${pkgs.stdenv.hostPlatform.system}.default
              ];
            };

            systemd.services."forgejo-runner-native" = {
              environment = {
                NIX_CONFIG = "max-jobs = ${toString config.local.forgejoRunner.maxJobs}";
                TACK_NIX_CONF_TOKENS = "1";
              };
              serviceConfig = {
                User = "forgejo-runner";
                MemoryHigh = "70%";
                OOMScoreAdjust = 500;
                SupplementaryGroups = [ "secrets-access" ];
                PrivateTmp = true;
              };
            };
          }
          (lib.mkIf (containerCfg != null) {
            virtualisation.podman.enable = true;

            sops.secrets."forgejo/runner/container/token" = {
              inherit (containerCfg) sopsFile;
            };

            services.forgejo-runner.instances.container = {
              enable = true;
              settings = runnerSettings containerCfg.labels containerCfg.uuid;
              secrets.server.connections.forgejo.token_url =
                config.sops.secrets."forgejo/runner/container/token".path;
            };

            systemd.services."forgejo-runner-container".serviceConfig = {
              MemoryHigh = "70%";
              OOMScoreAdjust = 500;
              PrivateTmp = true;
            };
          })
        ];
    };
}
