# Imperative macOS scripts → nix-darwin / Home Manager, plus an unused-capability catalog

> Research for `feat/nix-server-migration`, 2026-11-27. Read-only: nothing in the repo or on the
> machine was changed. Roles: `base`, `workstation`, `server` (headless 24/7 Mac mini).
> `_macOS/settings.sh` is mapped by other agents; it is only referenced here where it overlaps.
>
> **Sources** [V] = verified against source on 2026-11-27:
> - nix-darwin `master` @ `594c680c` (2026-11-27) and `nix-darwin-26.05` @ `d31953cf` (2026-10-24), source tarballs, `modules/` tree.
> - home-manager `master` @ `54f903fd` (2026-11-27), plus spot checks of `release-26.05` via the GitHub API.
> - nixpkgs-unstable `pam-reattach` (1.3), `pam-watchid`, `dockutil` (3.1.3), `t3code` (0.1.8).
> - Live machine (macOS 27.2.1, build 26B131), read-only: `/etc/pam.d/*`, `defaults read com.apple.dock`,
>   `pmset -g`, `socketfilterfw --get*`, `scutil --get`, `~/Library/LaunchAgents`.
>
> [I] = inference, not tested on a machine.

---

## Part A — the other imperative scripts

### A1. Dock — `_macOS/dock.sh`, `_macOS/dock-apps.sh` (+ `zsh/functions/mkdock.zsh`)

`dock.sh` does two different things:

1. **Dock and Mission Control preferences** (lines 10–108), all `defaults write com.apple.dock …`.
2. **Layout** (lines 115–143). It wipes the Dock with `dockutil --remove all`, then adds the
   `DOCK_APPS` / `SPACER` entries and the `DOCK_FOLDERS` from `dock-apps.sh`. It skips apps that are
   not installed, runs `mkdir` on missing folders, and finishes with `killall Dock`.

`mkdock.zsh` (`dock` / `mkdock` aliases, and `update -d`) is a second copy of part 2. It differs in
small ways: it never skips missing apps, it passes `--replacing … --allhomes` for folders, and it
uses `revolver` for a spinner.

#### Option types on nix-darwin master [V]

`modules/system/defaults/dock.nix` is **identical on master and `nix-darwin-26.05`**. The relevant types:

| Option | Type | Notes |
|---|---|---|
| `system.defaults.dock.persistent-apps` | `nullOr (listOf (coercedTo (str\|path) {app=…} (attrTag {app; file; folder; spacer})))` | A bare string or path becomes `{ app = …; }`. Tags: `{ app = "/Applications/X.app"; }` writes `_CFURLString = <plain path>` with `_CFURLStringType = 0` and no tile-type. `{ spacer = { small = false; }; }` writes `spacer-tile`, and `small = true` writes `small-spacer-tile`. `{ folder = "/path"; }` and `{ file = "/path"; }` write `"file://" + path` with `_CFURLStringType = 15`. Raw tile dictionaries are **not** accepted. |
| `system.defaults.dock.persistent-others` | `nullOr (listOf (coercedTo (str\|path) toTagged (attrTag {file; folder})))` | `folder` can be a plain string or a submodule `{ path; arrangement ∈ name\|date-added\|date-modified\|date-created\|kind; displayas ∈ stack\|folder; showas ∈ automatic\|fan\|grid\|list; }`. For a bare string, the coercion guesses file vs folder by whether the last path segment contains a `.`. |
| `wvous-{tl,tr,bl,br}-corner` | `nullOr ints.positive` | **`0` is rejected.** `dock.sh:98` writes `0` for top-left, so use `1` (= Disabled). There are **no `wvous-*-modifier` options**. |
| `autohide-delay`, `autohide-time-modifier`, `expose-animation-duration` | `nullOr float` (strings throw) | Write `0.0`, not `0`. A Nix int fails the float check. |
| `expose-group-by-app` | renamed to `expose-group-apps` | Matches the note in the script. |

Home Manager master (since 2026-09-13, commit "targets/darwin: persistent-apps and persistent-others")
has the same tagged types under
`targets.darwin.defaults."com.apple.dock".persistent-apps` / `persistent-others`, and it **also
passes raw Dock tile dictionaries through unchanged** [V]. HM does not restart the Dock (its docs
say "restart the Dock or log out"). The option is **missing from HM `release-26.05`** [V].

#### Line-by-line mapping (preferences)

| dock.sh | nix-darwin |
|---|---|
| `mouse-over-hilite-stack true` | `system.defaults.dock.mouse-over-hilite-stack = true;` |
| `tilesize 40` | `tilesize = 40;` (the comment says 45, and the live Dock is 49, so it has drifted) |
| `mineffect scale` | `mineffect = "scale";` |
| `minimize-to-application true` | `minimize-to-application = true;` |
| `enable-spring-load-actions-on-all-items true` | same name |
| `show-process-indicators true` | same name |
| `persistent-apps -array` (wipe) | implicit: `persistent-apps` rewrites the whole array on every activation |
| `launchanim false` | `launchanim = false;` |
| `expose-animation-duration 0.1` | `expose-animation-duration = 0.1;` |
| `expose-group-apps false` | `expose-group-apps = false;` |
| `no-bouncing true` | **no option** → `system.defaults.CustomUserPreferences."com.apple.dock".no-bouncing = true;` |
| `mru-spaces false` | `mru-spaces = false;` |
| `autohide-delay 0`, `autohide-time-modifier 0` | `= 0.0;` |
| `showhidden true` | `showhidden = true;` |
| `show-recents false` | `show-recents = false;` |
| `find …/Application Support/Dock -name "*-*.db" -delete` (reset Launchpad) | **drop it.** Tahoe replaced Launchpad with the Apps library, and this machine has only `desktoppicture.db` there. |
| `wvous-tl-corner 0` / `tr 12` / `bl 4` / `br 2` | `wvous-tl-corner = 1; wvous-tr-corner = 12; wvous-bl-corner = 4; wvous-br-corner = 2;` |
| `wvous-*-modifier 0` | `CustomUserPreferences."com.apple.dock"."wvous-tl-modifier" = 0;` (×4). Optional, since 0 is what macOS writes for "no modifier". |
| `[ ! -d ~/Projects ] && mkdir` | HM activation (see A3), plus a Dock restart at the end of activation (below) |
| `dockutil --remove all` + loop | `persistent-apps` / `persistent-others` (below) |
| `killall Dock` | built in. nix-darwin runs `killall -qu <primaryUser> Dock` after the user defaults **whenever any dock option is set** [V `defaults-write.nix`]. |

#### Layout as Nix (sketch)

```nix
# nix/modules/darwin/dock.nix  — workstation role
{ config, lib, username, ... }:
let home = config.users.users.${username}.home; in {
  system.defaults.dock = {
    persistent-apps = [
      "/System/Applications/System Settings.app"
      "/Applications/Spotify.app"
      { spacer.small = false; }
      "/Applications/Google Chrome.app"
      "/Applications/Dia.app"                 # NOT in any Brewfile, manual install
      { spacer.small = false; }
      "/Applications/Superhuman.app"
      "/Applications/Morgen.app"
      "/Applications/Slack.app"
      { spacer.small = false; }
      "/Applications/Obsidian.app"
      "/Applications/Reader.app"
      "/Applications/Ghostty.app"
      "/Applications/Zed.app"
      "/Applications/GitKraken.app"
      { spacer.small = false; }
    ];
    persistent-others = [
      { folder = { path = "${home}/Projects";  showas = "list"; displayas = "folder"; arrangement = "name"; }; }
      { folder = { path = "${home}/Downloads"; showas = "list"; displayas = "folder"; arrangement = "date-added"; }; }
      { folder = { path = "/Applications";     showas = "grid"; displayas = "folder"; arrangement = "name"; }; }
    ];
  };
  # Re-read the Dock after Homebrew (casks) and Home Manager (folders) have run.
  # Activation order is fixed: userDefaults → … → homebrew → postActivation (HM lives here).
  system.activationScripts.postActivation.text = lib.mkAfter ''
    killall -qu ${username} Dock || true
  '';
}
```

The `dock-apps.sh` format `path|view|display|sort` maps as **view→`showas`**, **display→`displayas`**,
**sort→`arrangement`**. `dateadded` becomes `date-added`. The numeric values nix-darwin writes
(`arrangement` 1/2, `displayas` 1, `showas` 3/2) are exactly what the live Dock has today [V].

#### Apps that are not installed yet

- Flakes evaluate purely, so `builtins.pathExists "/Applications/X.app"` is not allowed. **The
  dock.sh "SKIP (not installed)" behaviour cannot be reproduced at eval time** [I, standard pure-eval
  rule].
- nix-darwin writes the entry anyway. A path that does not exist shows as a **"?" tile**
  (nix-darwin issue #1250: the reporter used `/Applications/Mail.app` instead of
  `/System/Applications/Mail.app`) [V]. Safari lives at `/System/Cryptexes/App/System/Applications/Safari.app`.
- On a fresh machine the Dock is written **before** `homebrew.casks` install. nix-darwin's
  `userDefaults` script runs before `homebrew` [V `activation-scripts.nix` order]. A maintainer in
  #1533 suspects exactly this ordering of breaking Dock icons. **Mitigation:** the `mkAfter`
  postActivation `killall Dock` above, and declare every Dock app in the same role's
  `homebrew.casks` (Dia is missing today). If a cask fails to install, the "?" stays until the next
  switch [I].
- If plain-path `{ app = …; }` entries ever regress on macOS 27, switch to HM's raw tile passthrough
  with `file:///…%20…/` URLs, which is the form dockutil writes today [I].

#### App locations when apps come from Nix instead of casks [V]

- `environment.systemPackages` → **`/Applications/Nix Apps/<X>.app`**, rsync-copied (not symlinked).
- HM `home.packages` → **`~/Applications/Home Manager Apps/<X>.app`**, real copies. `targets.darwin.copyApps`
  is **on by default** because `home.stateVersion = "25.11"`. The older `linkApps` made symlinks.
- Point the Dock at these stable copy paths. **Never** point it at `${pkg}/Applications/X.app`: that
  store path changes on every update, and Launch Services, Spotlight and TCC treat each one as a new app.
- Both copy mechanisms run an **App Management (TCC) check that aborts activation over SSH** if
  bundles exist in the target directory and the SSH session lacks Full Disk Access (see Gotchas).

#### Role

- **Layout (`persistent-apps`/`-others`) → workstation only.** The server is headless, so a Dock
  exists only during an auto-login or Screen Sharing session, and its cask set is different, which
  would produce "?" tiles.
- **Dock behaviour prefs** (tilesize, hot corners, animations) are harmless anywhere. Put them in
  `workstation`, or in `base` if a Screen Sharing session on the mini should feel the same.

#### Drift found on this machine [V]

The live Dock contains **T3 Code (Nightly)** and **Elgato Wave Link**. Neither is in `dock-apps.sh`,
so the first switch **removes them**. Live `tilesize` = 49, script = 40. `no-bouncing` and
`expose-group-apps` are unset, so `dock.sh` has not run since they were added. Decide the list
before the first switch.

#### What it replaces and what to delete afterwards

- `_macOS/dock.sh`, `_macOS/dock-apps.sh`, `zsh/functions/mkdock.zsh`, and the `-d/--dock` flag in
  `zsh/functions/update.zsh` (lines 501 and the completion entry).
- `brew "lotyp/formulae/dockutil"` and `tap "lotyp/formulae"`, plus `brew "molovo/revolver/revolver"`
  and `tap "molovo/revolver"`. revolver is used only by mkdock, and dockutil is the only lotyp formula.
- The `dockutil` lines in `brew/docker-exclude`, `brew/linux-exclude`, and
  `zsh/conf.d/80-gnu-generic.zsh:16`.
- just/make `dock` target (see A4).

---

### A2. Touch ID for sudo — `_macOS/touchid-sudo.sh` vs `nix/modules/darwin/touchid.nix`

**Live state [V]:** `/etc/pam.d/sudo_local` is a regular file, `-r--r--r-- root:wheel`, 305 bytes,
sha256 `c0c29780526c43764f051a0d24d519fdcf1a1384544e2a8e8f697320656d6fea`:

```
auth       optional       /opt/homebrew/lib/pam/pam_reattach.so ignore_ssh
auth       sufficient     pam_tid.so
```

`/etc/pam.d/sudo` (Apple stock) already starts with `auth include sudo_local`.

**nix-darwin module (`modules/security/pam.nix`, identical on master and 26.05) [V]:**

- `security.pam.services.sudo_local.enable` **defaults to `true`**. nix-darwin always manages
  `/etc/pam.d/sudo_local` (as `environment.etc."pam.d/sudo_local"`), **on every host, even one
  that never imports `touchid.nix`**. An empty file is written when no flag is set.
- `text` is generated from three booleans:
  - `reattach` → `auth optional ${pkgs.pam-reattach}/lib/pam/pam_reattach.so`. This is a store path,
    **without `ignore_ssh`**. nixpkgs has pam_reattach 1.3, which supports `ignore_ssh`.
  - `touchIdAuth` → `auth sufficient pam_tid.so`
  - `watchIdAuth` → `auth sufficient ${pkgs.pam-watchid}/lib/pam_watchid.so` (nixpkgs `2-unstable-2024-12-24`, darwin-only)
- The `/etc` check (`modules/system/etc.nix`) compares every pre-existing non-symlink target against
  `knownSha256Hashes`. `sudo_local` has **none**, so the first switch **aborts** with
  "Unexpected files in /etc … rename them by adding .before-nix-darwin".
- The activation also patches `/etc/pam.d/sudo`, but only to add the include on macOS 13, so it is
  a no-op here.
- **The current `touchid.nix` sets only `touchIdAuth`.** It loses pam_reattach, so Touch ID stops
  working inside tmux/herdr. That is a regression against `touchid-sudo.sh`.

**Target module:**

```nix
# nix/modules/darwin/touchid.nix — workstation role
{ ... }: {
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach    = true;        # tmux/herdr
    # watchIdAuth = true;      # optional: clamshell laptop / mini with Watch
  };
  # One-time migration: lets activation itself move the script-written file to
  # /etc/pam.d/sudo_local.before-nix-darwin instead of aborting. The hash is the
  # content touchid-sudo.sh writes (identical on every machine that ran it).
  environment.etc."pam.d/sudo_local".knownSha256Hashes = [
    "c0c29780526c43764f051a0d24d519fdcf1a1384544e2a8e8f697320656d6fea"
  ];
}
```

To keep `ignore_ssh`, replace the generated text instead of using the booleans:

```nix
security.pam.services.sudo_local.text = lib.mkForce ''
  auth       optional       ${pkgs.pam-reattach}/lib/pam/pam_reattach.so ignore_ssh
  auth       sufficient     pam_tid.so
'';
```

`mkForce` is required because `text` is `types.lines`. A plain definition would be concatenated with
the generated lines and produce duplicates. No upstream PR for `ignore_ssh` exists [V, search].

**Exact migration step (per machine):**

1. Either add the `knownSha256Hashes` entry above, which is declarative and works on every
   machine with the script's file, **or** run once before the first switch:
   `sudo mv /etc/pam.d/sudo_local /etc/pam.d/sudo_local.before-nix-darwin`.
   Before that, check the content with `shasum -a 256 /etc/pam.d/sudo_local`. A machine where
   the file was edited by hand has a different hash and still aborts, which is safe.
2. `sudo darwin-rebuild switch --flake …#<host>`. Type the password this one time if Touch ID is
   already gone after the `mv`.
3. Verify: `readlink /etc/pam.d/sudo_local` points to `/etc/static/pam.d/sudo_local`. Then
   `sudo -k && sudo true` prompts for Touch ID, and does so **inside a herdr/tmux pane** too.
4. Clean up: remove the `.before-nix-darwin` file, `_macOS/touchid-sudo.sh`, the just/make
   `touchid-sudo` target and its calls in `all`/`macos`, `brew "pam-reattach"`
   (Brewfile.80-misc:13) and its `brew/docker-exclude` line, and fix the comment in
   `zsh/functions/update.zsh:36-40`. The hard-coded `/opt/homebrew/lib/pam` path goes away with it.
5. Escape hatch: `security.pam.services.sudo_local.enable = false;` hands the file back to the
   script. Use it if a host must not have nix-darwin touch PAM.

**Role:** `touchIdAuth`/`reattach` belong in **workstation**. On the **server** nobody is at the
keyboard and `pam_tid` does nothing over SSH. The file is still nix-managed there because `enable`
defaults to true, so the `knownSha256Hashes` line belongs in **base**. Otherwise a mini that ever
ran `just all` aborts on its first switch.

[I] `sudo_local` becomes a symlink into `/nix/store`. If the store volume is not mounted, for example
early at boot with an encrypted Nix volume, the include points nowhere. sudo should then fall back
to the password, which is the stock macOS behaviour when `sudo_local` does not exist.

---

### A3. Project folders — `_macOS/project-folder-structure.sh`

The script always creates `~/Projects`, `~/Projects/GitHub` and `~/Projects/_worktrees`. It creates
`Clients`, `Startups`, `Talks` and `Workshop` only after an interactive `read` prompt. **It is not
called by `just all` or `make all`**, only by the standalone `project-folders` target.

**Target: HM `home.activation`.** There is no `systemd.tmpfiles` on darwin, and `xdg.userDirs` is
Linux-only.

```nix
# nix/modules/home/project-folders.nix — base role (server needs _worktrees for T3/herdr too)
{ config, lib, ... }:
let
  cfg  = config.my.projectFolders;
  root = "${config.home.homeDirectory}/Projects";
in {
  options.my.projectFolders.extra = lib.mkOption {
    type = with lib.types; listOf str;
    default = [ ];
    example = [ "Clients" "Startups" "Talks" "Workshop" ];
    description = "Optional scopes under ~/Projects (replaces the interactive prompts).";
  };
  config.home.activation.projectFolders = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p ${lib.escapeShellArgs (map (d: "${root}/${d}") ([ "GitHub" "_worktrees" ] ++ cfg.extra))}
  '';
}
```

- Idempotent: `mkdir -p` never fails on existing directories and never deletes. Removing a name
  from the list leaves the folder alone, which is what you want for project data. `run` follows
  `DRY_RUN`.
- **No prompts.** Activation runs non-interactively (`launchctl asuser … sudo -u` from
  nix-darwin's postActivation), so the y/n questions become per-host `my.projectFolders.extra` values.
- HM activation runs **as the user** [V `home-manager/nix-darwin/default.nix`], so the folders are
  user-owned. Doing this in `system.activationScripts` would create root-owned directories.
- Avoid `home.file."Projects/X/.keep"`. It leaves store symlinks in every project root and
  conflicts with real files.
- Dock interplay: `~/Projects` is a Dock folder. HM runs in postActivation, after the Dock is
  written, so the `mkAfter` Dock restart from A1 covers a fresh machine.

---

### A4. `justfile` / `Makefile` / `bootstrap.sh`

Current wiring [V]:

| Entry point | Today |
|---|---|
| `just all` | `install` + `link`, then inline `settings.sh` + `dock.sh` + `touchid-sudo.sh`. Darwin only, not in CI. |
| `make all` | `install link macos`, where `macos` does the same three. Note that the justfile **inlines** this while the Makefile **depends on** `macos`. The behaviour is the same, the structure is not. |
| `macos` | `settings.sh` + `dock.sh` + `touchid-sudo.sh` |
| `dock` | `dock.sh` |
| `touchid-sudo` | `touchid-sudo.sh` |
| `project-folders` | `project-folder-structure.sh`. **Not part of `all`.** |
| `clauth-daemon` | `_install/clauth-daemon.sh` |
| `bootstrap.sh` | 1 Xcode CLT, 2 Homebrew, 3 clone `~/.dotfiles`, 4 `brew install just stow`, 5 `just all` |
| `nix-switch` | `sudo darwin-rebuild switch --flake ~/.dotfiles/nix#$(hostname -s)` |

Replacement (keep both files in sync; the repo rule is "justfile primary, Makefile fallback"):

| Target | After migration |
|---|---|
| `all` | `install` (brew until Spec #2) + `link` (stow for not-yet-migrated packages) + **`nix-switch`**, then the imperative app-config scripts (claude, clauth, t3, skills). Keep the CI/Linux guards. |
| `macos` | Alias of `nix-switch`, or remove. Only the residue of `settings.sh` that nix cannot express stays imperative (other agents decide which). |
| `dock` | Remove. The Dock is part of `nix-switch`. Optionally keep `dock` as an alias for `nix-switch`. |
| `touchid-sudo` | Remove. Optional one-time `nix-preflight` target that prints or renames known `/etc` conflicts (`/etc/pam.d/sudo_local`, plus `/etc/nix/nix.conf` if `nix.enable` becomes true). Not needed if the `knownSha256Hashes` trick is used. |
| `project-folders` | Remove. HM activation runs on every switch. |
| `clauth-daemon` | Remove after HM `launchd.agents` takes over (A5). Keep `clauth-daemon.sh --remove` for the one-time migration. |

`bootstrap.sh` steps after the migration:

1. Xcode CLT: **keep**. It provides git, and nvim-treesitter needs CLT clang (earlier research). Do
   **not** set `environment.appleDeveloperTools.block` (new on master), because it stubs `xcrun`.
2. Install Nix, depending on the open installer decision (`_install/nix.sh` today = Determinate).
3. Clone. Keep the step, but note the literal `~/.dotfiles` assumption from the earlier research.
4. Replace `brew install just stow` with `nix run nixpkgs#just -- …`, or let the first switch
   install them. Homebrew stays until `nix-homebrew` lands.
5. **First switch:** `sudo nix run nix-darwin/master#darwin-rebuild -- switch --flake ~/.dotfiles/nix#$HOST`.
   This is the README's documented bootstrap; use `nix-darwin/nix-darwin-26.05` if pinning.
   **Pass the host explicitly.** On fresh hardware `hostname -s` returns Apple's default
   (`Nicos-MacBook-Pro`, `Mac-mini`), not the flake attribute, so `just nix-switch` cannot be the
   first command. After the first switch, `networking.hostName` makes `$(hostname -s)` correct.
6. Then `just all` for the remaining imperative steps.

---

### A5. `_install/*.sh` scan for system configuration

Grep for `launchctl|LaunchAgents|LaunchDaemons|defaults write|osascript|sudo|/etc/|pmset|scutil|systemsetup|dscl|tccutil|SMAppService|crontab` [V].
**Only `clauth-daemon.sh` touches system-level state.** None of the scripts writes defaults, login
items, `/etc`, or LaunchDaemons.

| Script | System config? | Maps to |
|---|---|---|
| `clauth-daemon.sh` | **Yes.** It writes `~/Library/LaunchAgents/com.dotfiles.clauth-daemon.plist` (`clauth daemon --standby`, `RunAtLoad`, `KeepAlive`, `ThrottleInterval 30`, `ProcessType Background`, PATH with `/opt/homebrew/bin`, `CLAUTH_NO_UPDATE=1`, log `~/.clauth/daemon.log`) and runs `launchctl bootstrap gui/<uid>`. It is currently **loaded and running** (pid 806, `/Users/nico/.cargo/bin/clauth`). | **HM `launchd.agents.clauth-daemon`** (snippet below). |
| `nix.sh` | Installs Nix (Determinate) | Bootstrap step 2; installer decision open. |
| `claude.sh` | No. It stows, copies `settings.json` once, and jq-merges MCP servers into `~/.claude.json`. | **Stays imperative** (as instructed). Note: HM master `programs.claude-code` has `mutableSettings` built on `lib.hm.generators.mkImpureConfigMerger`, a jq deep-merge into a mutable file at activation. That is the same idea as the script, available later. It is master-only (not in release-26.05). |
| `clauth.sh` | No. It registers the herdr plugin with `--no-config` and copies `profiles.toml` once. | Stays imperative. |
| `t3.sh` | No. It builds per-account Claude homes, deep-merges overlays and publishes themes. | Stays imperative. Note: HM has `programs.t3code` (`userSettings`/`clientSettings`/`keybindings` via `mkImpureConfigMerger`, `themes`). `programs.t3code.server.enable` (a `t3 serve` LaunchAgent) exists **on master only**. The nixpkgs `t3code` is 0.1.8, while you run the `t3-code@nightly` cask. |
| `git-skills.sh`, `wt-issue-skill.sh` | No. They are symlinks into `~/.agents/skills` and `~/.claude/skills`. | Optional later: `home.file.".agents/skills/<x>".source = config.lib.file.mkOutOfStoreSymlink "<repo>/_agents/…"`. |
| `hunk-skill.sh`, `codex-marketing-skills.sh` | No. They link into brew kegs (`brew --prefix`) and create a python3.12 shim. | Stay imperative while hunk and python are brew. |
| `herdr-plugins.sh`, `legal-skills.sh`, `cargo-tools.sh`, `obsidian.sh` | No | Stay imperative. obsidian.sh is interactive and depends on iCloud. cargo-tools could partly move to nixpkgs or `homebrew.cargoPackages` (exists on 26.05 and master). |
| `golang.sh` | No. It runs `curl \| sh` for `g` and creates `~/go/{bin,src,pkg}`. | Replace with nixpkgs `go` (earlier research) and drop the script. |
| `rust.sh` | No (rustup-init + toolchains) | nixpkgs `rustup`. Keep the toolchain install imperative, because network access during activation is fragile. |

Related outside `_install/`: `zsh/conf.d/66-clauth.zsh` starts a daemon from the first herdr pane
(`--standby` handshakes with the agent), so it stays. `_docs/cursor-mcp.md:112` recommends
`launchctl setenv` for GUI env vars; `launchd.user.envVariables` does that declaratively (Part B).
`t3 service install` (T3's own LaunchAgent) is not in the repo.

**clauth daemon as an HM agent (workstation; server only with a logged-in GUI session):**

```nix
{ config, lib, ... }: {
  launchd.agents.clauth-daemon = {
    enable = true;                       # gate per host; see notes
    # domain = "gui" (default) — REQUIRED: the daemon relinks credentials into the
    # *login Keychain*, which only exists in a GUI login session.
    config = {
      Label = "com.dotfiles.clauth-daemon";  # keep the old label, or accept org.nix-community.home.clauth-daemon
      ProgramArguments = [ "${config.home.homeDirectory}/.cargo/bin/clauth" "daemon" "--standby" ];
      EnvironmentVariables = {
        PATH = lib.concatStringsSep ":" [
          "${config.home.homeDirectory}/.cargo/bin"
          "/etc/profiles/per-user/${config.home.username}/bin"
          "/run/current-system/sw/bin" "/opt/homebrew/bin" "/usr/bin" "/bin" "/usr/sbin" "/sbin"
        ];
        CLAUTH_NO_UPDATE = "1";
      };
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 30;
      ProcessType = "Background";
      StandardOutPath  = "${config.home.homeDirectory}/.clauth/daemon.log";
      StandardErrorPath = "${config.home.homeDirectory}/.clauth/daemon.log";
    };
  };
}
```

Notes [V unless marked]:

- HM installs the plist with `install -Dm444`, so it is read-only and owned by HM. It bootouts and
  bootstraps changed agents (`--wait` on macOS ≥ 26), and removes agents dropped from config
  (unless the file was modified outside HM). **Migration:** run `bash _install/clauth-daemon.sh --remove`
  once, then switch. Otherwise HM overwrites the same label, which also works [I].
- `waitForNixStore` (default true) wraps the command in `/bin/sh -c "/bin/wait4path /nix/store && exec …"`.
  That is harmless here, but Login Items then shows "sh". `waitForNixStore = false` plus
  `launcher.name = "clauth-daemon"` shows a proper name.
- The script refuses to load before `clauth login` and states "run this deliberately, not from
  bootstrap" because loading touches the Keychain. Activation cannot check this at eval time. Gate
  it with a per-host flag (`my.clauth.daemon.enable`), enable it only after enrolment, or set
  `KeepAlive = { PathState."${home}/.clauth/profiles" = true; }` [I] to avoid a 30 s crash loop.
- **Server:** `gui`-domain agents load only at GUI login. With FileVault on there is no auto-login,
  so the daemon is not running until someone logs in through Screen Sharing. HM master's new
  `launchd.agents.<n>.domain = "user"` starts at boot through a nix-darwin primer LaunchDaemon,
  **but without a login Keychain**, so it is unsuitable for clauth [I by mechanism]. It does suit
  session-less user jobs such as bots that need no Keychain. `domain` is **HM master only**
  (rl-2611), not in release-26.05.

---

## Part B — catalog of unused nix-darwin / HM-darwin capabilities

Columns: **Role** B = base, W = workstation, S = server. **Replaces** = something the repo does by
hand today. Items owned by `settings.sh` are marked "(settings.sh)" so the other agents can
cross-check. Availability is master and 26.05 unless noted.

### B1. `system.defaults.*` domains and keys settings.sh does not cover

`settings.sh` writes 43 domains. The nix-darwin domains it does **not** touch [V]:

| Option | Gives | Role |
|---|---|---|
| `system.defaults.hitoolbox.AppleFnUsageType` (`"Do Nothing"\|"Change Input Source"\|"Show Emoji & Symbols"\|"Start Dictation"`) | Globe/Fn key action | W |
| `system.defaults.spaces.spans-displays` | One Space across all displays (**needs logout**) | W (multi-monitor) |
| `system.defaults.iCal.CalendarSidebarShown` | Calendar sidebar | W, minor |
| `system.defaults.magicmouse.MouseButtonMode` | Magic Mouse right click | W, if used |
| `system.defaults.".GlobalPreferences"."com.apple.mouse.scaling"`, `."com.apple.sound.beep.sound"` | Mouse speed, alert sound | W |
| `system.defaults.dock.*` beyond dock.sh: `orientation`, `autohide`, `magnification`/`largesize`, `static-only`, `scroll-to-open`, `slow-motion-allowed`, `appswitcher-all-displays`, `show*GestureEnabled` | More Dock behaviour | W |
| `system.defaults.controlcenter.{Sound,Bluetooth,AirDrop,Display,FocusModes,NowPlaying,BatteryShowPercentage}` | Menu bar items (ByHost plist, handled by nix-darwin) | W |
| `system.defaults.loginwindow.{autoLoginUser,GuestEnabled,SHOWFULLNAME,HideUserAvatarAndName (master),LoginwindowText,DisableConsoleAccess,ShutDownDisabled,SleepDisabled,RestartDisabled,*WhileLoggedIn}` | Login window hardening. `autoLoginUser` is the auto-login option. | **S** (DisableConsoleAccess, GuestEnabled = false, LoginwindowText "managed by …"), W |
| `system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates` | macOS auto-upgrade policy | **S** (`false`, matching the update-policy decision) |
| `system.defaults.screencapture.{location,type,disable-shadow,show-thumbnail,include-date,target}` | Screenshot behaviour (settings.sh sets some) | W |
| `system.defaults.universalaccess.{reduceMotion,reduceTransparency,mouseDriverCursorSize}` | Accessibility (needs FDA; settings.sh writes some) | W |
| `system.defaults.WindowManager.{EnableTilingByEdgeDrag,EnableTopTilingByEdgeDrag,EnableTilingOptionAccelerator,AppWindowGroupingBehavior,HideDesktop,…}` | Sequoia+ tiling | W |
| `system.defaults.NSGlobalDomain.{NSMenuEnableActionImages,AppleReduceDesktopTinting}` | **Master only**, Tahoe-era UI keys | W |
| `system.defaults.CustomUserPreferences` / `CustomSystemPreferences` | Arbitrary `defaults write` (user / root). Escape hatch for every Safari, Mail, Chrome or Dock key without a typed option. | B/W |
| HM `targets.darwin.currentHostDefaults` | **`-currentHost` writes.** nix-darwin cannot do these (issue #1721 open), apart from controlcenter. Needed for `settings.sh:213,219,220,658` (`com.apple.mouse.tapBehavior`, trackpad corner click, `ImageCapture disableHotPlug`). | W (settings.sh) |
| HM `targets.darwin.defaults` | Same as nix-darwin defaults, but via `defaults import` from HM (user, portable to a future standalone HM) | W |
| HM `targets.darwin.search` (`Bing\|DuckDuckGo\|Ecosia\|Google\|Yahoo`) | System and Safari default search engine | W |
| HM `targets.darwin.keybindings` | `~/Library/KeyBindings/DefaultKeyBinding.dict` (Cocoa text bindings, e.g. Home/End). **Wipes existing bindings.** Update `_docs/keybindings.md` if used. | W, optional |

Neither nix-darwin nor HM runs `activateSettings -u` [V grep]. Keys that macOS reads only at login
need a logout, or a `postActivation` call to
`/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u` [I].

### B2. System-level options

| Option | Gives | Role | Replaces |
|---|---|---|---|
| `networking.hostName` / `computerName` / `localHostName` (+ `domain`, `fqdn`) | Per-host names via `scutil` at every switch | **B** | `settings.sh:53-57` `COMPUTER_NAME=${COMPUTER_NAME:-pikachu}`, which is the "renames every mini" danger. Live machine: ComputerName "Nico MacBook (2)", HostName "Nicos MacBook", LocalHostName "Nico-MacBook-5". **`hosts/pikachu.nix` renames this machine to `pikachu`/"Pikachu" on its first switch if it is pikachu.** NetBIOS name: `system.defaults.smb.NetBIOSName`. |
| `networking.knownNetworkServices` + `networking.dns` / `search` / `dhcpClientId` | Per-service DNS servers, search domains, DHCP client ID | S (Ethernet; e.g. `[ "Ethernet" ]` + resolver) | — |
| `networking.wakeOnLan.enable` | `systemsetup -setWakeOnNetworkAccess` | **S** | `pmset womp` (live: `womp 1`) |
| `networking.applicationFirewall.{enable,blockAllIncoming,allowSigned,allowSignedApp,enableStealthMode}` | ALF via `socketfilterfw`. The old `system.defaults.alf.*` options were **removed**. | W (enable + stealth), S (**careful**, see Gotchas) | Nothing. Live: firewall **disabled**, and settings.sh does not touch it. |
| `power.restartAfterPowerFailure`, `power.restartAfterFreeze` | `systemsetup -setRestartPowerFailure/-setRestartFreeze` | **S** | `settings.sh:264,267` (`pmset autorestart`, `setrestartfreeze`) |
| `power.sleep.{computer,display,harddisk}` (`int` minutes or `"never"`), `power.sleep.allowSleepByPowerButton` | Sleep timers | **S** (`computer = "never"`), W | `settings.sh:270-282` (pmset/systemsetup). `standbydelay`, `powernap`, `tcpkeepalive` and `-b`/`-c` profiles have **no option**, so they need a `postActivation` pmset (earlier research). |
| `time.timeZone` | `systemsetup -settimezone`, validated | B | `settings.sh:254` |
| `system.startup.chime` | `nvram StartupMute=%01` | B | `settings.sh:60` uses the legacy Intel `SystemAudioVolume=" "`; on Apple Silicon `StartupMute` is the key that works. |
| `system.keyboard.enableKeyMapping` + `remapCapsLockToEscape` / `remapCapsLockToControl` / `swapCapsLockAndEscape` (master) / `swapLeftCommandAndLeftAlt` / `swapRightCommandAndRightOption` (master) / `swapLeftCtrlAndFn` / `nonUS.remapTilde` | `hidutil UserKeyMapping`, **re-applied at boot** by the `activate-system` daemon | W, optional | Nothing (no Karabiner or hidutil in the repo). Caps→Esc/Ctrl suits a vim/tmux user. Update `_docs/keybindings.md` if used. |
| `security.pam.services.sudo_local.{touchIdAuth,reattach,watchIdAuth,enable,text}` | See A2 | W (flags), B (ownership) | `touchid-sudo.sh` |
| `security.sudo.extraConfig` | Writes `/etc/sudoers.d/10-nix-darwin-extra-config` | **S**: `nico ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild` for `just deploy` over SSH (Touch ID cannot work there). **This is passwordless root for that user**, so restrict it and audit it. W: `Defaults timestamp_timeout=…` | — |
| `security.sudo.keepTerminfo` (default true) | Keeps `TERMINFO(_DIRS)` through sudo | B | — |
| `environment.enableAllTerminfo` | Installs every terminfo entry (incl. ghostty, kitty, wezterm) | **S** | Nothing. SSH from Ghostty sends `TERM=xterm-ghostty`; without it, tmux, nvim and less misbehave on the mini (`ghostty/config` does not set `shell-integration-features = ssh-terminfo`). |
| `security.pki.certificateFiles` / `certificates` | Extra CA bundle for Nix-built tools | B, only if a corporate CA is needed | — |
| `users.users.<n>` + `users.knownUsers` / `users.knownGroups` / `users.groups` | Creates hidden service accounts (`isHidden`, `home`, `createHome`, `shell`, `uid`/`gid`) | **S** (`_n8n`, `_bots` with uid in a free system range, owners of `launchd.daemons`) | — (see caveat) |
| `users.users.<n>.openssh.authorizedKeys.{keys,keyFiles}` | `/etc/ssh/nix_authorized_keys.d/<user>`, read by sshd in addition to `~/.ssh/authorized_keys` | **S** | Manual `ssh-copy-id` |
| `services.openssh.{enable,extraConfig,hostKeys}` | Remote Login on/off without FDA (`launchctl enable/bootstrap`), `sshd_config.d/100-nix-darwin.conf` (`PasswordAuthentication no`, …), host-key generation | **S** | Manual Sharing pane. `hostKeys` gives a stable ed25519 host key for sops-nix age derivation (earlier research). |
| `programs.ssh.knownHosts` / `programs.ssh.extraConfig` | System `/etc/ssh/ssh_known_hosts` (github.com, gitlab, the other minis) | B | TOFU prompts on fresh machines |
| `environment.systemPackages` / `systemPath` / `pathsToLink` / `variables` / `shellAliases` / `extraInit` | System-wide packages and env | B | brew formulae (Spec #2). Prefer HM `home.packages` for user tools. |
| `environment.shells` | Registers shells in `/etc/shells` | B | — |
| `launchd.user.envVariables` / `launchd.envVariables` | `launchctl setenv` for **GUI apps** (PATH, `SSH_AUTH_SOCK`, …) | W | The `launchctl setenv` advice in `_docs/cursor-mcp.md:112` |
| `launchd.daemons.<n>` (`command`/`script`, `path`, `environment`, `serviceConfig.{UserName,KeepAlive,RunAtLoad,StandardOutPath,WorkingDirectory,…}`) | Boot-time daemons, **no login needed**, wrapped in `wait4path /nix/store` | **S** (n8n, bots, backups) | — |
| `launchd.agents` (`/Library/LaunchAgents`, all users) / `launchd.user.agents` (primary user) | Agents | W | — (HM `launchd.agents` preferred, see below) |
| `launchd.labelPrefix` | Default label prefix (`org.nixos`) | B, cosmetic | — |
| `system.newsyslog.{enable,files}` | Log rotation for daemon logs | **S** | — **master only** (not in 26.05) |
| `system.activationScripts.{preActivation,extraActivation,postActivation}` | Imperative hooks. **Only these three names run**; any other custom name is silently ignored [V `activation-scripts.nix`]. | B | Residual settings.sh items (pmset extras, `chflags nohidden ~/Library`, Dock restart) |
| `system.checks.{verifyMacOSVersion,verifyBuildUsers,verifyNixPath}` + `system.checks.text` (internal) | Pre-activation assertions; you can append your own (e.g. "FileVault state as expected", "hostname matches") | S | — |
| `system.configurationRevision` (`= self.rev or self.dirtyRev or null;`) | `darwin-version --configuration-revision` shows the git commit of each mini | **S** (drift detection across minis), B | — |
| `system.nvram.variables` (internal) | Arbitrary NVRAM | — | used by `startup.chime` |
| `fonts.packages` (`pkgs.nerd-fonts.jetbrains-mono`, `pkgs.nerd-fonts.hack`, `pkgs.fira-code`, …) | Fonts into `/Library/Fonts/Nix Fonts` (rsync) | **W** | 10 `font-*` casks in `brew/Brewfile.88-fonts` |
| `documentation.{enable,man.enable,info.enable,doc.enable}` | Turn off docs to shrink and speed up builds | S | — |
| `nix.gc.{automatic,interval,options}`, `nix.optimise.automatic`, `nix.settings`, `nix.linux-builder.{enable,ephemeral,maxJobs,config}` | GC, dedup, and **a local aarch64-linux builder VM** (build `homeConfigurations."nico@linux"`, Linux images) | S/W | — **All require `nix.enable = true`** (assertions) [V], so they are blocked while Determinate owns Nix (`nix.enable = false`). With Determinate, use `determinateNix.*` / Determinate's own GC. |
| `programs.nh.{enable,flake,clean.*}` | `nh darwin switch` with a closure diff; `clean` needs `nix.enable` | B | the `nix-switch` wrapper. **Master only.** |
| `programs.zsh.*` (nix-darwin, **`enable` defaults to `true`**) | Generates `/etc/zshrc` / `zshenv` / `zprofile` (the live files have known hashes, so there is no conflict [V]) | B | — see Gotcha: `enableGlobalCompInit` |
| `programs.direnv` (+ nix-direnv), `programs.gnupg.agent.{enable,enableSSHSupport}`, `programs._1password`, `programs._1password-gui` | System-level variants | B/W | brew direnv/gnupg/1password. Prefer the HM equivalents (earlier research). Keep the 1Password GUI as a cask, because its browser integration wants `/Applications`. |
| `programs.mas.{enable,packages,update,cleanup}` | Declarative MAS apps outside Homebrew | W | `brew/Brewfile.90-mas` (6 apps). **Master only.** Never on servers (needs App Store sign-in). |
| `programs.devenv` | devenv with shell auto-activation | W | **Master only** |
| `environment.appleDeveloperTools.block` | Stubs `xcrun` / CLT shims | — | **Do not use**: nvim-treesitter needs CLT clang. Master only (added 2026-11-27). |
| `homebrew.taps.*.trusted`, `brews.*.trusted`, `casks.*.trusted` | Homebrew 6 tap trust in the generated Brewfile | B | `just brew-trust` (Spec #2) |
| `homebrew.cargoPackages`, `homebrew.goPackages`, `homebrew.onActivation.{cleanup,autoUpdate,upgrade}`, `homebrew.prefix` (ex-`brewPrefix`) | — | B | parts of `cargo-tools.sh`, `brew-cleanup` (Spec #2) |

### B3. nix-darwin `services.*` worth considering

| Option | Gives | Role | Notes |
|---|---|---|---|
| `services.tailscale.{enable,package,overrideLocalDns}` | `tailscaled` as LaunchDaemon `com.tailscale.tailscaled` (runs before login), MagicDNS resolver `/etc/resolver/ts.net` | **S** (W optional) | Not installed today. **Choose one:** the nixpkgs daemon or the Tailscale.app system extension, not both. Pre-boot FileVault SSH unlock happens before tailscaled (earlier research). |
| `services.openssh` | see B2 | **S** | |
| `services.prometheus-node-exporter` | Metrics endpoint | S, optional | |
| `services.gitlab-runner` / `services.github-runner` | macOS CI runner (Tart VM tests on Apple Silicon) | S, optional | GitLab is your forge for issues (wt-issue) |
| `services.postgresql` / `services.redis` | Local DBs as daemons | S, only if bots need them | n8n defaults to SQLite |
| `services.netbird`, `services.nextdns`, `services.dnsmasq`, `services.wg-quick.interfaces` | VPN, DNS alternatives | S, optional | |
| `services.autossh.sessions`, `services.eternal-terminal` | Persistent reverse tunnels, a roaming shell | S, optional | |
| `services.cachix-agent` | Cachix Deploy agent | S at 3+ minis, alternative to deploy-rs | |
| `services.karabiner-elements`, `services.aerospace`, `services.yabai`, `services.skhd`, `services.sketchybar`, `services.jankyborders` | Key remapping, tiling WM, bar | W, **not used by the repo today** | Only if wanted. Each adds keybindings, so the cheatsheet rule applies. |
| `services.lorri` | Background nix-shell evaluation | — | Superseded by nix-direnv |
| `services.nix-daemon` / `nix-gc` / `nix-optimise` | Nix maintenance | — | require `nix.enable` |

### B4. Home Manager darwin specifics

| Option | Gives | Role | Notes |
|---|---|---|---|
| `launchd.agents.<n>.{enable,config,domain,restartTriggers,waitForNixStore,launcher.*}` | User LaunchAgents with bootout/bootstrap on change, restart on dependency change, store-mount wait | W, S | Replaces `clauth-daemon.sh`. **`domain = "user"`** (boot-time, no login, through the nix-darwin primer daemon `org.nix-community.home.launchd-primer.<user>`) is **HM master only**. |
| `targets.darwin.copyApps.{enable,enableChecks,directory}` / `linkApps` | GUI apps from `home.packages` into `~/Applications/Home Manager Apps` (copies work with Spotlight and Dock) | W | Default on (stateVersion 25.11). The App Management check aborts over SSH, see Gotchas. |
| `targets.darwin.defaults`, `currentHostDefaults`, `search`, `keybindings` | see B1 | W | |
| `targets.darwin.defaults."com.apple.dock".persistent-apps/-others` | HM Dock layout, raw tiles allowed, no Dock restart | W | **HM master only.** Use either this or the nix-darwin option, not both. |
| Fonts from `home.packages` | Copied to `~/Library/Fonts/HomeManager` | W | Alternative to `fonts.packages` |
| `programs.t3code` (`userSettings`, `clientSettings`, `keybindings`, `themes`, `mutable*`) and `programs.t3code.server.{enable,extraArgs,environmentFile}` (master only) | T3 settings merge, and `t3 serve` as a LaunchAgent (`KeepAlive` on crash) | S (server variant), W | Overlaps `t3.sh` (keep imperative for now) and open decision #4 "T3 on the server". The nixpkgs build (0.1.8) lags your nightly cask. |
| `programs.claude-code.mutableSettings` (master) | Deep-merges declared settings into the live `settings.json` | B | Future replacement for the claude.sh copy and `claude-sync` |
| `services.colima` | Colima VMs as LaunchAgents | S | Option for container workloads without Docker Desktop's GUI session (earlier research: Docker Desktop is session-bound) |
| `services.home-manager.autoExpire`, `services.nix-gc` (HM, user profile) | Expire old HM generations, user-level GC | B | Works without `nix.enable` [I], so it is useful with Determinate |
| `programs.git.maintenance` | `git maintenance` via launchd | W | |
| `services.gpg-agent`, `services.ssh-agent`, `services.syncthing`, `programs.rclone` (darwin agents), `services.ollama`, `programs.atuin` daemon agent | Assorted user services | W/S | atuin already has a `[daemon]` block in `zsh/.config/atuin/config.toml` |
| `lib.hm.generators.mkImpureConfigMerger` | Generic "deep-merge static JSON/TOML into a mutable file at activation" helper | B | The pattern behind t3.sh `merge_overlay` and claude.sh. **Master only.** |

---

## Top capabilities ranked (value for this repo)

1. **`services.openssh` + `users.users.<u>.openssh.authorizedKeys` + `programs.ssh.knownHosts`** (S/B). Gives reproducible SSH access to every mini, stable host keys for sops-nix, and no FDA needed to toggle Remote Login.
2. **`networking.hostName/computerName/localHostName` per host** (B). Removes the `settings.sh` `pikachu` default that renames minis.
3. **`power.restartAfterPowerFailure/Freeze` + `power.sleep.computer = "never"` + `networking.wakeOnLan.enable`** (S). This is the 24/7 baseline; verify with `pmset -g`, because failures are silent.
4. **`launchd.daemons` + service users (`users.users`/`knownUsers`) + `system.newsyslog` (master)** (S). n8n and bots run at boot without a login, with logs rotated.
5. **HM `launchd.agents`** (W/S). Replaces `clauth-daemon.sh`; `domain = "user"` (master) covers session-less user jobs.
6. **`security.pam.services.sudo_local.{touchIdAuth,reattach}`** (W). Replaces `touchid-sudo.sh` and drops the brew `pam-reattach` / `/opt/homebrew` coupling.
7. **`system.defaults.dock.persistent-apps/-others`** (W). Replaces dockutil, `dock.sh`, `mkdock.zsh`, revolver and two taps.
8. **`services.tailscale`** (S). Remote access that comes up before login.
9. **`environment.enableAllTerminfo`** (S). Ghostty over SSH works out of the box.
10. **`system.configurationRevision` + custom `system.checks`** (S/B). Shows which commit each mini runs and refuses to activate on wrong preconditions.
11. **`fonts.packages` with `pkgs.nerd-fonts.*`** (W). Replaces 10 font casks.
12. **`networking.applicationFirewall`** (W, and S with care). The firewall is off today and nothing manages it.
13. **`security.sudo.extraConfig`** (S). Allows non-interactive `just deploy`; scope it narrowly.
14. **`launchd.user.envVariables`** (W). Declarative GUI-app env instead of `launchctl setenv`.
15. **HM `targets.darwin.currentHostDefaults`** (W). The only declarative path for the `-currentHost` keys in settings.sh.

Honourable mentions: `system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false` and
`loginwindow.DisableConsoleAccess`/`GuestEnabled = false` (S); `system.keyboard.remapCapsLockToEscape` (W, opt-in);
`programs.nh` (master); `nix.linux-builder` (only with `nix.enable = true`); HM `programs.t3code.server` (master, decision #4).

---

## Risks and gotchas

1. **The Dock is rewritten on every switch.** `persistent-apps` replaces the whole array and
   nix-darwin runs `killall Dock` on every activation that sets any dock option. Manual drags are
   lost on the next switch. On this machine T3 Code (Nightly) and Elgato Wave Link would vanish,
   and tilesize goes from 49 to 40. Removing the option later does **not** restore anything: values
   persist, nix-darwin just stops writing them (true for all `system.defaults`).
2. **Activation order:** `userDefaults` (Dock) runs before `homebrew` (casks), and HM (folders) runs
   in `postActivation`. On a fresh machine the Dock shows "?" tiles for apps and folders that do
   not exist yet. Add a `mkAfter` `killall Dock` in `postActivation`. A missing-app check at eval
   time is impossible under pure flake evaluation.
3. **Type traps:** `wvous-*-corner = 0` fails evaluation (`ints.positive`), so use `1`. Floats must
   be `0.0`. `arrangement` is `date-added`, not `dateadded`. There are no modifier or `no-bouncing`
   options, so use `CustomUserPreferences`.
4. **`/etc/pam.d/sudo_local` is always nix-managed** (`enable` defaults to true). Every host where
   `touchid-sudo.sh` ran aborts its first switch with "Unexpected files in /etc" unless the file is
   moved aside or its hash is added to `knownSha256Hashes`. The current `touchid.nix` also **drops
   pam_reattach**, and the module's reattach line drops `ignore_ssh`.
5. **Root vs user:** `darwin-rebuild` activation runs **as root** (`activate` exits if uid ≠ 0, and
   HOME is `~root`). `system.defaults` user domains run through
   `launchctl asuser <uid> sudo --user=<primaryUser>`. HM runs as the user from `postActivation`.
   Create anything under `$HOME` in HM, never in `system.activationScripts`, or it ends up
   root-owned. **Custom-named `system.activationScripts.<foo>` never run**; only
   `preActivation`/`extraActivation`/`postActivation` do. The old `*UserActivation` names now fail
   an assertion.
6. **Logout and refresh:** some keys only apply after logout (`spaces.spans-displays`, many
   NSGlobalDomain keyboard and trackpad keys, the clock), and neither tool runs
   `activateSettings -u`. Trackpad tap-to-click also needs the `-currentHost` key, which nix-darwin
   cannot write (#1721); use HM `currentHostDefaults` (see issue #1207 thread).
7. **App Management TCC over SSH:** both nix-darwin (`/Applications/Nix Apps`) and HM copyApps
   (`~/Applications/Home Manager Apps`, **on by default with stateVersion 25.11**) abort activation
   when app bundles exist and the session lacks the permission. Over SSH (`just deploy` to a mini)
   that needs "Allow full disk access for remote users". **Keep GUI apps out of Nix on the server**,
   or set `targets.darwin.copyApps.enable = false` there.
8. **Firewall on the server:** `blockAllIncoming = true` blocks every sharing service, including
   **Remote Login and Screen Sharing**, which locks you out of a headless mini. ALF also gates
   incoming connections per application. Nix-store binaries (node for n8n, bots) are ad-hoc signed,
   not Developer-ID signed, so `allowSignedApp` does not cover them. The allow prompt appears on a
   screen nobody watches, and inbound webhooks get dropped [I]. The store path changes on every
   update, so a `socketfilterfw --add/--unblockapp <path>` would have to run again in
   `postActivation` after each switch. Alternatives: firewall off on the server behind NAT and
   Tailscale, with services bound to `127.0.0.1` or the tailnet IP.
9. **GUI-domain agents need a login.** HM `launchd.agents` default to `gui` and `launchd.user.agents`
   load at GUI login. With FileVault on there is no auto-login, so clauth and `t3 service` agents
   do not run after a reboot until someone logs in. `domain = "user"` (HM master) runs at boot but
   without a login Keychain. `system.defaults.loginwindow.autoLoginUser` only works with FileVault
   **off**, and macOS also needs `/etc/kcpassword`, which nix-darwin does not write [I]. Set
   auto-login once in System Settings or with `sysadminctl -autologin`.
10. **`programs.zsh.enable` defaults to `true` in nix-darwin.** Its `/etc/zshrc` runs
    `compinit` (`enableGlobalCompInit` = `enableCompletion` = true) and `bashcompinit` **before**
    your `~/.zshrc`, where zimfw runs compinit again and `90-completions.zsh` runs bashcompinit
    again. That doubles the startup cost. Set `programs.zsh.enableGlobalCompInit = false;` and
    `enableBashCompletion = false;` in base, keeping `enable = true` so PATH setup works.
11. **`users.knownUsers` caveat:** `users.users.nico.shell` (and uid/gid/description) are applied
    **only** for users listed in `knownUsers`. The option docs say "don't add the admin user", and
    a user listed there and later removed from `users.users` gets **deleted**: dscl delete for
    uid > 501, warn-and-skip for ≤ 501. Leave the admin shell to `chsh`. Use `knownUsers` only for
    dedicated service accounts.
12. **`nix.*` maintenance is gated on `nix.enable`.** `nix.gc`, `nix.optimise`, `nix.linux-builder`
    and `programs.nh.clean` assert `nix.enable = true`, which conflicts with the current
    Determinate setup (`nix.enable = false`). Tie this to the installer decision.
13. **Version matrix:** these exist **only on master**, not on 26.05:
    - nix-darwin: `system.newsyslog`, `programs.mas`, `programs.nh`, `programs.devenv`,
      `environment.appleDeveloperTools`, `services.xquartz`, `system.defaults.desktopservices`,
      `keyboard.swapCapsLockAndEscape`/`swapRightCommandAndRightOption`,
      `NSGlobalDomain.NSMenuEnableActionImages`/`AppleReduceDesktopTinting`,
      `loginwindow.HideUserAvatarAndName`.
    - HM: `launchd.agents.<n>.domain`, the `targets.darwin.defaults."com.apple.dock".persistent-*`
      options, `programs.t3code.server`, `programs.claude-code.mutableSettings`,
      `mkImpureConfigMerger`.

    Pinning to `nix-darwin-26.05` / `release-26.05` removes them. `dock.nix` and `pam.nix` are
    identical on both branches.
14. **First switch on fresh hardware:** `just nix-switch` uses `$(hostname -s)`, which is Apple's
    default name until `networking.hostName` has been applied once. Pass the host explicitly in
    bootstrap.
15. **`hosts/pikachu.nix`** sets `hostName = "pikachu"` / `computerName = "Pikachu"`. If this
    MacBook is pikachu, the first switch renames it from "Nico MacBook (2)" / "Nico-MacBook-5".
    That is intended, but make it a conscious step. It also conflicts with `settings.sh`
    `COMPUTER_NAME` (`pikachu`, and `HostName=pikachu.local`) if both stay active.
16. **Clean-up obligations:** removing `pam-reattach`, `dockutil` and `revolver` from the Brewfiles
    touches `brew/docker-exclude`, `brew/linux-exclude`, `zsh/conf.d/80-gnu-generic.zsh` and
    `zsh/functions/update.zsh` (per `brew/AGENTS.md`). Changing targets requires editing **both**
    `justfile` and `Makefile`. Adding a key remap (`system.keyboard.*`, `targets.darwin.keybindings`)
    requires updating `_docs/keybindings.md`.
