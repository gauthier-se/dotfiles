{ pkgs, user, ... }:

{
  # Nix itself is managed by the Determinate installer, not by nix-darwin.
  nix.enable = false;

  system.stateVersion = 6;
  system.primaryUser = user;
  nixpkgs.hostPlatform = "aarch64-darwin";

  users.users.${user}.home = "/Users/${user}";

  # Adds Nix paths to zsh's PATH
  programs.zsh.enable = true;

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    nerd-fonts.symbols-only
  ];

  # JankyBorders is started by aerospace (after-startup-command): the launchd
  # service kept dying with EX_CONFIG on this machine.

  system.defaults = {
    CustomUserPreferences = {
      # Raycast on Cmd+Space (49 = space keycode)
      "com.raycast.macos".raycastGlobalHotkey = "Command-49";
      # Disable Spotlight's Cmd+Space (symbolic hotkey 64) so Raycast owns it
      "com.apple.symbolichotkeys".AppleSymbolicHotKeys."64".enabled = false;
    };
    dock = {
      # Effectively disable the Dock: auto-hide with a huge reveal delay
      autohide = true;
      autohide-delay = 1000.0;
      autohide-time-modifier = 0.0;
      show-recents = false;
      persistent-apps = [ ];
    };
    finder = {
      AppleShowAllExtensions = true;
      AppleShowAllFiles = true; # show hidden files (dotfiles)
      ShowPathbar = true;
      FXPreferredViewStyle = "Nlsv";
      CreateDesktop = false; # no icons/folders on the desktop
    };
    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticCapitalizationEnabled = false;
    };
  };

  # Apply the wallpaper from the repo on every rebuild, keep the machine from
  # sleeping (same as the "prevent automatic sleeping" toggle, via pmset) and
  # never start the screen saver when idle (per-host pref, so not settable
  # through system.defaults).
  system.activationScripts.postActivation.text = ''
    sudo -u ${user} /usr/bin/osascript -e 'tell application "System Events" to tell every desktop to set picture to "/Users/${user}/dotfiles/wallpapers/wallpaper.jpg"' || true
    /usr/bin/pmset -a sleep 0 displaysleep 0 disksleep 0
    sudo -u ${user} /usr/bin/defaults -currentHost write com.apple.screensaver idleTime -int 0
  '';

  homebrew = {
    enable = true;
    onActivation = {
      autoUpdate = false;
      # Fresh install: brew only ever contains what is declared here.
      cleanup = "zap";
    };
    taps = [
      "nikitabobko/tap"
      {
        name = "OpenEmu-Silicon/OpenEmu-Silicon";
        clone_target = "https://github.com/OpenEmu-Silicon/OpenEmu-Silicon";
      }
    ];
    brews = [ "mas" ];
    casks = [
      # Desktop
      "nikitabobko/tap/aerospace"
      "raycast"
      "superwhisper" # dictation, toggled with Option+S
      # Apps
      "brave-browser"
      "firefox"
      "obsidian"
      "orbstack"
      "discord"
      "telegram" # Hermes, on the agent factory, answers here
      "tailscale-app"
      "claude"
      "figma"
      "linear"
      "protonvpn"
      "proton-mail"
      "proton-drive"
      "proton-pass"
      "bruno"
      "termius"
      "vlc"
      "logi-options+" # Logitech keyboard & mouse (Logi Options+)
      "microsoft-teams"
      "microsoft-word"
      # "microsoft-excel" "microsoft-powerpoint" "microsoft-outlook"
      # Gaming & music
      "OpenEmu-Silicon/OpenEmu-Silicon/openemu-silicon" # native Apple Silicon fork, same library as OpenEmu
      "dolphin"
      "steam"
      "native-access" # installs Guitar Rig 7 and other NI products
    ];
    # Mac App Store (needs to be signed in)
    masApps = { };
  };
}
