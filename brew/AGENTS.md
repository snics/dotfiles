# Brew Package — Agent Instructions

Rules for modifying the Homebrew Brewfiles and keeping dependent configs in sync.

## Brewfile Structure

The `brew/` directory contains split Brewfiles with numeric prefixes that
control load order (taps must come first). The files are concatenated into
`~/.Brewfile` by `zsh/conf.d/15-brew.zsh` on shell startup.

```
Brewfile.00-taps        Tap repositories (must be first)
Brewfile.10-cli-core    Core CLI tools, shell, compression
Brewfile.20-dev-tools   Languages, runtimes, package managers
Brewfile.30-git         Git and version control
Brewfile.40-cloud-k8s   Cloud, Kubernetes, infra, K8s security
Brewfile.50-containers  Docker, Podman, container security
Brewfile.60-security    Security and networking tools
Brewfile.65-ai          AI coding agents
Brewfile.70-media       Media, image, document, web font tools
Brewfile.80-misc        Miscellaneous CLI tools, hardware
Brewfile.85-casks       macOS GUI apps, Quick Look plugins
Brewfile.88-fonts       Fonts
Brewfile.90-mas         Mac App Store apps
```

### Adding a new tool

Add the entry to the appropriate category file. When adding a tap-specific
formula, ensure the tap is declared in `Brewfile.00-taps`.

### CLI workflow

All standard `brew bundle` commands work without `--file` because
`HOMEBREW_BUNDLE_FILE=~/.Brewfile` is set in `zsh/conf.d/00-init.zsh`.
The `~/.Brewfile` is auto-regenerated when any source file changes.

**nix-homebrew Macs** (`/opt/homebrew/.managed_by_nix_darwin`, i.e. nix-darwin workstations):
the split Brewfiles are not in charge there. nix-darwin installs what
`nix/modules/darwin/workstation/homebrew.nix` declares (App Store apps: `nix/hosts/<host>.nix`)
and pins the taps in `nix/flake.lock`; its Brewfile is `HOMEBREW_BUNDLE_FILE`, `~/.Brewfile`
is not regenerated, `update brew` only upgrades the outdated declared formulae and casks,
`just brew-check` checks nix-darwin's Brewfile (read-only; `nix-guard.sh brewfile` finds it), and
`just brew-install` / `brew-gen` / `brew-tap` / `brew-trust` / `install` / `update` stop
with a pointer to the module (`_lib/nix-guard.sh`). Keep the Brewfiles for the Homebrew-only
Macs. (The Docker image is built from `nix/` since W5.) **New tools: Nix first** — add them to
`nix/packages/` (or `homebrew.nix` when nixpkgs lacks them) and mirror them here; the atuin and
`_gnu_generic` sync obligations below apply to both.

Additional justfile/Makefile targets: `brew-install`, `brew-tap`, `brew-trust`,
`brew-list`, `brew-check`, `brew-cleanup`, `brew-dump`, `brew-edit`.

Homebrew 6.0+ requires non-official taps to be explicitly trusted
(`brew trust --tap`) before it will load their formulae/casks, and a tap must
be added before it can be trusted. So `brew-install` runs `brew-gen` →
`brew-tap` → `brew-trust` → `brew bundle` in that order. `brew-tap` taps every
repository declared in `Brewfile.00-taps`; `brew-trust` then trusts every tap
except the official `homebrew/*` ones. Run `brew-trust` standalone any time
`brew update` prints "because its tap is not trusted" warnings.

## Sync Obligation: Brewfile ↔ Atuin Config

**When adding or removing a CLI tool in `Brewfile`, you MUST also update
`zsh/.config/atuin/config.toml`** in the `[stats]` section.

Both files must be committed together in the same commit.

### How to categorize a new CLI tool

Run `<tool> --help` or `<tool> help` to check if it uses subcommands.

| Tool type | Action | Target in config.toml |
|-----------|--------|-----------------------|
| Has subcommands (e.g. `kubectl get`, `docker run`) | Add | `common_subcommands` |
| TUI / full-screen interactive (e.g. k9s, btop) | Add | `ignored_commands` |
| AI agent / interactive session (e.g. claude, codex) | Add | `ignored_commands` |
| Trivial / noise (e.g. single-purpose, no useful stats) | Add | `ignored_commands` |
| Wrapper command (e.g. time, sudo, nohup) | Add | `common_prefix` |
| Regular tool without subcommands (e.g. jq, rg, fd) | None | No config change needed |

### Current common_subcommands categories

Place new entries in the correct category comment block:

```
# Package managers:  brew, npm, yarn, pnpm, pip, cargo, go, rustup, uv, mas
# Container tools:   docker, docker-compose, podman, podman-compose, skopeo, trivy, reg
# Kubernetes:        kubectl, k, helm, minikube, kind, istioctl, cmctl, kompose,
#                    kubescape, kubeshark, polaris
# Cloud & Infra:     aws, gcloud, hcloud, coder, oc, rancher, rke, limactl
# Dev tools:         git, gh, glab, dlv, op, sesh, mc
# IaC:               terraform, tofu
```

### Example

Adding `brew "vault"` to Brewfile:
1. `vault --help` → has subcommands (read, write, list, login, etc.)
2. Add `"vault"` to `common_subcommands` under `# Cloud & Infra`
3. Commit both `brew/Brewfile` and `zsh/.config/atuin/config.toml` together

### Removing a tool

When removing a tool from Brewfile, also remove it from `common_subcommands`,
`ignored_commands`, or `common_prefix` in atuin config.toml.

## Sync Obligation: Brewfile → Zsh Completions

If a new CLI tool needs `bashcompinit`-style completions (like `tofu` or `mc`),
add the completion setup to `zsh/conf.d/90-completions.zsh`.

## Sync Obligation: Brewfile → _gnu_generic Fallback

If a new CLI tool has **no native zsh completion** (no `_<tool>` file in
Homebrew's `site-functions/`, zsh-completions, or any zimfw module), add it
to the tools list in `zsh/conf.d/80-gnu-generic.zsh`. This uses zsh's built-in
`_gnu_generic` to parse `--help` output for flag completion.

Check first: `ls /opt/homebrew/share/zsh/site-functions/_<tool>` — if it
exists, no action needed.
