{ ... }:
{
  perSystem = { config, lib, pkgs, ... }:
    let
      executables = package: lib.getBin (pkgs.haskell.lib.enableSeparateBinOutput package);
      unkaiPackage = name: sha256: [{
        always = true;
        patch = { hself, haskellLib, ... }:
          let package = hself.callHackageDirect { pkg = name; ver = "0.1.0.1"; inherit sha256; } { };
          in if name == "unkai" || name == "unkai-core" then
            haskellLib.overrideCabal
              (old: {
                postPatch = (old.postPatch or "") + (if name == "unkai" then ''
                  substituteInPlace unkai.cabal \
                    --replace-fail 'crypton >=1.0 && <1.1' 'crypton >=1.0 && <1.2' \
                    --replace-fail 'crypton-x509 ^>=1.7' 'crypton-x509 >=1.7 && <1.10' \
                    --replace-fail 'crypton-x509-store ^>=1.6' 'crypton-x509-store >=1.6 && <1.10'
                '' else ''
                  substituteInPlace unkai-core.cabal \
                    --replace-fail 'base64 ^>=1.0' 'base64 >=1.0 && <2.1' \
                    --replace-fail 'http-api-data ^>=0.6' 'http-api-data >=0.6 && <0.8'
                '');
              })
              package else package;
      }];
    in
    {
      haskellProject = {
        runtime = {
          applicationRegistry.unkai = unkaiPackage "unkai" "sha256-EQnkRUvLSU8tUEDb9lhmHXhBxvQDHWVv5NR2JXHoL/Y=";
          applicationRegistry.unkai-core = unkaiPackage "unkai-core" "sha256-t2TLMfQZp4rZL1DBirRWR7qldtc8Qlp5V/YTDQZnbZ8=";
          applicationRegistry.unkai-storage = unkaiPackage "unkai-storage" "sha256-LY/eff8uaDol95AQ1RwoHMyfbmLPKdpSiNJmKt6qEqA=";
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
                else if name == "hanmoto-server"
                then pkgs.haskell.lib.disableCabalFlag package "management-test"
                else package;
            })
            config.haskellProject.ownPackages))
        ];
        withHls = false;
      };
      packages = {
        hanmoto = executables config.haskellProject.applicationScope.hanmoto-client;
        hanmoto-server = executables config.haskellProject.applicationScope.hanmoto-server;
        hanmoto-gateway = executables config.haskellProject.applicationScope.hanmoto-server;
        hanmoto-migrate = executables config.haskellProject.applicationScope.hanmoto-migrations;
        default = config.packages.hanmoto-server;
      };
      apps = {
        hanmoto = { type = "app"; program = "${config.packages.hanmoto}/bin/hanmoto"; };
        hanmoto-gateway = { type = "app"; program = "${config.packages.hanmoto-gateway}/bin/hanmoto-gateway"; };
      };
    };
}
