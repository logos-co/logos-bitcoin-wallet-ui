{
  description = "Logos bitcoin_wallet_ui: the Bitcoin wallet app. Takes no signing password and holds no key material.";

  inputs = {
    # Follows master; flake.lock holds the revision.
    logos-module-builder.url = "github:logos-co/logos-module-builder";
    # bitcoin_wallet_backend is reached through contracts/, named by dependency_overrides.
  };

  outputs = inputs@{ logos-module-builder, ... }:
    let
      module = logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        configFile = ./metadata.json;
        flakeInputs = inputs;
      };

      # The doctests' stand-ins for bitcoin_wallet_backend and signer_manager_module, which
      # `nix run .#ui-tests` installs beside the app: its dependencies are contracts, not flake
      # inputs, so nothing else would. Not shipped.
      fixture = dir: logos-module-builder.lib.mkLogosModule {
        src = dir;
        configFile = dir + "/metadata.json";
        flakeInputs = { inherit logos-module-builder; };
      };
      backendFixture = fixture ./doctests/fixture-backend;
      managerFixture = fixture ./doctests/fixture-manager;

      withFixtures = system: apps:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in apps // {
          ui-tests = {
            type = "app";
            # tests/narrow-width-open.mjs opens a wallet first: more than the default 120 s a file.
            program = "${pkgs.writeShellScript "bitcoin-wallet-ui-tests" ''
              export LOGOS_TEST_TIMEOUT="''${LOGOS_TEST_TIMEOUT:-300}"
              exec ${apps.ui-tests.program} \
                --module ${backendFixture.packages.${system}.install} \
                --module ${managerFixture.packages.${system}.install} "$@"
            ''}";
          };
        };
    in
    module // {
      packages = builtins.mapAttrs (system: packages:
        if system == "x86_64-windows" then packages else packages // {
          fixture-backend = backendFixture.packages.${system}.install;
          fixture-manager = managerFixture.packages.${system}.install;
        }) module.packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else withFixtures system apps)
        module.apps;
    };
}
