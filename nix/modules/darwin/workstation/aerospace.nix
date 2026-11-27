# AeroSpace tiling window manager (decisions log "Window management": try AeroSpace, keep Raycast).
# nix-darwin runs it as the user agent org.nixos.aerospace with the generated TOML below.
# Manual once per Mac: Accessibility permission for AeroSpace, and Raycast's Hyper Key
# (_docs/raycast-hyper-key.md). Cheatsheet: _docs/keybindings.md (AeroSpace) — keep it in sync.
#
# Every binding sits on Hyper (⌃⌥⇧⌘ = Caps Lock via Raycast). AeroSpace's alt defaults would
# collide with NeoVim (Alt+j/k move line), herdr/NeoVim resize (Alt+Shift+hjkl), the zsh Alt
# launchers and Ghostty's macos-option-as-alt; no app here binds all four modifiers. Never bind
# Hyper+. — it is macOS's sysdiagnose chord (man sysdiagnose).
{ lib, ... }:
let
  hyper = key: "cmd-alt-ctrl-shift-${key}";
  workspaces = map toString (lib.range 1 9);
  perWorkspace = f: lib.listToAttrs (map f workspaces);
in
{
  services.aerospace = {
    enable = true;
    settings = {
      config-version = 2;
      # Workspaces 1–9 exist even when empty (config-version 2 no longer infers them from bindings).
      persistent-workspaces = workspaces;

      gaps = {
        inner.horizontal = 8;
        inner.vertical = 8;
        outer.left = 8;
        outer.bottom = 8;
        outer.top = 8;
        outer.right = 8;
      };

      mode.main.binding = {
        # hjkl focus, arrows move — like Ctrl+hjkl in herdr/NeoVim/Zed, one layer up.
        ${hyper "h"} = "focus left";
        ${hyper "j"} = "focus down";
        ${hyper "k"} = "focus up";
        ${hyper "l"} = "focus right";
        ${hyper "left"} = "move left";
        ${hyper "down"} = "move down";
        ${hyper "up"} = "move up";
        ${hyper "right"} = "move right";

        # `\` side by side and `-` stacked, like the split keys in tmux/herdr/Ghostty;
        # a toggles accordion (keeps the orientation).
        ${hyper "backslash"} = "layout h_tiles";
        ${hyper "minus"} = "layout v_tiles";
        ${hyper "a"} = "layout accordion tiles";

        ${hyper "leftSquareBracket"} = "resize smart -50";
        ${hyper "rightSquareBracket"} = "resize smart +50";
        ${hyper "equal"} = "balance-sizes";
        ${hyper "z"} = "fullscreen";

        ${hyper "tab"} = "workspace-back-and-forth";
        # Hyper uses every modifier, so moving windows to workspaces needs a mode instead of Shift.
        ${hyper "m"} = "mode move";
        ${hyper "semicolon"} = "mode service";
      }
      // perWorkspace (n: lib.nameValuePair (hyper n) "workspace ${n}");

      # Hyper+m, then: 1–9 send the window (Shift: and follow it), hjkl move it, Tab sends the
      # workspace to the next monitor; Esc/Enter (or a Caps Lock tap) go back.
      mode.move.binding = {
        h = "move left";
        j = "move down";
        k = "move up";
        l = "move right";
        tab = [
          "move-workspace-to-monitor --wrap-around next"
          "mode main"
        ];
        esc = "mode main";
        enter = "mode main";
      }
      // perWorkspace (
        n:
        lib.nameValuePair n [
          "move-node-to-workspace ${n}"
          "mode main"
        ]
      )
      // perWorkspace (
        n:
        lib.nameValuePair "shift-${n}" [
          "move-node-to-workspace --focus-follows-window ${n}"
          "mode main"
        ]
      );

      # Hyper+; — AeroSpace's service mode, with plain hjkl for join-with.
      mode.service.binding = {
        esc = [
          "reload-config"
          "mode main"
        ];
        r = [
          "flatten-workspace-tree"
          "mode main"
        ];
        f = [
          "layout floating tiling"
          "mode main"
        ];
        backspace = [
          "close-all-windows-but-current"
          "mode main"
        ];
        h = [
          "join-with left"
          "mode main"
        ];
        j = [
          "join-with down"
          "mode main"
        ];
        k = [
          "join-with up"
          "mode main"
        ];
        l = [
          "join-with right"
          "mode main"
        ];
      };
    };
  };

  # macOS settings AeroSpace needs (its guide, findings §11). Only these live here — the rest of
  # Mission Control and the desktop is in dock.nix and ui.nix.
  system.defaults = {
    # "Displays have separate Spaces" off: one Space spans all displays (takes effect after logout).
    spaces.spans-displays = true;
    # Mission Control groups windows by app; without it AeroSpace's hidden windows shrink every
    # thumbnail. Overrides dock.sh's `expose-group-apps false`.
    dock.expose-group-apps = true;
    WindowManager = {
      GloballyEnabled = false; # Stage Manager off
      # macOS's own tiling (drag to an edge or the menu bar, hold Option) fights AeroSpace.
      EnableTilingByEdgeDrag = false;
      EnableTopTilingByEdgeDrag = false;
      EnableTilingOptionAccelerator = false;
    };
  };
}
