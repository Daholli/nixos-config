{
  flake.modules.nixos.infra-automation =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.local.infraAutomation;
      user = "infra-bot";
      secret = name: config.sops.secrets.${name}.path;
      channels = map (
        expr: "${cfg.circusProject}-${expr}"
      ) config.local.circus.projects.${cfg.circusProject}.promoteJobsets;

      checkout = branch: ''
        repo="$STATE_DIRECTORY/repo"
        [ -d "$repo/.git" ] || git clone --quiet ${cfg.repoUrl} "$repo"
        cd "$repo"
        git fetch --quiet --prune origin
        git checkout --quiet -B ${branch} origin/${branch}
        git clean -qfdx
      '';

      unit =
        name: extra:
        lib.recursiveUpdate {
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          onFailure = [ "infra-notify-failure@%n.service" ];
          path = with pkgs; [
            bash
            coreutils
            curl
            gawk
            gitMinimal
            gnugrep
            gnused
            jq
            openssh
            tack
            config.nix.package
          ];
          environment = {
            GIT_SSH_COMMAND = "ssh -i ${secret "tangled/push-key"} -o IdentitiesOnly=yes";
            GIT_AUTHOR_NAME = "loptland[bot]";
            GIT_AUTHOR_EMAIL = "loptland@christophhollizeck.dev";
            GIT_COMMITTER_NAME = "loptland[bot]";
            GIT_COMMITTER_EMAIL = "loptland@christophhollizeck.dev";
          };
          serviceConfig = {
            Type = "oneshot";
            User = user;
            Group = user;
            SupplementaryGroups = [ "secrets-access" ];
            StateDirectory = name;
            PrivateTmp = true;
          };
        } extra;
    in
    {
      options.local.infraAutomation = {
        enable = lib.mkEnableOption "promote, nightly update and audit of the infra repo as systemd units";
        sopsFile = lib.mkOption {
          type = lib.types.path;
          description = "sops file holding tangled/push-key and the infra/* Matrix webhooks.";
        };
        repoUrl = lib.mkOption {
          type = lib.types.str;
          example = "ssh://git@knot.example.com:2222/owner.example.com/infra";
          description = "SSH URL the units fetch from and push to.";
        };
        circusProject = lib.mkOption {
          type = lib.types.str;
          default = "nixos-config";
          description = "circus project whose promoteJobsets channels gate promotion.";
        };
      };

      config = lib.mkIf cfg.enable {
        users.users.${user} = {
          isSystemUser = true;
          group = user;
          home = "/var/lib/${user}";
          createHome = true;
        };
        users.groups.${user} = { };

        sops.secrets = {
          "tangled/push-key" = {
            inherit (cfg) sopsFile;
            owner = user;
            mode = "0400";
          };
          "infra/matrix-ci-webhook".sopsFile = cfg.sopsFile;
          "infra/matrix-audit-webhook".sopsFile = cfg.sopsFile;
        };

        systemd.services = {
          infra-promote = unit "infra-promote" {
            description = "Merge the commit every circus channel passed into main";
            script = ''
              rev=
              for channel in ${lib.concatStringsSep " " channels}; do
                r=$(curl -fsS "http://127.0.0.1:${toString config.local.circus.port}/channel/$channel/git-revision") || { echo "$channel has no passing evaluation yet"; exit 0; }
                if [ -n "$rev" ] && [ "$r" != "$rev" ]; then
                  echo "channels disagree ($channel at $r, others at $rev); waiting"
                  exit 0
                fi
                rev=$r
              done
              ${checkout "main"}
              git merge-base --is-ancestor "$rev" origin/develop || { echo "$rev is not on develop"; exit 0; }
              git merge-base --is-ancestor "$rev" HEAD && { echo "$rev already promoted"; exit 0; }
              git merge --no-ff -m "promote $rev" "$rev"
              git push origin main
            '';
          };

          infra-nightly-update = unit "infra-nightly-update" {
            description = "Update tack pins and jbcontext on develop";
            environment.TACK_NIX_CONF_TOKENS = "1";
            script = ''
              ${checkout "develop"}
              bash modules/dev/update-jbcontext.sh || echo "jbcontext update failed, continuing"
              tack update
              git diff --quiet && { echo "No changes"; exit 0; }
              git commit --quiet --all --message "chore: update flake"
              git push origin develop
            '';
          };

          infra-audit = unit "infra-audit" {
            description = "Vulnerability and version audit of main";
            environment.NIX_AUDIT_SMTP_URL = "smtps://forgejo%40christophhollizeck.dev@mail.christophhollizeck.dev:465";
            serviceConfig = {
              LoadCredential = [
                "smtp:${secret "forgejo/mail/password"}"
                "matrix:${secret "infra/matrix-audit-webhook"}"
              ];
              # carry over the baseline the forgejo workflow built up
              ExecStartPre = "+${pkgs.writeShellScript "infra-audit-import-state" ''
                for f in hosts nixberry; do
                  old=/var/lib/forgejo-runner/native/nix-audit/$f.json
                  new=/var/lib/infra-audit/$f.json
                  [ -e "$new" ] || [ ! -e "$old" ] || install -m 0644 -o ${user} -g ${user} "$old" "$new"
                done
              ''}";
            };
            script = ''
              ${checkout "main"}
              rev=$(git rev-parse HEAD)
              [ "$rev" = "$(cat "$STATE_DIRECTORY/audited" 2>/dev/null)" ] && { echo "$rev already audited"; exit 0; }
              NIX_AUDIT_SMTP_PASSWORD=$(< "$CREDENTIALS_DIRECTORY/smtp")
              NIX_AUDIT_MATRIX_WEBHOOK=$(< "$CREDENTIALS_DIRECTORY/matrix")
              export NIX_AUDIT_SMTP_PASSWORD NIX_AUDIT_MATRIX_WEBHOOK
              NIX_AUDIT_SCOPE=hosts NIX_AUDIT_STATE="$STATE_DIRECTORY/hosts.json" \
                nix run .#nix-audit -- report loptland yggdrasil
              NIX_AUDIT_SCOPE=nixberry NIX_AUDIT_STATE="$STATE_DIRECTORY/nixberry.json" \
                nix run .#nix-audit -- report --host nixberry nixberry
              echo "$rev" > "$STATE_DIRECTORY/audited"
            '';
          };

          "infra-notify-failure@" = {
            description = "Report failed %i to Matrix";
            path = [
              pkgs.curl
              pkgs.jq
            ];
            scriptArgs = "%i";
            serviceConfig = {
              Type = "oneshot";
              DynamicUser = true;
              LoadCredential = "webhook:${secret "infra/matrix-ci-webhook"}";
            };
            script = ''
              jq -n --arg text "❌ **$1** failed on ${config.networking.hostName}" '{text: $text}' \
                | curl -fsS -H 'Content-Type: application/json' --data @- "$(< "$CREDENTIALS_DIRECTORY/webhook")"
            '';
          };
        };

        systemd.timers = {
          infra-promote = {
            wantedBy = [ "timers.target" ];
            timerConfig.OnCalendar = "*:0/15";
          };
          infra-nightly-update = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = "02:00";
              Persistent = true;
            };
          };
          infra-audit = {
            wantedBy = [ "timers.target" ];
            timerConfig.OnCalendar = "*:7/15";
          };
        };
      };
    };
}
