{ inputs, ... }:
{
  perSystem = { config, lib, pkgs, system, ... }:
    let
      executables = package: lib.getBin (pkgs.haskell.lib.enableSeparateBinOutput package);
      cli = executables config.haskellProject.applicationScope.hanmoto-client;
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
      cliRevision = builtins.substring 0 7 (inputs.self.shortRev or "dirty");
      # The image runs as an unprivileged user and needs a writable /tmp.
      imageTmp = pkgs.runCommand "hanmoto-image-tmp" { } "mkdir -p $out/tmp";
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
                else if name == "hanmoto-client"
                then
                  pkgs.haskell.lib.compose.overrideCabal
                    (old: {
                      configureFlags = (old.configureFlags or [ ]) ++ [
                        "--ghc-option=-DGIT_HASH=${builtins.toJSON cliRevision}"
                      ];
                    })
                    package
                else package;
            })
            config.haskellProject.ownPackages))
        ];
        withHls = false;
      };
      packages = {
        hanmoto =
          if pkgs.stdenv.hostPlatform.isLinux
          then
            pkgs.symlinkJoin
              {
                name = "hanmoto-cli";
                paths = [ cli ];
                nativeBuildInputs = [ pkgs.makeWrapper ];
                postBuild = ''
                  wrapProgram "$out/bin/hanmoto" --suffix PATH : ${lib.makeBinPath [ pkgs.libsecret pkgs.xdg-utils ]}
                '';
              }
          else cli;
        hanmoto-server = executables config.haskellProject.applicationScope.hanmoto-server;
        hanmoto-gateway = executables config.haskellProject.applicationScope.hanmoto-server;
        hanmoto-migrate = executables config.haskellProject.applicationScope.hanmoto-migrations;
        # The integration outbox publisher; links librdkafka through hw-kafka-client.
        hanmoto-worker = executables config.haskellProject.applicationScope.hanmoto-workers;
        default = config.packages.hanmoto-server;
      } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        # One image for the three workloads in nagare/Config.hs. The API is the
        # default command. The gateway and the release hook name their executable.
        # Export an archive for `nagarectl app image-plan` with
        #   nix run .#dockerImage.copyTo -- docker-archive:hanmoto.tar:hanmoto:TAG
        dockerImage = inputs.nix2container.packages.${system}.nix2container.buildImage {
          name = "hanmoto";
          tag = "latest";
          copyToRoot = [
            (pkgs.buildEnv {
              name = "hanmoto-image-root";
              paths = [ config.packages.hanmoto-server config.packages.hanmoto-migrate pkgs.cacert ];
              pathsToLink = [ "/bin" "/etc" ];
            })
            imageTmp
          ];
          perms = [{ path = imageTmp; regex = "/tmp"; mode = "1777"; }];
          config = {
            Cmd = [ "/bin/hanmoto-server" ];
            ExposedPorts = { "8080/tcp" = { }; "8081/tcp" = { }; };
            Env = [
              "PATH=/bin"
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              # Uploads are spooled and the federated Google token is kept here.
              "TMPDIR=/tmp"
            ];
            User = "65532:65532";
          };
        };
      };
      apps = {
        hanmoto = { type = "app"; program = "${config.packages.hanmoto}/bin/hanmoto"; };
        hanmoto-gateway = { type = "app"; program = "${config.packages.hanmoto-gateway}/bin/hanmoto-gateway"; };
      };
    };
}
