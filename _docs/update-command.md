# The `update` command

Run `update` in a terminal to see available versions together. Tab toggles a
row in fzf, Enter reviews the selection, and Esc cancels. Without fzf, type
the numbers you want to toggle. Allowed updates start checked. Select a held
item to override its rule for this run, or uncheck any item to skip it once.

| Command | What it does |
| --- | --- |
| `update brew mas` | Limits the selection to Homebrew and the App Store |
| `update -y` | Runs all available updates except holds, without asking for confirmation |
| `update --list` or `outdated` | Shows candidates and holds without installing or switching |
| `update -d` | Adds a Dock rebuild to the selection |
| `update help` | Shows all targets |

The updater uses Python 3.9 or later. Tools such as Zim, rustup and macOS
Software Update appear as a single row with unknown versions. Cargo reads
`_install/cargo-tools.list`, uses its pins, and checks crates.io for stable
releases of unpinned crates. Package managers can request macOS authentication.

Homebrew downloads a fresh catalogue first; outside `--list` it also updates
itself and its third-party taps. Old versions are cleaned up after an upgrade.
Packages that are declared but not installed yet are not updates: install them
with `just brew-install`. If you skip a formula, a library it uses can still
move on without it; upgrade it too when it stops working. On nix-homebrew Macs, the active
nix-darwin Brewfile determines which formulae and casks can be upgraded.
Self-updating casks can appear in the list. Homebrew pins and manual installers
stay held, and casks with version `latest` stay out of the list. Homebrew can
install missing dependencies. When a planned upgrade could also upgrade a
known, unselected dependency, the updater skips the upgrade and reports a
failure. The App Store supplies the release for the selected app ID.

## Rules

Edit [update-rules.conf](../update-rules.conf) in `~/.dotfiles`. Keep the
`version 1` line and add one rule per line in the form
`source | name | action | version | reason`. Blank lines and lines starting
with `#` are ignored. A malformed rule stops the command before any updates run.

Sources are `brew`, `cask`, `mas`, `cargo`, `nix` (store package names),
`input` (flake input names), and `any`. Use the name shown in the list or the
App Store ID. For whole targets, use `any` and the target name, such as `zsh`.

| Action | Version field | When the item is held |
| --- | --- | --- |
| `never` | `-` | Every update |
| `only` | `0.11.*` | The offered version falls outside the prefix |
| `minimum` | `1.37` | The offered version is below the minimum |
| `skip` | `1.2.3` | The offered version is an exact match |

`minimum` compares numbers, including Homebrew revisions such as `_1`
and cask build numbers such as `,456`. Version rules hold an item when its
new version is unknown.

## Nix

`update nix` shows available input revisions using a temporary copy of the
flake. It builds with the selected inputs and shows the package differences
against the running system before offering to switch. Listing stops at
input revisions and input rules. It may fetch metadata to resolve them.

Packages move together with their nixpkgs input. If the built system
violates a package rule, the updater names the package and holds the selected
nixpkgs inputs. You can include them once at the prompt. With `-y`, the updater
drops them and rebuilds with the remaining inputs. Other inputs that still
violate the rule are held as a group.

The checkout's lock is written after confirmation. The updater restores its
original bytes if the switch fails or you press Ctrl-C during it. Activation
can make system changes before it exits. Commit `nix/flake.lock` after a
successful switch to share the reviewed input versions.

On a fleet server, run `just deploy` to apply a signed configuration.
`update --list` is available there for inspection.
