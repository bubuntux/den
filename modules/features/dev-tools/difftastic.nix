{
  flake.modules.homeManager.difftastic = {
    key = "den:homeManager.difftastic";
    programs.difftastic = {
      enable = true;

      # Wire difftastic into git: `mode = "both"` sets `diff.external` (for
      # `git diff`/`git show`/`git log -p`) and configures `git difftool`. Use
      # `git diff --no-ext-diff` for plain unified output.
      git = {
        enable = true;
        mode = "both";
      };
    };
  };
}
