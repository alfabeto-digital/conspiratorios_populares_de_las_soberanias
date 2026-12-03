{ lib, ... }: {
  # Constructor genérico de sitios Hugo del dominio. Factoriza el esqueleto común
  # (copiar el sitio, montar temas, `hugo --minify`) y deja un hook `preBuild` para
  # lo específico de cada sitio (contenido, preprocesado, vendorizado de JS, fuentes).
  # Lo consumen website/info.nix y website/main.nix vía `self.lib.buildHugoSite`.
  #
  #   buildHugoSite pkgs {
  #     name    = "info";                      # carpeta en sites/<name>
  #     src     = "${self}/sites/info";        # fuente del sitio (config + layouts + assets)
  #     baseURL = "https://info.${domain}/";
  #     themes  = [ { name = "hextra"; path = inputs.hextra; } ];  # se enlazan en themes/<name>
  #     nativeBuildInputs = [ pkgs.perl pkgs.python3 ];
  #     preBuild = ''…pasos a medida sobre ./work…'';
  #   }  -> derivación con el sitio construido en $out
  flake.lib.buildHugoSite = pkgs:
    { name
    , src
    , baseURL
    , themes ? [ ]
    , nativeBuildInputs ? [ ]
    , preBuild ? ""
    , postBuild ? ""
    }:
    pkgs.stdenv.mkDerivation {
      pname = "site-${name}";
      version = "1.0.0";
      dontUnpack = true;
      nativeBuildInputs = [ pkgs.hugo ] ++ nativeBuildInputs;

      buildPhase = ''
        export HOME=$TMPDIR
        mkdir -p work/content work/themes

        # Config + layouts + assets del sitio.
        cp -r --no-preserve=mode ${src}/. work/

        # Temas (Hextra, tema base compartido, …) enlazados en work/themes/<name>.
        ${lib.concatMapStringsSep "\n" (t: ''ln -s ${t.path} work/themes/${t.name}'') themes}

        # Pasos específicos del sitio (contenido, gen_structure, vendorizado, fuentes…).
        ${preBuild}

        cd work
        hugo --minify --baseURL "${baseURL}" --destination public

        # Ajustes sobre el sitio ya construido (p. ej. publicar un índice estable).
        ${postBuild}
      '';

      installPhase = ''
        mkdir -p $out
        cp -r public/. $out/
      '';
    };
}
