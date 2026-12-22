{
  description = "Capstone study application";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/ff8c1669a92f2e940794464130164ea73ed8c9a6";
  inputs.bun2nix.url = "github:nix-community/bun2nix/0f2a1f0b6f42cebe3b149bf62d38754c5e0e9729";
  inputs.bun2nix.inputs.nixpkgs.follows = "nixpkgs";

  outputs =
    { nixpkgs, bun2nix, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      b2n = bun2nix.packages.x86_64-linux.default;
      inherit (pkgs) lib bun;
      inherit (builtins.fromJSON (builtins.readFile ./artifact/package.json)) version;
      # Standalone reads prerender-manifest.json relative to server.js. Only
      # that manifest needs private storage; systemd owns the runtime directory.
      prepareStandalone = ''
        set -eu
        runtime=$(${pkgs.coreutils}/bin/mktemp -d "''${RUNTIME_DIRECTORY:-''${TMPDIR:-/tmp}}/capstone.XXXXXXXX")
        ${pkgs.coreutils}/bin/mkdir "$runtime/.next"
        ${pkgs.coreutils}/bin/ln -s "$PWD"/{node_modules,package.json,public} "$runtime/"
        ${pkgs.coreutils}/bin/ln -s "$PWD"/.next/* "$runtime/.next/"
        ${pkgs.coreutils}/bin/cp server.js "$runtime/"
        distDir="$runtime/.next" ${bun}/bin/bun --no-install --no-env-file -e '
          const { generatePreviewKeys } = require("next/dist/build/preview-key-utils");
          const { distDir } = process.env;
          const manifest = require("./prerender.json");
          manifest.preview = await generatePreviewKeys({ distDir, isBuild: false });
          await Bun.write(distDir + "/prerender-manifest.json", JSON.stringify(manifest));
        '
      '';
    in
    {
      formatter.x86_64-linux = pkgs.nixfmt-tree;
      packages.x86_64-linux.bun2nix = b2n;

      packages.x86_64-linux.default = pkgs.stdenvNoCC.mkDerivation {
        pname = "capstone";
        inherit version;
        src = lib.fileset.toSource {
          root = ./artifact;
          fileset = lib.fileset.unions [
            ./artifact/app
            ./artifact/bun.lock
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
          b2n.hook
          pkgs.jq
          pkgs.makeWrapper
        ];
        bunDeps = b2n.fetchBunDeps { bunNix = ./artifact/bun.nix; };
        dontRunLifecycleScripts = true;
        bunInstallFlags = [
          "--offline"
          "--frozen-lockfile"
          "--backend=copyfile"
        ];
        NEXT_TELEMETRY_DISABLED = "1";
        RAYON_NUM_THREADS = "2";

        postPatch = ''
          substituteInPlace next.config.mjs --replace-fail 'const nextConfig = {}' \
            'const nextConfig = { output: "standalone", generateBuildId: () => process.env.NEXT_BUILD_ID, experimental: { cpus: 2 } }'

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
          # Next imports the database module during route discovery, without querying it.
          NEXT_BUILD_ID=$(basename "$out") DATABASE_URL=postgresql:///capstone bun --bun run build
          bun build ./scripts/migrate.ts --target=bun --outfile=migrate.mjs
          runHook postBuild
        '';

        installPhase = ''
          runHook preInstall
          app="$out/share/capstone"
          mkdir -p "$out/bin" "$app"
          cp -r .next/standalone/. "$app"
          cp -r .next/static "$app/.next/"
          cp -r public drizzle migrate.mjs "$app/"
          # Keep the random build secrets out of the store. Fail closed if
          # this application starts using Server Actions.
          manifest="$app/.next/prerender-manifest.json"
          jq 'del(.preview)' "$manifest" > "$app/prerender.json"
          rm "$manifest"
          refs="$app/.next/server/server-reference-manifest"
          jq -e 'if .node == {} and .edge == {} then del(.encryptionKey)
            else error("Configure Server Action encryption before packaging actions") end' \
            "$refs.json" > refs.json
          mv refs.json "$refs.json"
          jq -r '"self.__RSC_SERVER_MANIFEST=" + (tojson | tojson)' "$refs.json" > "$refs.js"
          makeWrapper ${bun}/bin/bun "$out/bin/capstone" \
            --set HOSTNAME 127.0.0.1 --set-default PORT 3000 --set NEXT_TELEMETRY_DISABLED 1 \
            --chdir "$app" --run ${lib.escapeShellArg prepareStandalone} \
            --add-flags '--no-env-file --no-install "$runtime/server.js"'
          makeWrapper ${bun}/bin/bun "$out/bin/capstone-migrate" \
            --chdir "$app" --add-flags "--no-env-file --no-install $app/migrate.mjs"
          runHook postInstall
        '';
        meta.mainProgram = "capstone";
      };
    };
}
