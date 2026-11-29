{
  inputs,
  ...
}:
{
  imports = [
    inputs.treefmt-nix.flakeModule
    inputs.git-hooks.flakeModule
  ];

  perSystem = { config, system, ... }: {
    pre-commit = {
      check.enable = false;
      settings.hooks.treefmt = {
        enable = true;
        package = config.treefmt.build.wrapper;
      };
    };

    treefmt = {
      imports = [ ./_treefmt.nix ];
      flakeCheck = system == "x86_64-linux";
    };
  };
}
