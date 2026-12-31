{
  description = "blood-simple — Zero-bloat, fast, dead-simple static publishing in Blood";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      forAllSystems = f:
        nixpkgs.lib.genAttrs supportedSystems (system: f system nixpkgs.legacyPackages.${system});

      bloodVersion = "0.0.28";

      bloodAssets = {
        "x86_64-linux" = {
          file = "blood-${bloodVersion}-linux-x86_64.tar.gz";
          hash = "sha256-ZyL0jsBAcBdZXAU5aCB3EyOFYHcQ8WV+N2aISmSDNls=";
        };
        "aarch64-linux" = {
          file = "blood-${bloodVersion}-linux-arm64.tar.gz";
          hash = "sha256-ZXYQ82osCwQUimUfLxMI9Y7zBOEfKZGkt+CtIgfbG84=";
        };
        "aarch64-darwin" = {
          file = "blood-${bloodVersion}-macos-arm64.tar.gz";
          hash = "sha256-ZwN/SxPW6OrP2fMg2sKgL59v45MmO+0G0CuigdstnuE=";
        };
      };

      mkBlood = system: pkgs:
        let
          asset = bloodAssets.${system} or null;
        in
        if asset == null then
          null
        else
          pkgs.stdenv.mkDerivation {
            pname = "blood";
            version = bloodVersion;

            src = pkgs.fetchurl {
              url = "https://github.com/anomalyco/blood/releases/download/v${bloodVersion}/${asset.file}";
              hash = asset.hash;
            };

            dontUnpack = true;
            dontConfigure = true;
            dontBuild = true;
            dontStrip = true;

            nativeBuildInputs = [
              pkgs.makeWrapper
            ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
              pkgs.autoPatchelfHook
            ];

            buildInputs = pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
              pkgs.stdenv.cc.cc.lib
              pkgs.zlib
            ];

            installPhase = ''
              runHook preInstall
              mkdir -p "$out/libexec/blood" "$out/bin"
              tar -xzf "$src" -C "$out/libexec/blood"
              makeWrapper "$out/libexec/blood/blood" "$out/bin/blood" \
                --set-default BLOOD_STD_STORE "$out/libexec/blood/std-store"
              if [ -x "$out/libexec/blood/blood-dev" ]; then
                makeWrapper "$out/libexec/blood/blood-dev" "$out/bin/blood-dev" \
                  --set-default BLOOD_STD_STORE "$out/libexec/blood/std-store"
              fi
              runHook postInstall
            '';

            meta = {
              description = "Blood programming language compiler and toolchain";
              homepage = "https://github.com/anomalyco/blood";
              platforms = builtins.attrNames bloodAssets;
            };
          };

      mkBloodSimple = system: pkgs: blood:
        pkgs.clangStdenv.mkDerivation {
          pname = "blood-simple";
          version = "0.1.0";
          src = self;

          nativeBuildInputs = [
            blood
          ];

          buildPhase = ''
            runHook preBuild
            export HOME="$TMPDIR"
            export BLOOD_DB="$TMPDIR/blood-db"
            export BLOOD_CC="${pkgs.clangStdenv.cc}/bin/clang"
            export BLOOD_OFFLINE=1
            export BLOOD_CPU=generic
            mkdir -p build
            blood build blood_simple.main -o build/blood-simple --offline
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall
            mkdir -p "$out/bin"
            install -m 755 build/blood-simple "$out/bin/blood-simple"
            runHook postInstall
          '';

          meta = {
            description = "Zero-bloat, fast, dead-simple static publishing in Blood";
            platforms = builtins.attrNames bloodAssets;
            mainProgram = "blood-simple";
          };
        };

      mkChecks = system: pkgs: blood: bloodSimplePkg: {
        blood-simple-tests = pkgs.clangStdenv.mkDerivation {
          name = "blood-simple-tests-0.1.0";
          src = self;

          nativeBuildInputs = [
            blood
          ];

          buildPhase = ''
            export HOME="$TMPDIR"
            export BLOOD_DB="$TMPDIR/blood-db"
            export BLOOD_CC="${pkgs.clangStdenv.cc}/bin/clang"
            export BLOOD_OFFLINE=1
            export BLOOD_CPU=generic
            blood --version | grep -F "blood ${bloodVersion}"
            blood check
            blood lint
            blood lint --dead
            blood test pkg/core --engine vm
            blood test
            "${bloodSimplePkg}/bin/blood-simple" --version | grep -F "0.1.0"
            smoke_dir="$TMPDIR/smoke-site"
            "${bloodSimplePkg}/bin/blood-simple" init "$smoke_dir"
            "${bloodSimplePkg}/bin/blood-simple" new "Second Post" --root "$smoke_dir" --tags "blood,nix" --series "Intro"
            "${bloodSimplePkg}/bin/blood-simple" build --root "$smoke_dir" --output "$TMPDIR/out1"
            "${bloodSimplePkg}/bin/blood-simple" build --root "$smoke_dir" --output "$TMPDIR/out2"
            test -f "$TMPDIR/out1/index.html"
            test -f "$TMPDIR/out1/atom.xml"
            test -f "$TMPDIR/out1/rss.xml"
            test -f "$TMPDIR/out1/sitemap.xml"
            test -f "$TMPDIR/out1/tokens.css"
            test -f "$TMPDIR/out1/style.css"
            if grep -ri '<script' "$TMPDIR/out1" --include='*.html'; then
              echo "unexpected <script in build output" >&2
              exit 1
            fi
            if grep -ri 'style=' "$TMPDIR/out1" --include='*.html'; then
              echo "unexpected inline style= in build output" >&2
              exit 1
            fi
            diff -r "$TMPDIR/out1" "$TMPDIR/out2"
          '';

          installPhase = ''
            mkdir -p "$out"
            echo "ok" > "$out/result"
          '';
        };
      };
    in
    {
      packages = forAllSystems (system: pkgs:
        let
          blood = mkBlood system pkgs;
          bloodSimplePkg =
            if blood != null then
              mkBloodSimple system pkgs blood
            else
              null;
        in
        pkgs.lib.optionalAttrs (blood != null) {
          inherit blood;
        } // pkgs.lib.optionalAttrs (bloodSimplePkg != null) {
          blood-simple = bloodSimplePkg;
          default = bloodSimplePkg;
        }
      );

      checks = forAllSystems (system: pkgs:
        let
          blood = mkBlood system pkgs;
        in
        if blood != null then
          mkChecks system pkgs blood (mkBloodSimple system pkgs blood)
        else
          { }
      );

      devShells = forAllSystems (system: pkgs:
        let
          blood = mkBlood system pkgs;
        in
        {
          default = pkgs.mkShell.override { stdenv = pkgs.clangStdenv; } {
            nativeBuildInputs = [
              pkgs.git
            ] ++ pkgs.lib.optional (blood != null) blood;

            shellHook = ''
              export BLOOD_CC="${pkgs.clangStdenv.cc}/bin/clang"
              export BLOOD_OFFLINE=1
            '';
          };
        }
      );
    };
}
