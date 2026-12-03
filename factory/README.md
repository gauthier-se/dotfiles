# factory

What runs on the agent factory, homelab VM 270 (NixOS, `nix/nixos/factory.nix`):
coding agents that each take one GitHub issue in a throwaway container and end
with a pull request, driven from the Mac with herdr, and Hermes Agent, which
starts and follows them from Telegram.

The VM sits on an untrusted VLAN that reaches the internet and nothing else in
the lab, and holds no lab credential. Two Unix users keep the two uses apart,
each with its own rootless Podman: `agents` runs unreviewed code, `hermes` runs
Hermes, which reaches `agents` through one SSH key forced to `factory-remote`.

```mermaid
flowchart LR
    H[herdr on the Mac] -->|SSH, agents@| F[factory launcher]
    F --> C[per-task dev container<br/>Claude Code, auto mode]
    C -->|pull request| GH[(GitHub)]
    C -. state words .-> R[relay] -. report-agent .-> H
    T[Telegram] <-->|polling| HM[Hermes container<br/>Claude Pro via the CLI]
    HM -->|SSH, agents@, forced command| FR[factory-remote] --> X[herdr workspace] --> F
```

NixOS ships this directory to `/etc/factory` (the VM never clones the
dotfiles), and installs the two host commands with `writeShellApplication`,
which runs shellcheck at build time.

## Files

| Path | What it is |
|------|------------|
| `bin/factory` | The launcher: `factory <owner/repo> <issue> [--force] [--sans-permissions]`, `factory list`, `factory clean` |
| `devcontainer.json` | The dev container every task uses, passed with `--config` |
| `image/Containerfile` | Task image `localhost/factory-agent`: gh, Python, .NET SDK, Go, Node, pnpm, golangci-lint, Claude Code pinned, Matt Pocock's skills, global rules |
| `image/settings.json` | Claude settings baked into it: Opus pinned, herdr state hooks, no attribution, concise style |
| `image/claude-task` | Starts Claude with the task's credentials, read from a read-only mount |
| `bin/factory-remote` | Forced command of Hermes's key on `agents`: `start <owner/repo> <issue>`, `list`, `screen <task>`, `stop <task>` (clone kept), `clean <task>`, nothing else. A start opens a herdr workspace named after the task (tmux when no herdr server runs) |
| `hermes/Containerfile` | Hermes image `localhost/hermes`: the official image, pinned, plus Claude Code for the DirectSDK plugin and gh |
| `hermes/03-factory` | Runs at each start: secrets to the gateway's environment, the SSH key, `SOUL.md`, the plugin, `settings` |
| `hermes/settings` | The settings this deployment depends on (model, approvals, toolsets, DM policy), re-applied at each start |
| `hermes/SOUL.md` | Hermes's persona: French, the four `factory` calls, its limits |
| `hermes/factory` | `factory` inside the container: one SSH call to `factory-remote` |

## How a task runs

1. The launcher reads the issue with that repository's PAT and refuses it
   without the `agent-ready` or `ready-for-agent` label (`--force` skips the
   check).
2. It clones the repository, gives the task its own secrets directory (the
   Claude token and that one repository's PAT, nothing else), and starts the
   dev container.
3. It relays the container's state hooks to herdr for the current pane: the
   container never gets the herdr socket, which drives every pane.
4. Claude runs `/mattpocock-skills:implement` on the issue in auto mode, then
   opens the PR. The branch name and conventions are the repository's own.
5. On exit the container goes, the clone stays until `factory clean`.

From Hermes, `factory start` opens a herdr workspace named after the task and
types the same launcher into it: the Mac's herdr shows it, with the agent's
state, as soon as it is attached to the factory. With no herdr server running,
the task goes to a detached tmux session of the same name instead.

## Maintenance

```sh
# Apply a change to this directory or to factory.nix (the Mac has no
# nixos-rebuild: nix shell provides it for the command)
nix shell nixpkgs#nixos-rebuild-ng -c nixos-rebuild switch --flake ~/dotfiles/nix#factory \
  --target-host root@10.10.70.10 --build-host root@10.10.70.10

# Rebuild the task image (bump CLAUDE_CODE_VERSION in image/Containerfile)
ssh agents@10.10.70.10 'podman build -t localhost/factory-agent:latest /etc/factory/image'

# Rebuild Hermes's image, then restart it (its state lives in the hermes-data volume)
ssh hermes@10.10.70.10 'podman build -t localhost/hermes:latest /etc/factory/hermes && systemctl --user restart hermes'

```

Secrets live on the VM only, never here: `~agents/.config/factory/secrets/`
(the Claude token, `gh/<owner>__<repo>` PATs) and `~hermes/.config/hermes/secrets/`
(`telegram-bot-token`, `telegram-user-id`, `claude-oauth-token`, `factory-ssh-key`, and
`gh-token`, a fine-grained PAT with read access to issues and pull requests only).
