{ self, ... }:
{
  # A session's file manager, not the machine's: imported by
  # session/wayland.nix, since GNOME has nautilus.
  flake.modules = {
    # Gated on sessionAnchors rather than one compositor, because `imports`
    # escapes a session's mkIf. See AGENTS.md.
    nixos.thunar =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        key = "den:nixos.thunar";
        imports = [ self.modules.nixos.desktop-options ];
        config = lib.mkIf (config.den.desktop.sessionAnchors != { }) {
          services.gvfs.enable = true; # Mount, trash, and other functionalities
          services.tumbler.enable = true; # Thumbnail support for images
          programs.thunar = {
            enable = true;
            plugins = with pkgs; [
              thunar-media-tags-plugin
              # thunar-archive-plugin only scans its own compile-time libexec path.
              (thunar-archive-plugin.overrideAttrs (old: {
                postInstall = (old.postInstall or "") + ''
                  ln -s ${xarchiver}/libexec/thunar-archive-plugin/xarchiver.tap \
                    $out/libexec/thunar-archive-plugin/xarchiver.tap
                '';
              }))
              thunar-volman
            ];
          };
        };
      };

    # One `<desktop>-mimeapps.list` per bare session, which XDG reads ahead of
    # the shared list -- so folders open in thunar under Sway and nautilus under
    # GNOME out of one home. See AGENTS.md.
    homeManager.thunar =
      { config, lib, ... }:
      let
        archiveDefaults = builtins.listToAttrs (
          map
            (m: {
              name = m;
              value = "xarchiver.desktop";
            })
            [
              "application/zip"
              "application/x-tar"
              "application/gzip"
              "application/x-bzip2"
              "application/x-xz"
              "application/zstd"
              "application/x-compressed-tar"
              "application/x-bzip-compressed-tar"
              "application/x-xz-compressed-tar"
              "application/x-zstd-compressed-tar"
              "application/x-7z-compressed"
              "application/vnd.rar"
            ]
        );
      in
      {
        key = "den:homeManager.thunar";
        imports = [ self.modules.homeManager.session-options ];

        xdg.configFile =
          lib.mapAttrs' (
            desktop: _:
            lib.nameValuePair "${desktop}-mimeapps.list" {
              text = lib.generators.toINI { } {
                "Default Applications" = archiveDefaults // {
                  "inode/directory" = "thunar.desktop";
                  "x-scheme-handler/file" = "thunar.desktop";
                };
              };
            }
          ) config.den.session.anchors
          // {
            "Thunar/uca.xml".text = ''
              <?xml version="1.0" encoding="UTF-8"?>
              <actions>
                <action>
                  <icon>utilities-terminal</icon>
                  <name>Open Terminal Here</name>
                  <unique-id>1369297223744670-1</unique-id>
                  <command>xdg-terminal-exec --dir=%f</command>
                  <description>Open terminal in the current directory</description>
                  <patterns>*</patterns>
                  <startup-notify/>
                  <directories/>
                </action>
              </actions>
            '';
          };
      };
  };
}
