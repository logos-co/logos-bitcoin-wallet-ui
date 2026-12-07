{
  description = "Logos bitcoin_wallet_ui: the Bitcoin wallet app. Takes no signing password and holds no key material.";

  inputs = {
    # Follows master; flake.lock holds the revision.
    logos-module-builder.url = "github:logos-co/logos-module-builder";
    # bitcoin_wallet_backend is reached through contracts/, named by dependency_overrides.
    # contracts/intents.lidl, for the backend's modules().bind_intents(): the file only, so
    # nothing of intents_module is built or bundled.
    logos-intents-module = {
      url = "github:logos-co/logos-intents-module";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };
  };

  outputs = inputs@{ logos-module-builder, logos-intents-module, ... }:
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

      # An app providing the five intents the backend asks for, answering from deliver() as
      # tests/intents.mjs sets it. Not shipped.
      provider = logos-module-builder.lib.mkLogosQmlModule {
        src = ./tests/fixtures/intent-provider;
        configFile = ./tests/fixtures/intent-provider/metadata.json;
        flakeInputs = { inherit logos-module-builder logos-intents-module; };
      };

      withFixtures = system: apps:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in apps // {
          ui-tests = {
            type = "app";
            # tests/intents.mjs and tests/narrow-width-open.mjs open a wallet first: more than the
            # default 120 s a file.
            # The provider stands in for the apps the backend asks. Every request opens only just
            # after a click in the app's screen, as for an app that doesn't ship with Basecamp
            # (standalone mode counts the app as one that does): tests/intents.mjs clicks.
            program = "${pkgs.writeShellScript "bitcoin-wallet-ui-tests" ''
              export LOGOS_TEST_TIMEOUT="''${LOGOS_TEST_TIMEOUT:-300}"
              exec ${apps.ui-tests.program} \
                --module ${backendFixture.packages.${system}.install} \
                --module ${managerFixture.packages.${system}.install} \
                --module ${provider.packages.${system}.install} --intents-attention interactive "$@"
            ''}";
          };
        };

      # The backend asks through intents_module: its own metadata.json, which intents_module
      # reads, declares the five intents, and the view asks for none (ci/no-qml-intents.sh).
      intentRequester = system:
        let
          pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
          app = module.packages.${system}.default;
        in pkgs.runCommand "bitcoin-wallet-ui-intent-requester" { nativeBuildInputs = [ pkgs.jq ]; } ''
          set -euo pipefail
          jq -e '[.uses[].intent] | sort == ["bitcoin.node.configure", "evm.accounts.manage",
                                             "evm.signing.approve", "tor.manage", "wallets.unlock"]' \
            ${app}/lib/bitcoin_wallet_ui_backend/metadata.json > /dev/null \
            || { echo "FAIL: the backend's metadata.json does not use the five intents"; exit 1; }
          echo "PASS: the backend's metadata.json uses the five intents"
          bash ${./ci/no-qml-intents.sh} ${./qml}
          touch $out
        '';

      # The asks' bookkeeping (src/ask_book.*), without Qt or Basecamp.
      askBook = system:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in pkgs.runCommandCC "bitcoin-wallet-ui-ask-book" { } ''
          $CXX -std=c++17 -Wall -Wextra -Werror -I${./src} ${./tests/ask_book_test.cpp} ${./src/ask_book.cpp} -o ask-book
          ./ask-book
          touch $out
        '';
    in
    module // {
      packages = builtins.mapAttrs (system: packages:
        if system == "x86_64-windows" then packages else packages // {
          fixture-backend = backendFixture.packages.${system}.install;
          fixture-manager = managerFixture.packages.${system}.install;
          intent-provider = provider.packages.${system}.install;
        }) module.packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else withFixtures system apps)
        module.apps;
      checks = builtins.mapAttrs (system: checks:
        if system == "x86_64-windows" then checks else checks // { intent-requester = intentRequester system; ask-book = askBook system; })
        module.checks;
    };
}
