# Raycast Hyper Key — manual setup

Caps Lock becomes **Hyper** (⌃⌥⇧⌘ = Ctrl+Option+Shift+Cmd); tapped on its own it sends
**Escape**. The AeroSpace window bindings sit on Hyper (`_docs/keybindings.md` → AeroSpace,
`nix/modules/darwin/workstation/aerospace.nix`). Decided in
`_planning/nix-research/findings-2026-11-27.md` (§11, decisions log "Caps Lock" / "Hyper key").

Do this once per Mac, after Raycast is installed (Homebrew cask) and before relying on AeroSpace.

## Why this is not in Nix

- **Raycast has no declarative config.** Its settings live in Raycast's own database
  (encrypted, findings §11), not in a `defaults` domain that nix-darwin or Home Manager could
  write. The only way out is **Export Settings & Data**, an encrypted `.rayconfig` file. That works as
  a backup but cannot be used as config.
- **`system.keyboard.*` cannot express Hyper.** nix-darwin's key remapping (`hidutil`
  `UserKeyMapping`) maps one key to one other key, so it has no "Caps Lock = four modifiers". It
  also re-applies its mapping at every boot, which would fight Raycast's own remap. Nix therefore
  leaves Caps Lock alone: **never set `system.keyboard.remapCapsLock*` or `userKeyMapping`**.
- **Karabiner-Elements** would be declarative, but nix-darwin's module is outdated (nixpkgs 15.7 vs
  upstream 17.0, nix-darwin #1041). It stays the fallback, as a cask, if Raycast's Hyper Key ever stops
  working. Never run both: Raycast's manual notes that Karabiner's virtual keyboard grabs the key
  before Raycast sees it.

## Steps

1. **Raycast → Settings (⌘,) → Keyboard → Hyper Key**: choose **Caps Lock**.
2. Turn on **Include Shift (⇧)**. Hyper is then ⌃⌥⇧⌘. Without it Hyper is only ⌃⌥⌘, and no AeroSpace
   binding fires, because they all need Shift as well.
3. **Quick Press**: choose **Trigger Escape**. A tap on Caps Lock is Escape (NeoVim; it also leaves the
   AeroSpace move/service modes).
4. **Secure Input Compatibility** (same Settings → Keyboard page): turn it **on**.
   - Some apps enable macOS Secure Input, for example password fields, 1Password, or a terminal with
     Secure Keyboard Entry. While it is active, the Hyper Key normally stops working and Raycast
     shows a "Hyper Key unavailable" HUD.
   - With the option on, Raycast's *own* Hyper shortcuts keep working. **AeroSpace bindings still
     pause** until Secure Input ends, because other apps' Hyper shortcuts don't fire during Secure
     Input. If a window binding seems dead, check for a focused password field first.
   - Trade-off: while the option is on, Right Control is reserved for the Hyper Key, so you can't use it
     in your own shortcuts.
5. **Raycast → Settings → Window Management**: remove the hotkey from every window-management
   command, and leave **System Spaces Shortcuts** off. AeroSpace owns window layout (decisions
   log "Window management": try AeroSpace, keep Raycast).
6. Check that none of Raycast's own Hyper hotkeys (shown with ✦) use an AeroSpace key:
   `h` `j` `k` `l`, the arrow keys, `1`–`9`, `Tab`, `m`, `;`, `\`, `-`, `a`, `[`, `]`, `=`, `z`.
   Reassign any that do. Never bind Hyper+`.`: that is macOS's sysdiagnose chord.
7. **AeroSpace needs the Accessibility permission**, a separate manual step:
   1. Open **System Settings → Privacy & Security → Device Control and Data Access**. On macOS 26
      and older this pane is called **Accessibility**.
   2. Turn on AeroSpace. macOS prompts the first time the agent starts. It runs from the Nix store
      (`org.nixos.aerospace`; nix-darwin also copies it to `/Applications/Nix Apps`).
   3. Expect the prompt again after an AeroSpace update, when the binary changes.

## Verify

- In Settings → Keyboard, click the green dot next to the Hyper Key. The **Hyper Key Diagnostic**
  panel should show **Active**, Caps Lock as the bound key, and no conflicts. ↻ restarts the Hyper
  Key without quitting Raycast.
- Press Hyper+`2`. AeroSpace switches to workspace 2, and the menu bar icon shows `2`.
- Tap Caps Lock in a text field. It should send Escape, not toggle caps.

On pikachu this is most likely set up already. `hidutil` showed Caps Lock remapped to F20 on the
internal keyboard and the Keychron K17 Max (findings §11). Steps 2–4 are still worth checking. Raycast
applies the Hyper Key to each keyboard separately; switching it off restores Caps Lock on all of them.

## Backup

Raycast → **Export Settings & Data** writes an encrypted `.rayconfig`. The passphrase must be at
least 8 characters and is set on first export or under Settings → Advanced → Export. Keep the file
out of this repo. The export covers "Settings, Aliases & Hotkeys". The manual does not say whether
the Hyper Key setting is part of it, so re-check the steps above after an import.

Sources: [Raycast manual — Hyper Key](https://manual.raycast.com/hyper-key),
[Window Management](https://manual.raycast.com/window-management),
[Import & Export](https://manual.raycast.com/import-export).
