{ pkgs, user, ... }:

# Agent factory: Proxmox VM 270 on the Agents VLAN (70), provisioned by OpenTofu
# in the homelab repo and installed with nixos-anywhere. ADR-0019 in the private
# docs makes it an untrusted zone: it reaches the Internet and nothing else in
# the lab, holds no lab credential, and is not an operator station.
#
# Nothing runs Claude on this host. Two unprivileged users each run their own
# rootless Podman: `agents` (per-task dev containers, driven by herdr from the
# Mac) and `hermes` (Hermes Agent, one long-lived container, reached from
# Telegram). Neither sees the other's containers, and there is no docker group
# to make either of them root. Hermes reaches the agents through one SSH key,
# forced to factory-remote.
let
  # The Mac. No account has a password, so these keys are the only way in.
  authorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILuL65N5OYZw+yJcghWu7aIsocUjcNuYbedgDsUZu3eI gauthier"
  ];

  # The phone (Termius), to launch tasks away from the Mac. `agents` only: it
  # reaches the task secrets, never root or the admin account.
  phoneKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFj2+d3Gu3X+coxzkM/x693A3liH3F+8DZCza+78WJhr termius";

  # Hermes, from its container, on `agents` too, but forced to factory-remote:
  # start, list, screen and clean a task, nothing else, and `restrict` takes
  # away the pty and every forwarding. Its private half is in
  # ~hermes/.config/hermes/secrets.
  hermesKey = ''restrict,command="${factoryRemote}/bin/factory-remote" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEQHTOX8QXneJxJzMOBMwhJ1q3zXSDHb4+DHIpeds/XJ hermes@factory'';

  # linger keeps the user's systemd instance, and with it the containers, alive
  # when no session is open: rootless Podman stops them otherwise.
  containerUser = description: extraKeys: {
    isNormalUser = true;
    inherit description;
    linger = true;
    autoSubUidGidRange = true;
    openssh.authorizedKeys.keys = authorizedKeys ++ extraKeys;
  };

  # The launcher, `factory <owner/repo> <issue>`, run by `agents` from a herdr
  # pane. writeShellApplication runs shellcheck on it at build time.
  factoryLauncher = pkgs.writeShellApplication {
    name = "factory";
    runtimeInputs = with pkgs; [ coreutils git gh jq procps podman devcontainer herdr ];
    text = builtins.readFile ../../factory/bin/factory;
  };

  # What Hermes's key runs on `agents`: a started task opens in its own herdr
  # workspace (tmux when no herdr server runs).
  factoryRemote = pkgs.writeShellApplication {
    name = "factory-remote";
    runtimeInputs = with pkgs; [ coreutils gnused jq podman tmux herdr factoryLauncher ];
    text = builtins.readFile ../../factory/bin/factory-remote;
  };
in
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  system.stateVersion = "26.11";

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.availableKernelModules = [ "virtio_pci" "virtio_blk" "virtio_scsi" "ahci" "sd_mod" "sr_mod" ];

  services.qemuGuest.enable = true;
  zramSwap.enable = true;

  time.timeZone = "Europe/Paris";
  i18n.defaultLocale = "en_US.UTF-8";
  console.keyMap = "fr";

  # NixOS never reads the cloud-init drive Proxmox attaches, so this address has
  # to stay in step with the OpenTofu catalogue. Matched on `en*` because the
  # interface name depends on the emulated bus.
  networking.hostName = "factory";
  networking.useDHCP = false;
  networking.useNetworkd = true;
  networking.nameservers = [ "10.10.70.1" ];

  systemd.network.networks."10-lan" = {
    matchConfig.Name = "en*";
    address = [ "10.10.70.10/24" ];
    routes = [ { Gateway = "10.10.70.1"; } ];
    linkConfig.RequiredForOnline = "routable";
  };

  # No Tailscale client on purpose: on the tailnet this machine would see the
  # Mac and the phone. The Mac reaches it through the route OPNsense announces.
  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 ];
  };

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # nixos-anywhere and `nixos-rebuild --target-host` both need root; with
      # password auth off this means "key only".
      PermitRootLogin = "prohibit-password";
    };
  };

  users.mutableUsers = false;
  users.users.root.openssh.authorizedKeys.keys = authorizedKeys;

  # The admin account: rebuilds and maintenance, no containers of its own.
  users.users.${user} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = authorizedKeys;
  };
  users.users.agents = containerUser "Coding agents, one dev container per task" [ phoneKey hermesKey ];
  users.users.hermes = containerUser "Hermes Agent, one long-lived container, Telegram" [ ];

  programs.zsh.enable = true;

  # There is no password to type, so sudo must not ask for one.
  security.sudo.wheelNeedsPassword = false;

  # Rootless Podman. dockerCompat gives the devcontainer CLI the `docker` it
  # looks for: a wrapper around podman, not a daemon, and no group behind it.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  # The task image's build context and the dev container template, straight
  # from this repository: the machine never clones the dotfiles. The `agents`
  # user builds the image from here (see factory/image/Containerfile).
  environment.etc."factory/image".source = pkgs.runCommand "factory-image-context" { } ''
    mkdir -p $out
    cp ${../../factory/image/Containerfile} $out/Containerfile
    cp ${../../factory/image/claude-task} $out/claude-task
    cp ${../../factory/image/settings.json} $out/settings.json
    cp ${../../configs/claude/CLAUDE.md} $out/CLAUDE.md
  '';
  environment.etc."factory/devcontainer.json".source = ../../factory/devcontainer.json;
  environment.etc."factory/hermes".source = ../../factory/hermes;

  # Hermes's container, kept up by a user service of the `hermes` user only
  # (linger starts it at boot). Its state is the `hermes-data` volume; its
  # secrets come read-only from ~hermes/.config/hermes/secrets, and it does not
  # start before the Telegram bot token is there. No port is published: the
  # gateway polls Telegram. Its output reaches the journal through the attached
  # podman, under this unit; the journald driver logged every line a second
  # time, and passthrough files it under the container's scope instead.
  systemd.user.services.hermes = {
    description = "Hermes Agent container";
    unitConfig = {
      ConditionUser = "hermes";
      ConditionPathExists = "%h/.config/hermes/secrets/telegram-bot-token";
    };
    wantedBy = [ "default.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.podman "/run/wrappers" ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = 30;
      ExecStartPre = "${pkgs.bash}/bin/bash -c 'podman image exists localhost/hermes:latest || podman build -t localhost/hermes:latest /etc/factory/hermes'";
      ExecStart = "${pkgs.podman}/bin/podman run --rm --replace --name hermes --log-driver=none -v hermes-data:/opt/data -v %h/.config/hermes/secrets:/run/secrets/hermes:ro localhost/hermes:latest";
      ExecStop = "${pkgs.podman}/bin/podman stop -t 30 hermes";
      TimeoutStartSec = 900;
    };
  };

  nix.settings.trusted-users = [ "root" user ]; # the box builds its own closures

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;

  environment.systemPackages = with pkgs; [
    vim
    git
    gh
    jq
    tmux
    herdr # the Mac's herdr drives panes here over SSH
    devcontainer # @devcontainers/cli, run against rootless Podman
    factoryLauncher
  ];
}
