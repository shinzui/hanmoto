{ ... }:
{
  perSystem = { config, lib, pkgs, ... }:
    let
      executables = package: lib.getBin (pkgs.haskell.lib.enableSeparateBinOutput package);
    in
    {
      haskellProject = {
        runtime = {
          applicationRegistry.unicode-transforms = [{
            min = "0.4.0.1";
            max = "0.4.0.2";
            patch = { pkg, haskellLib, ... }: haskellLib.overrideCabal
              (_: {
                # Hackage r10 admits the retained Unicode tables and QuickCheck version.
                revision = "10";
                editedCabalFile = "b9162641de63cfe4eda8ad3ab4b483f6197173736751c7b3246c62b2b7107168";
              })
              pkg;
          }];
          runtimeSelection = {
            name = "keiro-runtime";
            generation = 6;
            channel = "hackage";
            configuration = {
              compiler = "ghc9124";
              disableHaddock = true;
              disableProfiling = true;
            };
          };
          applicationSelections = {
            heni = 1;
            hinagata = 1;
            kioku = 9;
            okf = 5;
            openapi-hs = 1;
            relay-pagination = 3;
            servant-openapi-hs = 1;
            shikumi-baikai = 9;
            shoko = 1;
            typesafe-hs = 1;
          };
        };
        ownPackages = [ "hanmoto-core" "hanmoto-api" "hanmoto-migrations" "hanmoto-workers" "hanmoto-server" "hanmoto-client" ];
        applicationOverlays = [
          (final: _: builtins.listToAttrs (map
            (name: {
              inherit name;
              value =
                let package = final.callCabal2nix name (./. + "/${name}") { };
                in if name == "hanmoto-migrations"
                then pkgs.haskell.lib.disableCabalFlag package "test-support"
                # The core PostgreSQL suite runs through Cabal in the development shell.
                else if name == "hanmoto-core"
                then pkgs.haskell.lib.dontCheck package
                else package;
            })
            config.haskellProject.ownPackages))
        ];
        withHls = false;
      };
      packages = {
        hanmoto-server = executables config.haskellProject.applicationScope.hanmoto-server;
        hanmoto-migrate = executables config.haskellProject.applicationScope.hanmoto-migrations;
        default = config.packages.hanmoto-server;
      };
    };
}
