{
  perSystem =
    { pkgs, ... }:
    {
      devShells.default = pkgs.mkShell {
        NIX_CONFIG = "extra-experimental-features = nix-command flakes ca-derivations pipe-operators";
        packages = with pkgs; [
          git
          home-manager
          nix

          sops
          age
        ];
        shellHook = ''
          age_key_file="''${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/keys.txt"
          if [ -r "$age_key_file" ]; then
            export SOPS_AGE_KEY_FILE="$age_key_file"
          else
            echo "shell.nix: no age key at $age_key_file, sops cannot decrypt" >&2
          fi
          unset age_key_file
        '';
      };
    };
}
