{ pkgs, ... }:
{
  # Opens links in the Windows default browser: xdg-open detects WSL and hands
  # URLs to Windows itself, so no wslu/wsl-open or $BROWSER is needed.
  home.packages = [ pkgs.xdg-utils ];

  # Silence warning from old state version
  xdg.userDirs.setSessionVariables = true;
}
