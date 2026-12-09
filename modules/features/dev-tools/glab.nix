{ ... }:
{
  flake.modules.homeManager.glab =
    { pkgs, lib, ... }:
    let
      skillNames = [
        "glab"
        "glab-stack"
      ];

      skillsDir = pkgs.runCommand "glab-skills" { } ''
        # glab fails to start when ~/.config/glab-cli is not writable
        export XDG_CONFIG_HOME="$TMPDIR/config"
        mkdir -p "$out"
        ${lib.concatMapStringsSep "\n" (
          name: "${lib.getExe pkgs.glab} skills install ${lib.escapeShellArg name} --path \"$out\""
        ) skillNames}
      '';
    in
    {
      key = "den:homeManager.glab";
      home.packages = [ pkgs.glab ];

      programs.claude-code.skills = lib.genAttrs skillNames (name: "${skillsDir}/${name}");
    };
}
