{
  description = "Capstone study application";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/ff8c1669a92f2e940794464130164ea73ed8c9a6";

  outputs =
    { nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      inherit (pkgs) lib bun nodejs_24;
      inherit (builtins.fromJSON (builtins.readFile ./artifact/package.json)) version;

      dependencies = pkgs.stdenvNoCC.mkDerivation {
        pname = "capstone-dependencies";
        inherit version;
        src = lib.fileset.toSource {
          root = ./artifact;
          fileset = lib.fileset.unions [
            ./artifact/package.json
            ./artifact/bun.lock
          ];
        };
        nativeBuildInputs = [ bun ];
        SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        outputHashMode = "recursive";
        outputHash = "sha256-/wXlDBwaNUyiKHfCZKIKV19O1EY99zfpHjt3Jg5Hz5o=";
        dontFixup = true;
        installPhase = ''
          runHook preInstall
          export HOME="$TMPDIR"
          bun install --frozen-lockfile --ignore-scripts --no-progress
          mv node_modules "$out"
          runHook postInstall
        '';
      };
    in
    {
      formatter.x86_64-linux = pkgs.nixfmt-tree;

      packages.x86_64-linux.default = pkgs.stdenvNoCC.mkDerivation {
        pname = "capstone";
        inherit version;
        src = lib.fileset.toSource {
          root = ./artifact;
          fileset = lib.fileset.unions [
            ./artifact/app
            ./artifact/components
            ./artifact/drizzle
            ./artifact/hooks
            ./artifact/lib
            ./artifact/next.config.mjs
            ./artifact/package.json
            ./artifact/postcss.config.mjs
            ./artifact/public
            ./artifact/scripts/migrate.ts
            ./artifact/tsconfig.json
          ];
        };
        nativeBuildInputs = [
          bun
          nodejs_24
          pkgs.makeWrapper
        ];
        NEXT_TELEMETRY_DISABLED = "1";
        RAYON_NUM_THREADS = "2";

        postPatch = ''
          substituteInPlace next.config.mjs --replace-fail 'const nextConfig = {}' \
            'const nextConfig = { output: "standalone", experimental: { cpus: 2 } }'

          # Use the same variable faces without contacting Google during next build.
          cp '${pkgs.geist-font}/share/fonts/truetype/Geist[wght].ttf' app/Geist.ttf
          cp '${pkgs.geist-font}/share/fonts/truetype/GeistMono[wght].ttf' app/GeistMono.ttf
          substituteInPlace app/layout.tsx \
            --replace-fail 'import { Geist, Geist_Mono } from "next/font/google"' 'import localFont from "next/font/local"' \
            --replace-fail "Geist({subsets:['latin']," 'localFont({src:"./Geist.ttf",weight:"100 900",' \
            --replace-fail 'Geist_Mono({' 'localFont({' \
            --replace-fail 'subsets: ["latin"],' 'src: "./GeistMono.ttf", weight: "100 900",'
        '';

        buildPhase = ''
          runHook preBuild
          export HOME="$TMPDIR"
          cp -r ${dependencies} node_modules
          patchShebangs node_modules/next/dist/bin/next
          # Next imports the database module during route discovery, without querying it.
          DATABASE_URL=postgresql:///capstone bun run build
          bun build ./scripts/migrate.ts --target=node --outfile=migrate.mjs
          runHook postBuild
        '';

        installPhase = ''
          runHook preInstall
          app="$out/share/capstone"
          mkdir -p "$out/bin" "$app"
          cp -r .next/standalone/. "$app"
          cp -r .next/static "$app/.next/"
          cp -r public drizzle migrate.mjs "$app/"
          makeWrapper ${nodejs_24}/bin/node "$out/bin/capstone" \
            --set HOSTNAME 127.0.0.1 --set-default PORT 3000 --set NEXT_TELEMETRY_DISABLED 1 \
            --add-flags "$app/server.js"
          makeWrapper ${nodejs_24}/bin/node "$out/bin/capstone-migrate" \
            --chdir "$app" --add-flags "$app/migrate.mjs"
          runHook postInstall
        '';
        meta.mainProgram = "capstone";
      };
    };
}
