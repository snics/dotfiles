# `_macOS/settings.sh` lines 1–308 → nix-darwin, per-setting audit

Date: 2026-11-27. Scope: header/guards, General UI/UX (including the computer name), Appearance,
Window Manager, Siri & Privacy, Control Center / menu bar, trackpad/keyboard/input (including
herdr's Ctrl+Space hotkeys), Energy, Screen.

Evidence base:
- **nix-darwin source**, read locally from shallow clones of `master` @ `594c680` (2026-11-27) and
  `nix-darwin-26.05` @ `d31953c` (2026-10-23): `modules/system/defaults/*.nix`,
  `defaults-write.nix`, `activation-scripts.nix`, `power/*.nix`, `networking/default.nix`,
  `time/default.nix`, `system/startup.nix`, `system/nvram.nix`. Also home-manager `master`,
  `modules/targets/darwin/user-defaults/`.
- **Live state of this Mac** (MacBookPro18,2, macOS 27.2.1 build 26B131), read with `defaults read`,
  `defaults read-type`, `defaults -currentHost read`, `pmset -g` / `-g custom` / `-g cap`,
  `scutil --get`, `sysadminctl -screenLock status` and `nvram`. Read-only: nothing was written.
- **nix-darwin issues and PRs:** #518, #705, #899, #908, #1049, #1207, #1378, #1475, #1485, #1721,
  #1850 and PR #1501, #1767. **Apple support pages** for macOS 27 Appearance and Desktop & Dock.
  **Eclectic Light** on Tahoe appearance and on quarantine.

Tags: **[V]** verified on this Mac or in source. **[I]** inference or unverified report.
**DRIFT** means this Mac's live value differs from what the script writes. nix-darwin re-applies
every value on every `darwin-rebuild switch`, so copying a drifted value over would undo the user's
later choice on every rebuild.

Mapping abbreviations: `NSG` = `system.defaults.NSGlobalDomain`, `CUP` =
`system.defaults.CustomUserPreferences`, `CSP` = `system.defaults.CustomSystemPreferences`,
`postAct` = `system.activationScripts.postActivation.text`, `preAct` =
`system.activationScripts.preActivation.text`, `HM-ch` = home-manager
`targets.darwin.currentHostDefaults`, `HM-d` = home-manager `targets.darwin.defaults`.
"26.05" = branch `nix-darwin-26.05`.

---

## 0. Header / guards (L1–46)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 22 | `set -uo pipefail` (deliberately no `-e`, best-effort) | n/a | **The opposite holds in nix-darwin:** the activate script runs under `set -e; set -o pipefail` [V `activation-scripts.nix`] | design note | – | Any failing command aborts the rest of activation (launchd, power, nvram, homebrew, HM). Guard every custom line with `\|\| true`. Native options can fail too: `universalaccess.*` without Full Disk Access, `nvram` in VMs. |
| 27–30 | `uname` Darwin guard | n/a | not needed (darwin-only output) | drop | – | |
| 32–33 | `sw_vers` echo | n/a | – | drop | – | |
| 36 | quit System Settings before writing | still needed [I]: System Settings writes its cached prefs back when it quits | `preAct = ''pkill -x "System Settings" \|\| true'';` | keep (change mechanism) | base | nix-darwin does not do this. `preActivation` runs before the `defaults` and `userDefaults` steps. `pkill` returns 1 when nothing matches, so `\|\| true` is mandatory under `set -e`. |
| 41–43 | `sudo -v` prompt | n/a | `darwin-rebuild switch` already requires root (since #1341) | drop | – | |
| 46 | sudo keep-alive loop | n/a | – | drop | – | |

## 1. General UI/UX (L52–133)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 53 | `COMPUTER_NAME` default `pikachu` | n/a | per host in `hosts/<h>.nix` | **drop the default** | base | Dangerous: `just all` on a mini renames it to pikachu (already noted in planning). |
| 54 | `scutil --set ComputerName` | works [V] | `networking.computerName` (native, runs `scutil` in the `networking` activation step) | keep | base (per host) | This Mac currently has `Nico MacBook (2)` [V]. `hosts/pikachu.nix` says "Pikachu" and the script says "pikachu", so the two flap. |
| 55 | `scutil --set HostName "<n>.local"` | works, but `.local` is the wrong value [I] | `networking.hostName = "<n>";` | **change value** (no `.local`) | base | `.local` belongs to Bonjour (LocalHostName). A plain name gives stable `hostname`, SSH and Tailscale names. On this Mac HostName is `Nicos MacBook` (with a space) [V]. |
| 56 | `scutil --set LocalHostName` | works | `networking.localHostName` (defaults to `hostName`) | keep (implicit) | base | Bonjour conflicts auto-rename it (this Mac shows `Nico-MacBook-5` [V]), and nix re-sets it on the next switch. |
| 57 | SMB `NetBIOSName` | works | `system.defaults.smb.NetBIOSName` (native, written as root) | drop unless SMB sharing is used | server (optional) | NetBIOS names are at most 15 characters. On this Mac it is `Nico-MacBook-5`, so the script value was never kept [V]. |
| 60 | `nvram SystemAudioVolume=" "` (mute boot chime) | **obsolete**. `SystemAudioVolume` is the output volume (`%80` on this Mac [V]). On Apple Silicon and T2 Macs, `StartupMute` controls the chime, and it is unset here, so the chime still plays [V] | `system.startup.chime = false;` (native, writes `nvram StartupMute=%01`) | change mechanism | workstation | Keep it out of VM hosts: `nvram` can fail there, and under `set -e` that aborts activation. Removing the option does not revert the value. |
| 63 | `NSTableViewDefaultSizeMode 2` (sidebar icons medium) | works; the setting is "Sidebar icon size" in macOS 27 Appearance | `NSG.NSTableViewDefaultSizeMode = 2` | drop (Medium is the macOS default [I]) | workstation | nix docs say the default is 3. That is unverified, so keep it if in doubt. |
| 67 | `AppleShowScrollBars Always` | works [V] (Appearance → Show scroll bars) | `NSG.AppleShowScrollBars = "Always"` | keep | workstation | Apps must be relaunched. |
| 70 | `NSUseAnimatedFocusRing false` | works [I] | `NSG.NSUseAnimatedFocusRing = false` | keep | workstation | |
| 73 | `NSWindowResizeTime 0.001` | works for sheets and resize animation [I] | `NSG.NSWindowResizeTime = 0.001` (must be a float, not a string) | keep (low value) | workstation | |
| 77 | `NSWindowShouldDragOnGesture` (Ctrl+Cmd drag) | works [V] (value present) | `NSG.NSWindowShouldDragOnGesture = true` | keep | workstation | Takes effect after logout or app relaunch. |
| 80 | `NSNavPanelExpandedStateForSaveMode` | works | `NSG.NSNavPanelExpandedStateForSaveMode = true` | keep | workstation | |
| 81 | `NSNavPanelExpandedStateForSaveMode2` | works | `NSG.NSNavPanelExpandedStateForSaveMode2 = true` | keep | workstation | |
| 84 | `PMPrintingExpandedStateForPrint` | works | `NSG.PMPrintingExpandedStateForPrint = true` | keep (low value) | workstation | |
| 85 | `PMPrintingExpandedStateForPrint2` | works | `NSG.PMPrintingExpandedStateForPrint2 = true` | keep (low value) | workstation | |
| 88 | `NSDocumentSaveNewDocumentsToCloud false` | works [V] | `NSG.NSDocumentSaveNewDocumentsToCloud = false` | keep | workstation | |
| 91 | PrintingPrefs `"Quit When Finished"` | works [V] (value present) | `CUP."com.apple.print.PrintingPrefs"."Quit When Finished" = true` | keep (low value) | workstation | |
| 94 | `LSQuarantine false` | effect unverified on 15.4+/26/27. Quarantine is now decided per app (`LSFileQuarantineEnabled`) and by CoreTypes exceptions (Eclectic Light, 2025-12). Gatekeeper was tightened in 15.x | `system.defaults.LaunchServices.LSQuarantine = false` (native) | **drop** | – (never server) | Weakens security for unclear benefit. Currently `false` on this Mac. |
| 97 | `lsregister -kill …` | **broken**: `-kill` was removed (27.2.1 help lists `-delete`, `-gc`, `-r`, `-f`, `-all` and no `-kill`) [V] | none; only an activation script | drop | – | A one-off maintenance task. If ever needed: `lsregister -gc` or `-r -f -all u,l,s`. |
| 100 | `com.apple.systempreferences NSQuitAlwaysKeepsWindows false` | **wrong domain**: it only affects System Settings' own windows. The domain is sandboxed and container-protected (`defaults read` says "Domain not found"; the container gives "Operation not permitted") [V] | (would be `CUP`) | drop | – | The system-wide setting is "Close windows when quitting an application" (`NSG NSQuitAlwaysKeepsWindows=false`), which is already the macOS default [I]. |
| 103 | `NSDisableAutomaticTermination true` | works | `NSG.NSDisableAutomaticTermination = true` | keep | workstation | |
| 106 | `com.apple.helpviewer DevMode` | **obsolete**: Help Viewer is sandboxed and the domain is unreadable [V]. Key ignored [I] | (would be `CUP`) | drop | – | |
| 109 | loginwindow `AdminHostInfo HostName` | works [V] (value present). Visible only at the loginwindow clock, not at the FileVault pre-boot screen | `CSP."/Library/Preferences/com.apple.loginwindow".AdminHostInfo = "HostName";` (full path required: `CSP` runs as root, and a bare domain would land in `/var/root`) | keep (optional) | workstation | Useless on a headless server. |
| 112 | `NSAutomaticCapitalizationEnabled false` | works [V] | `NSG.NSAutomaticCapitalizationEnabled = false` | keep | workstation | |
| 115 | `NSAutomaticDashSubstitutionEnabled false` | works [V] | `NSG.NSAutomaticDashSubstitutionEnabled = false` | keep | workstation | |
| 118 | `NSAutomaticPeriodSubstitutionEnabled false` | works [V] | `NSG.NSAutomaticPeriodSubstitutionEnabled = false` | keep | workstation | |
| 121 | `NSAutomaticQuoteSubstitutionEnabled false` | works [V] | `NSG.NSAutomaticQuoteSubstitutionEnabled = false` | keep | workstation | |
| 124 | `NSAutomaticSpellingCorrectionEnabled false` | works [V] | `NSG.NSAutomaticSpellingCorrectionEnabled = false` | keep | workstation | **Gap:** also add `NSG.NSAutomaticInlinePredictionEnabled = false` (inline predictive text since Sonoma; native in 26.05). |
| 130 | symbolichotkeys **60** (Ctrl+Space, previous input source) disabled | the write works (60 is disabled [V]) | **Not via `CUP` or `HM-d`:** both write `AppleSymbolicHotKeys` as one whole dict and replace every other entry. Use `postAct` with `defaults write … -dict-add` as the user plus `activateSettings -u`, or let Nix own the full dict | **drop** | – | **The rationale is gone.** herdr moved to the `ctrl+b` prefix (`herdr/.config/herdr/config.toml`: Ctrl+Space "never reaches Ghostty even with the input-source switcher disabled", Ghostty #3403). This Mac has **two** keyboard layouts and `AppleFnUsageType=0` [V], so there is currently **no** keyboard shortcut to switch layouts. |
| 132 | symbolichotkeys **61** (Ctrl+Opt+Space, next input source) disabled | same | same | **drop** | – | The live dict has 27 customised entries [V]: 64/65 (Spotlight, presumably for a launcher), 28–31 and 184 (screenshots), 52 (Dock), 164 and others. A partial declarative dict would silently re-enable them all. |

## 2. Appearance / Dark Mode (L139–153)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 140 | `AppleInterfaceStyle Dark` | works [V], but only after logout (#1207) | `NSG.AppleInterfaceStyle = "Dark"` (already in `system-defaults.nix`) | keep | workstation (harmless in base) | To go back to light mode you must run `defaults delete -g AppleInterfaceStyle` by hand. |
| 143 | `universalaccess reduceTransparency false` | works, but **DRIFT**: live value is **`true`** [V] (Reduce Transparency switches off Liquid Glass in Tahoe+) | `system.defaults.universalaccess.reduceTransparency` | **change to `true` or drop** (ask user) | workstation | The `universalaccess.*` writes need Full Disk Access for the terminal. On Tahoe you may have to remove and re-add the terminal (#1049). A failure aborts activation (`set -e`). |
| 146 | `AppleReduceDesktopTinting true` | key still meaningful [I]. In macOS 27 the UI reads "Tint window background with wallpaper color" (Apple support page). **DRIFT**: key absent here, so tinting is on | `NSG.AppleReduceDesktopTinting = true` (**master only**). On 26.05: `CUP.NSGlobalDomain.AppleReduceDesktopTinting = true` | ask user | workstation | Boolean is inverted: true means no tinting. |
| 149 | `com.apple.Accessibility ReduceMotionEnabled true` | **DRIFT**: live value is `0` (integer) [V] | `CUP."com.apple.Accessibility".ReduceMotionEnabled = 1` | ask user (live state: off) | workstation | Mirror of the next row. Write both or neither. |
| 150 | `universalaccess reduceMotion true` | **DRIFT**: key absent [V] | `system.defaults.universalaccess.reduceMotion` | ask user | workstation | Needs Full Disk Access (see L143). |
| 153 | `AppleActionOnDoubleClick Maximize` | works. Since macOS 15 the values are Fill/Zoom(=`Maximize`)/Minimize/No Action (macOS 27 support page). Key absent here [V] | `CUP.NSGlobalDomain.AppleActionOnDoubleClick = "Maximize"` (no native option) | drop (Zoom is presumably the default [I]), or set `"Fill"` if that is what was meant | workstation | The comment "instead of minimize" is wrong: Minimize was never the default. |

## 3. Window Manager / Stage Manager (L159–170)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 160 | `WindowManager GloballyEnabled false` | works [V] | `system.defaults.WindowManager.GloballyEnabled = false` | keep (cheap guard against an accidental Control Center toggle) | workstation | Same as the default. |
| 163 | `EnableStandardClickToShowDesktop true` | works [V] (stored as integer `1`) | `…WindowManager.EnableStandardClickToShowDesktop` | drop (the comment itself says it is the default) | workstation | Most power users set `false` ("Only in Stage Manager"). Ask. |
| 166 | `EnableTiledWindowMargins false` | works [V] | `…WindowManager.EnableTiledWindowMargins = false` | keep | workstation | **Gap:** decide on `EnableTilingByEdgeDrag` and `EnableTopTilingByEdgeDrag` if a tiling tool is used (both native). |
| 169 | `StandardHideWidgets true` | **DRIFT**: live value is `false` (widgets shown) [V] | `…WindowManager.StandardHideWidgets` | ask user | workstation | |
| 170 | `StageManagerHideWidgets true` | **DRIFT**: live value is `false` [V] | `…WindowManager.StageManagerHideWidgets` | drop (no effect while Stage Manager is off) | – | |

## 4. Siri & Privacy (L176–193)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 177 | `com.apple.Siri StatusMenuVisible false` | key present (0) [V]. On Tahoe+, menu bar items are managed through ControlCenter customisation [I] | `CUP."com.apple.Siri".StatusMenuVisible = false` | keep | base | |
| 178 | `Siri UserHasDeclinedEnable true` | **key absent** [V], so obsolete [I] | `CUP` | drop | – | |
| 179 | `Siri VoiceTriggerUserEnabled false` | works (0) [V] | `CUP."com.apple.Siri".VoiceTriggerUserEnabled = false` | keep | base | |
| 180 | `assistant.support "Assistant Enabled" false` | works (0) [V]. Siri is off and Apple Intelligence is untouched | `CUP."com.apple.assistant.support"."Assistant Enabled" = false` | keep | base | Important on the server: no Siri prompts. |
| 183 | `"Siri Data Sharing Opt-In Status" 2` | **key absent** [V]. The setting is now Privacy & Security → Analytics → "Improve Siri & Dictation", stored elsewhere [I] | `CUP` | drop, add to manual checklist | base (manual) | |
| 186 | `com.apple.Spotlight SiriSuggestionsEnabled false` | **key absent** [V], obsolete | `CUP` | drop | – | Spotlight categories are covered in the Spotlight section (another agent). |
| 187 | `com.apple.Siri SuggestionsEnabled false` | **key absent** [V] | `CUP` | drop | – | |
| 190 | `AdLib allowApplePersonalizedAdvertising false` | **ineffective**: live value is `1`, with `personalizedAdsMigrated=1`, so `adprivacyd` and the Apple Account own it [V] | `CUP` | drop, add to manual checklist (Privacy & Security → Apple Advertising) | – | |
| 191 | `AdLib forceLimitAdTracking true` | **key absent** [V]. An iOS-era restriction key | `CUP` | drop | – | |
| 193 | note: Apple Intelligence stays enabled | n/a | – | keep as a comment | – | |

## 5. Control Center / menu bar (L199–205)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 200 | `controlcenter "NSStatusItem Visible Battery" true` | **wrong key for the stated intent**: it controls whether the icon is *visible*, not the *percentage*. ControlCenter rewrites `NSStatusItem Visible*` itself (live value `0` despite the script; Tahoe has `MenuBarCustomizationState`) [V] | Replace with `system.defaults.controlcenter.BatteryShowPercentage = true` (native, writes `~user/Library/Preferences/ByHost/com.apple.controlcenter` by path, without the UUID), or `HM-ch."com.apple.controlcenter".BatteryShowPercentage` (real `-currentHost`) | **change** | workstation (laptops only) | `BatteryShowPercentage` is absent on this Mac. Reported working on macOS 15 (#1207); unverified on 26/27 [I]. |
| 203 | `menuextra.clock ShowDayOfWeek true` | works [V] | `system.defaults.menuExtraClock.ShowDayOfWeek = true` | keep | workstation | |
| 204 | `menuextra.clock ShowDate 0` | works, but **the comment says "hide date" while 0 means "When space allows"**. Never is 2 (nix-darwin `clock.nix`) | `…menuExtraClock.ShowDate = 2` (if hiding was meant) | **change value or fix the comment** | workstation | |
| 205 | `menuextra.clock ShowAMPM true` | works [V]. Only matters with a 12-hour clock (locale is en_US here) | `…menuExtraClock.ShowAMPM = true` | keep (personal) | workstation | **Gap:** for a 24-hour clock, use `NSG.AppleICUForce24HourTime` and `menuExtraClock.Show24Hour` (both native). |

## 6. Trackpad, mouse, keyboard, input (L211–254)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 212 | BT trackpad `Clicking true` | works, but **the script writes only the Bluetooth domain**. The built-in `com.apple.AppleMultitouchTrackpad Clicking` is **0** here [V] | `system.defaults.trackpad.Clicking = true` (native, writes **both** domains, which fixes the gap) | keep | workstation | Needs `activateSettings -u` **run as the user** or a logout. Run as root it resets trackpad settings (#1485, #1207). |
| 213 | `-currentHost -g com.apple.mouse.tapBehavior 1` | works [V] | **not native** (no ByHost support, #1721). Use `HM-ch.NSGlobalDomain."com.apple.mouse.tapBehavior" = 1` [I: `NSGlobalDomain` as an import domain], or `postAct` with `defaults -currentHost write -g …` as the user | keep | workstation | Per #1207, needed so that System Settings shows tap-to-click as on. ByHost values **shadow** the any-host `-g` values nix-darwin writes. |
| 214 | `-g com.apple.mouse.tapBehavior 1` | works [V] | `NSG."com.apple.mouse.tapBehavior" = 1` | keep | workstation | |
| 217 | BT `TrackpadCornerSecondaryClick 2` | works, but the built-in domain is **0** here [V]. Bottom-right click conflicts with the two-finger click in L218 (System Settings offers one choice) | `system.defaults.trackpad.TrackpadCornerSecondaryClick = 2` | **drop** (pick one secondary click: the live effective one is two-finger) | workstation | |
| 218 | BT `TrackpadRightClick true` | works (both domains are 1) [V] | `system.defaults.trackpad.TrackpadRightClick = true` | keep | workstation | |
| 219 | `-currentHost -g trackpadCornerClickBehavior 1` | works [V] (ByHost has 1) | native `NSG."com.apple.trackpad.trackpadCornerClickBehavior"` writes **any-host**, not ByHost. ByHost needs `HM-ch` | drop with L217 | – | On cleanup, `defaults -currentHost delete -g com.apple.trackpad.trackpadCornerClickBehavior` once, or the stale ByHost value keeps shadowing. |
| 220 | `-currentHost -g trackpad.enableSecondaryClick true` | works [V] | `NSG."com.apple.trackpad.enableSecondaryClick"` (any-host), or `HM-ch` | drop (true is the default) | – | |
| 223 | built-in `TrackpadThreeFingerDrag true` | **DRIFT**: live value is `false` in both domains, and three-finger swipes are `2` [V] | `system.defaults.trackpad.TrackpadThreeFingerDrag` (writes both domains) | ask user | workstation | If kept, also set `TrackpadThreeFingerHorizSwipeGesture = 0`, `TrackpadThreeFingerVertSwipeGesture = 0` and the four-finger gestures to `2`, as System Settings does. Otherwise the gestures collide. Needs `activateSettings -u`. |
| 226 | `com.apple.swipescrolldirection true` (natural) | **DRIFT**: live value is **`false`** [V] | `NSG."com.apple.swipescrolldirection"` | **change to `false`** (or ask) | workstation | Applies to mouse and trackpad together. Needs `activateSettings -u` or a logout (#1475). |
| 229 | `AppleKeyboardUIMode 3` | 3 is the pre-Sonoma value. Sonoma+ uses **2**, and System Settings wrote 2 on this Mac [V] (nix-darwin #1378, PR #1501) | `NSG.AppleKeyboardUIMode = 2` | **change value** | workstation | |
| 232 | `universalaccess closeViewScrollWheelToggle true` | works [V] | `system.defaults.universalaccess.closeViewScrollWheelToggle = true` | keep | workstation | Needs Full Disk Access (see L143). |
| 233 | `universalaccess HIDScrollZoomModifierMask 262144` (Ctrl) | works [V] | `CUP."com.apple.universalaccess".HIDScrollZoomModifierMask = 262144` | keep (probably the default modifier [I]) | workstation | Needs Full Disk Access. |
| 235 | `universalaccess closeViewZoomFollowsFocus true` | works [V] | `system.defaults.universalaccess.closeViewZoomFollowsFocus = true` | keep | workstation | |
| 238 | `ApplePressAndHoldEnabled false` | works [V] | `NSG.ApplePressAndHoldEnabled = false` | keep | workstation | OK, because umlauts come from the custom layout. |
| 241 | `KeyRepeat 1` | works [V] (below the UI minimum of 2) | `NSG.KeyRepeat = 1` | keep | workstation | Needs a logout. |
| 242 | `InitialKeyRepeat 10` | works [V] (below the UI minimum of 15) | `NSG.InitialKeyRepeat = 10` | keep | workstation | Needs a logout. |
| 245 | `AppleLanguages (en, de)` | **DRIFT**: live value is `("en-US", "en")` [V] | `CUP.NSGlobalDomain.AppleLanguages = [ … ]` | drop (Setup Assistant choice; macOS migrates the schema, `AppleLanguagesSchemaVersion`) | – | If kept, use the current form and expect to log out. |
| 246 | `AppleLocale en_GB@currency=EUR` | **DRIFT**: live value is `en_US@currency=eur;rg=dezzzz` (the modern form with a region override) [V] | `CUP.NSGlobalDomain.AppleLocale` | drop | – | The format the script writes is legacy. |
| 247 | `AppleMeasurementUnits Centimeters` | works [V] | `NSG.AppleMeasurementUnits = "Centimeters"` | keep | base | **Gap:** add `NSG.AppleTemperatureUnit = "Celsius"`. It is unset, and the en_US locale implies Fahrenheit [I]. |
| 248 | `AppleMetricUnits true` | works [V] (stored as a boolean) | `NSG.AppleMetricUnits = 1` (the nix enum is int 0 or 1) | keep | base | |
| 251 | loginwindow `showInputMenu true` | works [V] (value present) | `CSP."/Library/Preferences/com.apple.loginwindow".showInputMenu = true;` | keep | workstation | Useful with two layouts. **Gap:** the custom `US-with-German-Umlauts.bundle` sits in `/Library/Keyboard Layouts` and is not tracked in the repo. |
| 254 | `systemsetup -settimezone Europe/Berlin` | works | `time.timeZone = "Europe/Berlin";` (native; activation fails on an invalid name) | keep on the **server**. On laptops leave it `null` | server (base with `mkDefault`) | This laptop has `com.apple.timezone.auto Active=1` [V]. A fixed timezone fights automatic timezone while travelling. |

## 7. Energy (L260–282)

Live on this MBP: AC sleep 0, battery sleep 10, displaysleep 15, womp AC 1 and battery 0, standby 1,
powernap 1. `lidwake`, `autorestart` and `standbydelay` are **absent** from `pmset -g` and
`pmset -g cap` [V].

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 261 | `pmset -a lidwake 1` | **Intel-only**. Not listed on Apple Silicon [V], and PR #1767 also calls it Intel-only. Its default was 1 anyway | `postAct` only | drop | – | |
| 264 | `pmset -a autorestart 1` | not supported on laptops: stored in PowerManagement.plist but not exposed by `pmset -g` [V]. On a desktop mini it is supported [I] | `power.restartAfterPowerFailure = true;` (native, through `systemsetup -setRestartPowerFailure`) | **move to server** | server | Essential for a 24/7 mini. Check it with `systemsetup -getrestartpowerfailure`, because nix discards errors and `systemsetup` exits 0 even on failure [V]. |
| 267 | `systemsetup -setrestartfreeze on` | the command exists on 27 [V]. Apple Silicon support unverified [I] | `power.restartAfterFreeze = true;` | keep | base | Silent on failure (stderr goes to `/dev/null`). |
| 270 | `pmset -a displaysleep 15` | works [V] | native `power.sleep.display = 15` **sets only one power source** (#1850: `systemsetup` has no source selector). Use `postAct = ''pmset -a displaysleep 15'';` | keep (`pmset` in `postAct`) | workstation 15, server ~10 | |
| 273 | `pmset -c sleep 0` (never sleep on AC) | works [V] | `postAct` only (`pmset -c`) | keep | workstation | |
| 276 | `pmset -b sleep 10` | works [V] (fails without a battery) | `postAct`, guarded with `pmset -g batt \| grep -q InternalBattery` | keep | workstation (laptops) | |
| 279 | `pmset -a standbydelay 86400` | **Intel-only**. Absent on Apple Silicon [V], where `standby` has no configurable delay (pmset(8), CIS benchmark) | `postAct` only | drop | – | |
| 282 | `systemsetup -setcomputersleep Off` | **contradicts L276**, and `systemsetup` changes only the *current* power source (#1850). The result therefore depends on whether the laptop was charging during the run (battery is still 10 here) [V] | `power.sleep.computer = "never";` | drop on the workstation. **Server:** keep (a desktop has only AC, so the single source is unambiguous) | server | |

**Server energy gaps** (not in the script): `powernap 0`, `tcpkeepalive 1`, `disksleep 0` (through
`pmset -a`, because nix-darwin has no options for them), and `womp 1` through
`networking.wakeOnLan.enable = true` (native, `systemsetup -setWakeOnNetworkAccess`). The planning
doc says `womp` needs an activation script; `networking.wakeOnLan.enable` covers it. Also consider
`system.defaults.loginwindow.autoLoginUser` if FileVault ends up off, and PR #1767 (power rewrite by
source, still open), which would replace most of the `pmset` lines above.

## 8. Screen (L288–306)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Rec. | Role | Notes |
|---|---|---|---|---|---|---|
| 289 | `screensaver askForPassword 1` | **broken / ineffective**. The defaults say 1/0, but `sysadminctl -screenLock status` reports **"delay is 300 seconds"** [V]. This has been gone since about 10.13 (#908, mathiasbynens #922) | native `system.defaults.screensaver.askForPassword` exists but is **equally ineffective** (#1207: "we'll need to remove … use sysadminctl") | **change mechanism**: one-time `sysadminctl -screenLock immediate -password -` (interactive) in bootstrap, or a configuration profile (`com.apple.screensaver` payload) | base (incl. server, critical with auto-login) | **This is a security issue: the script claims "immediately", but the lock actually comes after 5 minutes.** |
| 290 | `screensaver askForPasswordDelay 0` | same | same | same | base | |
| 293 | `mkdir ~/Documents/Screenshots` | n/a | `home.file."Documents/Screenshots/.keep".text = "";` (HM), or `home.activation` | keep | workstation | nix-darwin does not create the directory. |
| 294 | `screencapture location …/Documents/Screenshots` | works [V] | `system.defaults.screencapture.location = "/Users/<u>/Documents/Screenshots";` | keep | workstation | Use an absolute path from `config.users.users.<u>.home`. nix-darwin shell-quotes the value, so a `~` is stored literally and never expanded. A `~` in a `CUP` *domain path* resolves to `/var/root` (#899). |
| 297 | `screencapture type png` | works (png is the default) | `…screencapture.type = "png"` | drop (default) | – | |
| 300 | `screencapture disable-shadow true` | works [V] | `…screencapture.disable-shadow = true` | keep | workstation | |
| 303 | `screencapture show-thumbnail false` | **DRIFT**: key absent, so the thumbnail is shown [V] | `…screencapture.show-thumbnail = false` | ask user | workstation | |
| 306 | `windowserver DisplayResolutionEnabled true` | value present [V], but on Apple Silicon it is a developer/test key and adds no HiDPI modes for sub-4K displays (BetterDisplay wiki, Apple forums) [I]. Needs a restart | `CSP."/Library/Preferences/com.apple.windowserver".DisplayResolutionEnabled = true;` | drop | – | Use BetterDisplay if HiDPI is needed on a 1440p panel. |

---

## Counts (92 settings, plus 6 header plumbing lines of which only "quit System Settings" survives)

By the mapping each setting would use if kept:
- **Native nix-darwin option: 60.** Three of these exist but are buggy or ineffective:
  `power.sleep.display` (one source only) and `screensaver.askForPassword` / `askForPasswordDelay`.
  `AppleReduceDesktopTinting` is native on master only.
- **`CustomUserPreferences` / `CustomSystemPreferences`: 20.** 17 `CUP` and 3 `CSP`
  (`AdminHostInfo`, `showInputMenu`, `DisplayResolutionEnabled`).
- **Activation script or home-manager only: 11.** `lsregister`, hotkeys 60 and 61, the 3 ByHost
  trackpad keys, `lidwake`, `pmset -c` / `-b` sleep, `standbydelay`, the Screenshots mkdir.
- **n/a: 1** (the `COMPUTER_NAME` default).

By recommendation: **keep 46, change 11, ask the user (drift) 8, drop 27.**

## nix-darwin activation behaviour (verified in source)

- Order: `preActivation` → checks → … → etc → `defaults` (root: loginwindow, smb, SoftwareUpdate,
  `CSP`) → `userDefaults` (as `system.primaryUser` through
  `launchctl asuser $(id -u) sudo --user=…`) → launchd → … → time → networking → power → keyboard →
  fonts → nvram → mas → homebrew → **`postActivation`**. home-manager activation, and with it
  `targets.darwin.defaults` (`defaults import`), runs inside `postActivation`. Your own
  `postActivation` code should be `lib.mkAfter` so it runs after HM.
- **Restarts:** only `killall Dock`, and only if `system.defaults.dock` is non-empty. There is
  **no** restart of Finder, SystemUIServer or ControlCenter, and **no** `activateSettings -u`.
  Add to `postActivation`:
  `launchctl asuser "$(id -u nico)" sudo -u nico /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u || true`.
  It must run as the user; run as root it resets the trackpad settings (#1485). The binary exists
  on 27.2.1 [V]. Add `killall ControlCenter` for clock and battery changes, and
  `killall Finder` for Finder keys (other agent).
- **Logout still required** for `AppleInterfaceStyle`, `KeyRepeat` / `InitialKeyRepeat`,
  `AppleLanguages` / `AppleLocale`, and most `NSGlobalDomain` keys in apps that are already running.
  **Restart required** for `DisplayResolutionEnabled` and for `StartupMute` to show an effect.
- **Custom activation-script names are silently ignored.** Only `preActivation`,
  `extraActivation` and `postActivation` are run. A `system.activationScripts.pmset.text` never
  executes, with no warning [V].
- **No `-currentHost`** (#1721 open). The `controlcenter` module fakes it by writing a ByHost path
  without the UUID. home-manager `targets.darwin.currentHostDefaults` uses real `-currentHost`.
  Stale ByHost values from the old script shadow the any-host values nix-darwin writes.
- **Dict values replace the whole key.** `writeDefault` passes `toPlist value` to
  `defaults write`, and HM uses `defaults import`. Both apply to `AppleSymbolicHotKeys`.
- **Removing an option does not revert it.** No state is kept, so reverting means a manual
  `defaults delete` or `nvram -d`.
- `power.*` and `networking.wakeOnLan` call `systemsetup … &> /dev/null`, and `systemsetup` exits
  0 even when it refuses ("You need administrator access… exiting!", exit 0 [V]). Verify with
  `pmset -g custom` and `systemsetup -get…` in a `just` check target.
- **System Settings open:** nothing in nix-darwin quits it. Use the `preActivation` `pkill` above.
- **`universalaccess.*` without Full Disk Access** for the terminal running `darwin-rebuild` gives
  `defaults` exit 1, and `set -e` then truncates the rest of activation (#1049; on Tahoe remove and
  re-add the terminal). Put universalaccess keys behind an option, and keep them off servers that
  are only reached over SSH. Over SSH the TCC-responsible process is `sshd-keygen-wrapper`, which
  would need Full Disk Access too [I].

## Draft Nix (representative)

```nix
# roles/base.nix
{ lib, username, ... }: {
  # hosts/<h>.nix sets networking.computerName = "Pikachu"; networking.hostName = "pikachu"; (no .local)
  system.activationScripts.preActivation.text = ''
    pkill -x "System Settings" || true        # it rewrites cached prefs on quit
  '';
  system.defaults.CustomUserPreferences = {
    "com.apple.assistant.support"."Assistant Enabled" = false;
    "com.apple.Siri" = { StatusMenuVisible = false; VoiceTriggerUserEnabled = false; };
  };
  system.defaults.NSGlobalDomain = { AppleMeasurementUnits = "Centimeters"; AppleMetricUnits = 1; AppleTemperatureUnit = "Celsius"; };
  power.restartAfterFreeze = true;
}

# roles/workstation.nix
{ config, lib, username, ... }: {
  system.defaults.NSGlobalDomain = {
    AppleInterfaceStyle = "Dark";
    AppleShowScrollBars = "Always";
    AppleKeyboardUIMode = 2;                    # not 3 on Sonoma+
    ApplePressAndHoldEnabled = false;
    KeyRepeat = 1; InitialKeyRepeat = 10;
    NSAutomaticCapitalizationEnabled = false;
    NSAutomaticSpellingCorrectionEnabled = false;
    NSAutomaticInlinePredictionEnabled = false; # gap in the script
    NSNavPanelExpandedStateForSaveMode = true;
    NSDocumentSaveNewDocumentsToCloud = false;
    "com.apple.mouse.tapBehavior" = 1;
    "com.apple.swipescrolldirection" = false;   # live state, not the script's true
  };
  system.defaults.trackpad = { Clicking = true; TrackpadRightClick = true; };  # both domains
  system.defaults.menuExtraClock = { ShowDayOfWeek = true; ShowDate = 2; };    # 2 = never
  system.defaults.screencapture = {
    location = "${config.users.users.${username}.home}/Documents/Screenshots";
    disable-shadow = true;
  };
  system.defaults.CustomSystemPreferences."/Library/Preferences/com.apple.loginwindow".showInputMenu = true;
  system.startup.chime = false;                 # nvram StartupMute=%01; not on VM hosts

  home-manager.users.${username} = {
    targets.darwin.currentHostDefaults = {
      NSGlobalDomain."com.apple.mouse.tapBehavior" = 1;            # ByHost (nix-darwin #1721)
      "com.apple.controlcenter".BatteryShowPercentage = true;      # laptops
    };
    home.file."Documents/Screenshots/.keep".text = "";
  };

  system.activationScripts.postActivation.text = lib.mkAfter ''
    # per-source power (power.sleep.* only hits one source, nix-darwin #1850)
    pmset -a displaysleep 15
    pmset -c sleep 0
    if pmset -g batt | grep -q InternalBattery; then pmset -b sleep 10; fi
    # apply keyboard/trackpad prefs without logout; must run as the user (#1485)
    launchctl asuser "$(id -u ${username})" sudo -u ${username} \
      /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u || true
    killall ControlCenter 2>/dev/null || true
  '';
}

# roles/server.nix
{ lib, ... }: {
  time.timeZone = "Europe/Berlin";
  power.restartAfterPowerFailure = true;        # autorestart (systemsetup)
  power.sleep.computer = "never";               # AC-only desktop: one source, OK
  networking.wakeOnLan.enable = true;           # womp
  system.activationScripts.postActivation.text = lib.mkAfter ''
    pmset -a displaysleep 10 disksleep 0 powernap 0 tcpkeepalive 1
  '';
  # Screen lock: one-time `sysadminctl -screenLock immediate -password -` in bootstrap
  # (system.defaults.screensaver.askForPassword* has no effect).
}
```

## Live-state drift summary (this Mac differs from the script)

reduceTransparency (true), reduceMotion (off), desktop tinting (on), widgets (shown), three-finger
drag (off), natural scrolling (off), screenshot thumbnail (on), AppleKeyboardUIMode (2),
AppleLanguages and AppleLocale, ComputerName, HostName and NetBIOS (not pikachu), AdLib (reset by
the system), the battery menu item (hidden), the startup chime (still on, because the method is
obsolete), and the screen lock (300 s instead of immediate).
