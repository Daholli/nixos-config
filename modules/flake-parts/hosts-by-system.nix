{ config, lib, ... }:
{
  # circus builds one jobset per system; this lets each evaluate only its own hosts
  flake.nixosConfigurationsBySystem = lib.foldlAttrs (
    acc: name: host:
    let
      system = host.config.nixpkgs.hostPlatform.system;
    in
    acc
    // {
      ${system} = (acc.${system} or { }) // {
        ${name} = host.config.system.build.toplevel;
      };
    }
  ) { } config.flake.nixosConfigurations;
}
