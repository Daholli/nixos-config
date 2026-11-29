{
  flake.modules.nixos.circus =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.local.circus;
      promoting = lib.filterAttrs (_: project: project.promoteWorkflow != null) cfg.projects;
    in
    {
      systemd.services = lib.mapAttrs' (
        name: project:
        lib.nameValuePair "circus-promote-${name}" {
          description = "Dispatch ${project.promoteWorkflow} when the ${name} circus channels advance";
          after = [ "circus-server.service" ];
          path = [ pkgs.curl ];
          serviceConfig = {
            Type = "oneshot";
            DynamicUser = true;
            StateDirectory = "circus-promote-${name}";
            LoadCredential = "token:${config.sops.secrets."circus/forgejo-token".path}";
          };
          script = ''
            rev=
            for channel in ${lib.concatMapStringsSep " " (expr: "${name}-${expr}") project.promoteJobsets}; do
              r=$(curl -fsS "http://127.0.0.1:${toString cfg.port}/channel/$channel/git-revision") || { echo "$channel has no passing evaluation yet"; exit 0; }
              if [ -n "$rev" ] && [ "$r" != "$rev" ]; then
                echo "channels disagree ($channel at $r, others at $rev); waiting"
                exit 0
              fi
              rev=$r
            done
            [ "$rev" = "$(cat "$STATE_DIRECTORY/rev" 2>/dev/null)" ] && { echo "$rev already dispatched"; exit 0; }
            curl -fsS -X POST \
              -H "Authorization: token $(< "$CREDENTIALS_DIRECTORY/token")" \
              -H "Content-Type: application/json" \
              -d '{"ref":"${project.branch}"}' \
              "${config.services.forgejo.settings.server.ROOT_URL}/api/v1/repos/${project.repo}/actions/workflows/${project.promoteWorkflow}/dispatches"
            echo "dispatched ${project.promoteWorkflow} for $rev"
            echo "$rev" > "$STATE_DIRECTORY/rev"
          '';
        }
      ) promoting;

      systemd.timers = lib.mapAttrs' (
        name: _:
        lib.nameValuePair "circus-promote-${name}" {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = "*:0/15";
        }
      ) promoting;
    };
}
