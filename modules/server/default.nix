{
  flake.modules.nixos.server =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      environment.systemPackages = [
        pkgs.kitty.terminfo
        pkgs.dix
      ];

      system.autoUpgrade = {
        enable = true;
        flake = "git+https://git.christophhollizeck.dev/daholli.alwayssleepy.online/infra";
        dates = "06:30";
        randomizedDelaySec = "30m";
        fixedRandomDelay = true;
        allowReboot = lib.mkDefault true;
        rebootWindow = {
          lower = "06:30";
          upper = "08:30";
        };
      };

      # main only moves on promote, so upgrade as soon as it does; reboots still wait for rebootWindow
      systemd.services.nixos-upgrade-watch = {
        description = "Start nixos-upgrade when main moves";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        path = [ pkgs.git ];
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "nixos-upgrade-watch";
        };
        script = ''
          rev=$(git ls-remote ${lib.removePrefix "git+" config.system.autoUpgrade.flake} refs/heads/main | cut -f1)
          [ -n "$rev" ]
          last=$(cat "$STATE_DIRECTORY/rev" 2>/dev/null) || { echo "$rev" > "$STATE_DIRECTORY/rev"; exit 0; }
          [ "$rev" = "$last" ] && exit 0
          echo "$rev" > "$STATE_DIRECTORY/rev"
          echo "main moved to $rev, starting nixos-upgrade"
          systemctl start --no-block nixos-upgrade.service
        '';
      };
      systemd.timers.nixos-upgrade-watch = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = "*:5/15";
      };
    };
}
