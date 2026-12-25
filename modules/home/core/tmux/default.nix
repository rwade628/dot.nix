{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Continuum drops its lock as soon as it backgrounds the save, so two status
  # refreshes (e.g. two attached clients) can save concurrently. Two saves in
  # the same second share a filename: the second sees it identical to `last`
  # and deletes it, leaving `last` dangling and restore with nothing to load.
  # Hold a lock for the whole save, plus a second so a follow-up gets a new
  # timestamp.
  resurrectSaveLocked = pkgs.writeShellScript "tmux-resurrect-save-locked" ''
    exec 9>"''${TMPDIR:-/tmp}/tmux-resurrect-save-$UID.lock"
    ${pkgs.flock}/bin/flock -n 9 || exit 0
    ${pkgs.tmuxPlugins.resurrect}/share/tmux-plugins/resurrect/scripts/save.sh "$@"
    sleep 1
  '';
in
{
  programs.tmux = {
    enable = true;
    # shell = "${pkgs.bash}/bin/bash";
    shortcut = "a";
    # aggressiveResize = true; -- Disabled to be iTerm-friendly
    baseIndex = 1;
    # Disabled: resurrect handles session creation during restore.
    # newSession = true;
    # Stop tmux+escape craziness.
    escapeTime = 0;
    # Force tmux to use /tmp for sockets (WSL2 compat)
    secureSocket = false;
    mouse = true;
    clock24 = true;
    historyLimit = 50000;

    plugins = with pkgs.tmuxPlugins; [
      better-mouse-mode
      cpu
      sensible
      vim-tmux-navigator
      {
        plugin = resurrect;
        extraConfig = ''
          set -g @resurrect-strategy-nvim 'session'
          set -g @resurrect-capture-pane-contents 'on'
          set -g @resurrect-dir "$HOME/.tmux/resurrect/"
          # post-save-layout gets the new save file appended as an argument, so
          # this edits it before resurrect's dedup check. (Running sed -i on
          # `last` replaced the symlink with a regular file on every save.)
          set -g @resurrect-hook-post-save-layout "sed -i 's| --cmd .*-vim-pack-dir||g; s|/etc/profiles/per-user/$USER/bin/||g; s|/nix/store/.*/bin/||g'"
        '';
      }
    ];

    extraConfig = ''
      # https://old.reddit.com/r/tmux/comments/mesrci/tmux_2_doesnt_seem_to_use_256_colors/
      set -g default-terminal "tmux-256color"
      set-option -sa terminal-overrides ",xterm-256color:RGB"
      set -ga terminal-overrides ",*256col*:Tc"
      set -ga terminal-overrides '*:Ss=\E[%p1%d q:Se=\E[ q'
      set-environment -g COLORTERM "truecolor"
      # tmux >=3.2 negotiates truecolor via terminal-features, not the
      # legacy terminal-overrides Tc/RGB trick above; without this, WSL +
      # Windows Terminal falls back to 256-color quantization (catppuccin's
      # dark hexes then round to near-black).
      set -ga terminal-features ",xterm-256color:RGB"
      # Pass clickable links (OSC 8) through to the outer terminal; tmux
      # drops them unless the terminal is declared to support them.
      set -ga terminal-features ",xterm*:hyperlinks"

      # VIM like resize
      bind -r C-k resize-pane -U
      bind -r C-j resize-pane -D
      bind -r C-h resize-pane -L
      bind -r C-l resize-pane -R

      # Sets pane to fullscreen
      bind -r m resize-pane -Z

      # Enable vi keys.
      setw -g mode-keys vi

      # Escape turns on copy mode
      bind Escape copy-mode

      # v in copy mode starts making selection
      bind-key -T copy-mode-vi v send -X begin-selection
      bind-key -T copy-mode-vi y send -X copy-selection

      # make Prefix P paste the buffer.
      bind P paste-buffer

      # easy-to-remember split pane commands
      bind | split-window -h -c "#{pane_current_path}"
      bind - split-window -v -c "#{pane_current_path}"
      bind c new-window -c "#{pane_current_path}"

      ### Style

      # Configure Catppuccin
      set -g @catppuccin_flavor "mocha"
      set -g @catppuccin_status_background "none"
      set -g @catppuccin_window_status_style "none"
      set -g @catppuccin_pane_status_enabled "off"
      set -g @catppuccin_pane_border_status "off"

      # Configure Online
      set -g @online_icon "ok"
      set -g @offline_icon "nok"

      # status left look and feel
      set -g status-left-length 100
      set -g status-left ""
      set -ga status-left "#{?client_prefix,#{#[bg=#{@thm_red},fg=#{@thm_bg},bold]  #S },#{?#{==:#{pane_mode},copy-mode},#{#[bg=#{@thm_yellow},fg=#{@thm_bg},bold]  #S },#{#[bg=#{@thm_bg},fg=#{@thm_green}]  #S }}}"
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_overlay_0},none]│"
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_maroon}]  #{pane_current_command} "
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_overlay_0},none]│"
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_blue}]  #{=/-32/...:#{s|$USER|~|:#{b:pane_current_path}}} "
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_overlay_0},none]#{?window_zoomed_flag,│,}"
      set -ga status-left "#[bg=#{@thm_bg},fg=#{@thm_yellow}]#{?window_zoomed_flag,  zoom ,}"

      # status right look and feel
      set -g status-right-length 100
      set -g status-right ""
      set -ga status-right "#{?#{e|>=:80,#{cpu_percentage}},#{#[bg=#{@thm_red},fg=#{@thm_bg}]},#{#[bg=#{@thm_bg},fg=#{@thm_pink}]}}   #{cpu_percentage} "
      set -ga status-right "#[bg=#{@thm_bg},fg=#{@thm_overlay_0}, none]│"
      set -ga status-right "#[bg=#{@thm_bg},fg=#{@thm_overlay_0}, none]│"
      set -ga status-right "#[bg=#{@thm_bg},fg=#{@thm_blue}] 󰭦 %Y-%m-%d 󰅐 %H:%M "

      # Configure Tmux
      set -g status-position top
      set -g status-style "bg=#{@thm_bg}"
      set -g status-justify "absolute-centre"

      # pane border look and feel
      setw -g pane-border-status top
      setw -g pane-border-format ""
      setw -g pane-active-border-style "bg=#{@thm_bg},fg=#{@thm_overlay_0}"
      setw -g pane-border-style "bg=#{@thm_bg},fg=#{@thm_surface_0}"
      setw -g pane-border-lines single

      # window look and feel
      set -wg automatic-rename on
      set -g automatic-rename-format "Window"

      set -g window-status-format " #I#{?#{!=:#{window_name},Window},: #W,} "
      set -g window-status-style "bg=#{@thm_bg},fg=#{@thm_rosewater}"
      set -g window-status-last-style "bg=#{@thm_bg},fg=#{@thm_peach}"
      set -g window-status-activity-style "bg=#{@thm_red},fg=#{@thm_bg}"
      set -g window-status-bell-style "bg=#{@thm_red},fg=#{@thm_bg},bold"
      set -gF window-status-separator "#[bg=#{@thm_bg},fg=#{@thm_overlay_0}]│"

      set -g window-status-current-format " #I#{?#{!=:#{window_name},Window},: #W,} "
      set -g window-status-current-style "bg=#{@thm_peach},fg=#{@thm_bg},bold"

      # Must add this per https://nixos.wiki/wiki/Tmux
      run-shell ${pkgs.tmuxPlugins.cpu}/share/tmux-plugins/cpu/cpu.tmux

      # Continuum autosaves by prepending a #(continuum_save.sh) call to
      # status-right when it loads. home-manager emits plugin run-shells
      # before extraConfig, so loaded as a regular plugin the status-right
      # rewrite above erases the hook and nothing ever autosaves. Load it
      # last (and only once: each load also kicks off an auto-restore).
      set -g @continuum-restore 'on'
      set -g @resurrect-save-script-path '${resurrectSaveLocked}'
      set -g @continuum-save-interval '5'
      run-shell ${pkgs.tmuxPlugins.continuum.rtp}
    '';
  };
}
