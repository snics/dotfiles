# `_macOS/settings.sh` lines 309–717 → nix-darwin / home-manager (Part 2)

Research date: 2026-11-27. Verified on this Mac: macOS 27.2.1 (build 26B131), SIP enabled.
nix-darwin source read at `master` @ 594c680c (2026-11-27) and `nix-darwin-26.05` @ d31953cf (2026-10-23).
home-manager source read at `master` (modules/targets/darwin/user-defaults, nix-darwin/default.nix).

Tags: **[V]** = verified against the source code or this Mac's live state · **[S]** = backed by an external source (listed at the end) · **[I]** = inference, not verified.

Abbreviations: `CUP` = `system.defaults.CustomUserPreferences`, `CSP` = `system.defaults.CustomSystemPreferences`,
`HM-d` = home-manager `targets.darwin.defaults`, `HM-ch` = `targets.darwin.currentHostDefaults`,
`postAct` = `system.activationScripts.postActivation.text`.

---

## 0. Mechanics you need before reading the table (all [V] from source)

1. **How nix-darwin writes defaults.** It generates `defaults write <domain> <key> '<plist-xml>'`.
   User scopes (finder, ActivityMonitor, NSGlobalDomain, desktopservices, CUP, …) run as
   `launchctl asuser $(id -u primaryUser) sudo --user=primaryUser -- defaults write …`. System scopes
   (SoftwareUpdate, loginwindow, smb, **CSP**) run **as root, with no `sudo -u`**.
   - Each write **replaces the whole key**. So a nested dict (Finder `*ViewSettings`) can't be partially
     edited, and a `-dict-add` (Mail `NSUserKeyEquivalents`, Messages `SOInputLineSettings`) turns into a full overwrite.
   - **CSP with a bare domain name writes to root's own domain** (`/var/root/Library/Preferences/…`).
     For machine-wide plists, use the absolute path as the attribute name, e.g.
     `CSP."/Library/Preferences/com.apple.SoftwareUpdate"`.
     That's how nix-darwin's own `SoftwareUpdate` module does it.
   - `null` means "don't touch". Removing an option from the config never reverts the value on the Mac.
2. **Activation runs under `set -e`.** A single `defaults write` that TCC refuses (Safari, Mail, TextEdit,
   QuickTime: all sandbox containers) exits 1. That **aborts the rest of activation**, including launchd
   daemons/agents and HM activation (nix-darwin #1049; reproduced by a reporter on macOS 26.6).
   HM's `targets.darwin.defaults` has the same problem: `defaults import` under `set -eu`.
3. **Custom activation-script names don't run.** `activation-scripts.nix` hard-codes the list of fragments
   it executes. Only `preActivation`, `extraActivation` and `postActivation` are available to users.
   A `system.activationScripts.myThing.text` evaluates fine but **never runs**.
4. **What nix-darwin restarts.** Only `killall -qu <user> Dock`, and only if `system.defaults.dock.*` is non-empty.
   It never restarts Finder or SystemUIServer, and it never calls `activateSettings -u`
   (grep over `modules/` finds no other `killall` and no `activateSettings`).
   `activateSettings` still exists on macOS 27.2.1 at
   `/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings`.
5. **`system.defaults.desktopservices.*` exists on `master` only** (PR #1812, merged 2026-11-22). It isn't in
   `nix-darwin-26.05`, so on 26.05 use `CUP."com.apple.desktopservices"` or the typed HM-d option.
6. HM inside nix-darwin runs as part of `postActivation`
   (`launchctl asuser … sudo -u <user> --set-home …/activate`). Your own `postActivation` snippets should use
   `lib.mkAfter` if they must run after HM's defaults.

## 1. Live-state evidence from this Mac (why "it never worked" is a fact, not a guess)

| Evidence | Meaning |
|---|---|
| `defaults read com.apple.Safari` → `Domain '/Users/nico/Library/Containers/com.apple.Safari/Data/Library/Preferences/com.apple.Safari' not found` | Safari prefs live in the sandbox container, and a terminal without FDA can't read them. [V] |
| `~/Library/Preferences/com.apple.Safari.plist` (2026-01-28) holds **exactly** the script's keys and nothing Safari itself writes | An orphan file. `defaults` fell back to the legacy path, and Safari never reads it. [V][S lapcat] |
| `com.apple.Safari.SandboxBroker ShowDevelopMenu = false` | The script's "enable Develop menu" never took effect. [V] |
| `~/Library/Preferences/com.apple.mail.plist`, `com.apple.TextEdit.plist`, `com.apple.messageshelper.MessageController.plist` all dated **2023-06-26**, each containing only the script's keys | These are orphaned writes from three years ago. Mail, TextEdit and Messages never read them. [V] |
| Mail, TextEdit, QuickTimePlayerX, Photos, MobileSMS, AppStore all have `~/Library/Containers/<id>` | Containerized apps. [V] |
| `~/Library/Preferences/com.apple.SoftwareUpdate.plist` has `AutomaticCheckEnabled`, `ScheduleFrequency` and so on, while `/Library/Preferences/com.apple.SoftwareUpdate.plist` (what softwareupdated and System Settings use) lacks `AutomaticCheckEnabled`/`ScheduleFrequency` | The script writes the **wrong (user) domain**. [V] |
| `spctl --status` → `assessments enabled` | `spctl --master-disable` had no lasting effect. [V] |
| `com.apple.ActivityMonitor ShowCategory = 100` (script writes 0) | 0 is not a valid value, and Activity Monitor rewrote it. [V] |
| `com.apple.Spotlight orderedItems` lacks `MENU_WEBSEARCH`, and `EnabledPreferenceRules` holds a different set | The GUI uses `EnabledPreferenceRules`. `orderedItems` is stale. [V] |
| `/.Spotlight-V100` does not exist | The Spotlight exclusion write at line 533 always fails silently. [V] |
| Finder drift: `NewWindowTarget = PfHm` (script: PfDe), `ShowExternalHardDrivesOnDesktop = 1` (script: false), `FXRemoveOldTrashItems`, `_FXSortFoldersFirstOnDesktop` and `NSToolbarTitleViewRolloverDelay` **absent** | Either the user changed these in the GUI, or the Feb-2026 additions were never applied. Confirm the intended values before encoding them. [V] |
| `/Applications` holds Ghostty (cask) and Google Chrome. Mail client: `superhuman` cask | Terminal.app and Mail.app are secondary or unused. [V] |

---

## 2. Per-setting table (125 commands, lines 309–717)

Role: **B** = base (every Mac), **W** = workstation, **S** = server-specific override, **–** = nowhere.

### Finder (lines 309–425)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 313 | `com.apple.finder QuitMenuItem = true` | Works [I] (key still read; macos-defaults tested on Sonoma) | `system.defaults.finder.QuitMenuItem = true` | Keep | W | Cmd+Q on Finder also hides the desktop icons |
| 316 | `com.apple.finder DisableAllAnimations = true` | Partially works [I] (Get Info/window zoom) | `CUP."com.apple.finder".DisableAllAnimations = true` | Keep (cosmetic) | W | No native option |
| 319 | `NewWindowTarget = "PfDe"` | Works [V: key in use] | `system.defaults.finder.NewWindowTarget = "Desktop"` (enum, mapped to `PfDe`) | **Change? Ask the user.** The live value is `PfHm` (Home) | W | Drift between the script and the Mac |
| 320 | `NewWindowTargetPath = file://$HOME/Desktop/` | Works, but is only read when target = `PfLo` | Must stay unset. nix-darwin **asserts** `NewWindowTargetPath != null → NewWindowTarget == "Other"` [V] | **Drop** (copied verbatim, it fails evaluation) | – | Redundant with PfDe |
| 323 | `ShowExternalHardDrivesOnDesktop = false` | Works | `system.defaults.finder.ShowExternalHardDrivesOnDesktop` | **Change → true** (comment says "show"; live value is true) | W | The comment and the value contradict each other |
| 324 | `ShowHardDrivesOnDesktop = true` | Works | `system.defaults.finder.ShowHardDrivesOnDesktop = true` | Keep | W | |
| 325 | `ShowMountedServersOnDesktop = true` | Works | `system.defaults.finder.ShowMountedServersOnDesktop = true` | Keep | W | |
| 326 | `ShowRemovableMediaOnDesktop = true` | Works | `system.defaults.finder.ShowRemovableMediaOnDesktop = true` | Keep | W | |
| 329 | `AppleShowAllFiles = true` | Works | `system.defaults.finder.AppleShowAllFiles = true` | Keep | B | Also makes lines 415/419 mostly cosmetic |
| 332 | `NSGlobalDomain AppleShowAllExtensions = true` | Works | `system.defaults.NSGlobalDomain.AppleShowAllExtensions = true` | Keep | B | Use the NSGlobalDomain option, not `finder.AppleShowAllExtensions` (that one writes the com.apple.finder domain and skips save panels) |
| 335 | `ShowStatusBar = true` | Works | `system.defaults.finder.ShowStatusBar = true` | Keep | B | |
| 338 | `ShowPathbar = true` | Works | `system.defaults.finder.ShowPathbar = true` | Keep | B | HM-d spells it `ShowPathBar`, so don't mix the two |
| 341 | `_FXShowPosixPathInTitle = true` | Works [I] | `system.defaults.finder._FXShowPosixPathInTitle = true` | Keep | B | |
| 344 | `_FXSortFoldersFirst = true` | Works | `system.defaults.finder._FXSortFoldersFirst = true` | Keep | B | |
| 347 | `_FXSortFoldersFirstOnDesktop = true` | **Unclear**: listed in macos-defaults `broken.md`, never present on this Mac | `system.defaults.finder._FXSortFoldersFirstOnDesktop = true` | Keep, verify after the first switch | W | |
| 350 | `FXRemoveOldTrashItems = true` | Works (Sierra+) | `system.defaults.finder.FXRemoveOldTrashItems = true` | Keep | W | Absent on this Mac, so it was never applied |
| 353 | `NSGlobalDomain NSToolbarTitleViewRolloverDelay = 0` | Unverified on 26/27 (macos-defaults: "not sure", Ventura only) | `CUP.NSGlobalDomain.NSToolbarTitleViewRolloverDelay = 0.0` | Keep (harmless), verify | W | Only matters while `universalaccess showWindowTitlebarIcons` is false (an FDA-gated domain) |
| 356 | `FXDefaultSearchScope = "SCcf"` | Works | `system.defaults.finder.FXDefaultSearchScope = "SCcf"` | Keep | B | |
| 359 | `FXEnableExtensionChangeWarning = false` | Works | `system.defaults.finder.FXEnableExtensionChangeWarning = false` | Keep | B | |
| 362 | `com.apple.springing.enabled = true` | Works | `system.defaults.NSGlobalDomain."com.apple.springing.enabled" = true` | Keep | W | |
| 365 | `com.apple.springing.delay = 0` | Works | `system.defaults.NSGlobalDomain."com.apple.springing.delay" = 0.0` (**must** be a float literal) | **Change → 0.3** | W | 0 makes folders spring open on every drag that passes over them |
| 368 | `DSDontWriteNetworkStores = true` | Works | master: `system.defaults.desktopservices.DSDontWriteNetworkStores = true`. 26.05: `CUP."com.apple.desktopservices".DSDontWriteNetworkStores` (or HM-d typed) | Keep | B | The server mounts SMB/NAS shares too |
| 369 | `DSDontWriteUSBStores = true` | Works | same as above, `…DSDontWriteUSBStores` | Keep | B | |
| 372 | `diskimages skip-verify = true` | Unverified. DiskImages2 (Big Sur+) may ignore these legacy keys [I] | `CUP."com.apple.frameworks.diskimages".skip-verify` | **Drop** | – | Removes the DMG integrity check. The time saved on an SSD is negligible |
| 373 | `skip-verify-locked = true` | same | same | **Drop** | – | |
| 374 | `skip-verify-remote = true` | same | same | **Drop** | – | Skipping verification of remote images is the worst of the three |
| 377 | `auto-open-ro-root = true` | Probably works for DiskImageMounter (GUI) [I] | `CUP."com.apple.frameworks.diskimages"."auto-open-ro-root" = true` | Keep (optional) | W | brew mounts with `-nobrowse`, so it's unaffected [I] |
| 378 | `auto-open-rw-root = true` | same | `…"auto-open-rw-root" = true` | Keep (optional) | W | |
| 379 | `finder OpenWindowForNewRemovableDisk = true` | Works [I] | `CUP."com.apple.finder".OpenWindowForNewRemovableDisk = true` | Keep (optional) | W | |
| 382 | PlistBuddy `DesktopViewSettings:IconViewSettings:showItemInfo true` | Works, **but** `Set` fails silently on a fresh account (key missing → `\|\| true`), and Finder or cfprefsd can overwrite an out-of-band plist edit | `DesktopViewSettings` contains **only** `IconViewSettings` [V], so declare the whole dict: `CUP."com.apple.finder".DesktopViewSettings.IconViewSettings = { … }` | **Change** → one CUP dict for the Desktop | W | No activation script needed |
| 383 | PlistBuddy `FK_StandardViewSettings…showItemInfo` | same caveats | Activation only. A CUP write would clobber `ExtendedListViewSettingsV2`/`ListViewSettings` [V] | **Drop** | – | Default view is list (406), so icon-view tweaks barely matter |
| 384 | PlistBuddy `StandardViewSettings…showItemInfo` | same | same | **Drop** | – | |
| 387 | PlistBuddy `DesktopViewSettings…labelOnBottom false` | Works | part of the 382 dict (`labelOnBottom = false`) | Keep (in the dict) | W | |
| 390 | PlistBuddy `DesktopViewSettings…arrangeBy grid` | Works | part of the 382 dict (`arrangeBy = "grid"`) | Keep (in the dict) | W | |
| 391 | PlistBuddy `FK_StandardViewSettings…arrangeBy grid` | as 383 | Activation only | **Drop** | – | |
| 392 | PlistBuddy `StandardViewSettings…arrangeBy grid` | as 383 | Activation only | **Drop** | – | |
| 395 | PlistBuddy `DesktopViewSettings…gridSpacing 100` | Works | part of the 382 dict (`gridSpacing = 100.0`) | Keep (in the dict) | W | |
| 396 | PlistBuddy `FK_StandardViewSettings…gridSpacing 100` | as 383 | Activation only | **Drop** | – | |
| 397 | PlistBuddy `StandardViewSettings…gridSpacing 100` | as 383 | Activation only | **Drop** | – | |
| 400 | PlistBuddy `DesktopViewSettings…iconSize 80` | Works | part of the 382 dict (`iconSize = 80.0`) | Keep (in the dict) | W | |
| 401 | PlistBuddy `FK_StandardViewSettings…iconSize 80` | as 383 | Activation only | **Drop** | – | |
| 402 | PlistBuddy `StandardViewSettings…iconSize 80` | as 383 | Activation only | **Drop** | – | |
| 406 | `FXPreferredViewStyle = "Nlsv"` | Works for folders without their own `.DS_Store` view state | `system.defaults.finder.FXPreferredViewStyle = "Nlsv"` | Keep | B | Folders with stored view state keep it |
| 409 | `WarnOnEmptyTrash = false` | Works | `CUP."com.apple.finder".WarnOnEmptyTrash = false` | Keep | W | |
| 412 | `com.apple.NetworkBrowser BrowseAllInterfaces = true` | **Obsolete.** Legacy AirDrop (the only mode that used Ethernet) was removed in Catalina [S] | (CUP) | **Drop** | – | |
| 415 | `chflags nohidden ~/Library` | Works [V: currently unhidden]. Major macOS upgrades may re-hide it [I] | Activation only: HM `home.activation` → `run /usr/bin/chflags nohidden "$HOME/Library"` | Keep (idempotent) | W | Cosmetic while AppleShowAllFiles=true |
| 416 | `xattr -d com.apple.FinderInfo ~/Library` | No-op today (no xattr present) [V] | same `home.activation` block, `… \|\| true` | Keep, merged with 415 | W | |
| 419 | `sudo chflags nohidden /Volumes` | Works (firmlink), but /Volumes is already visible [V] | `postAct` | **Drop** | – | AppleShowAllFiles and ⌘⇧G cover it |
| 422–425 | `FXInfoPanesExpanded -dict General/OpenWith/Privileges` | Works [V: key live] | `CUP."com.apple.finder".FXInfoPanesExpanded = { General = true; OpenWith = true; Privileges = true; MetaData = true; }` | Keep, **add `MetaData = true`** | W | Live value has MetaData=1. CUP replaces the whole dict, so the script's version would drop it |

### Safari & WebKit (lines 427–501) — common verdict

All `com.apple.Safari` keys live in `~/Library/Containers/com.apple.Safari/Data/Library/Preferences/`
(Safari has been sandboxed since Safari 13) [S lapcat][V]. Writes need **Full Disk Access for the app that
launches `darwin-rebuild`** (Ghostty), and after a Tahoe upgrade you may need to remove and re-add it
[S nix-darwin #1049]. Without FDA, the write fails and **aborts activation** (§0.2) or lands in the ignored
orphan plist (§1). HM #1111 confirms that `targets.darwin.defaults."com.apple.Safari"` "builds but does not apply"
without FDA. **None of these commands has ever taken effect on this Mac.** Headless servers: nothing to do.
**Overall recommendation: remove Safari from the declarative config.** Set the handful you care about once in
Safari ▸ Settings (several sync via iCloud). If you want it scripted, put it in a separate `postAct` block where
every write ends in `|| true`, gated on an FDA probe.

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 432 | `UniversalSearchEnabled = false` | Key still exists [I]. Container + FDA | `CUP."com.apple.Safari"` (FDA) | Drop from Nix → set in UI ("Include Safari Suggestions") | W(UI) | Worth having for privacy, but not via Nix |
| 433 | `SuppressSearchSuggestions = true` | same | same | Drop → UI ("Include search engine suggestions") | W(UI) | |
| 436 | `WebKitTabToLinksPreferenceKey = true` | Legacy WebKit1-era key [I] | – | **Drop** → UI Advanced ▸ "Press Tab to highlight each item" | W(UI) | Modern WebKit name is `tabFocusesLinks` [S WebKit bug 161394] |
| 437 | `…ContentPageGroupIdentifier.WebKit2TabsToLinks` | **Obsolete** family. HM warns that `…ContentPageGroupIdentifier.WebKit2*` "is no longer present in recent versions of Safari" [V HM source] | – | **Drop** | – | |
| 440 | `ShowFullURLInSmartSearchField = true` | Listed in macos-defaults `broken.md` | `CUP."com.apple.Safari"` (FDA) | Drop → UI Advanced ▸ "Show full website address" | W(UI) | |
| 443 | `HomePage = "about:blank"` | Container + FDA. SandboxBroker also stores a `Homepage` bookmark [V] | – | Drop → UI | W(UI) | |
| 446 | `AutoOpenSafeDownloads = false` | Container + FDA. HM has a typed option, but #1111 lists it "not working" without FDA | HM-d `"com.apple.Safari".AutoOpenSafeDownloads = false` (FDA) | Drop from Nix → UI (General ▸ "Open safe files") | W(UI) | Has real security value, so set it once |
| 449 | `…WebKit2BackspaceKeyNavigationEnabled` | Obsolete family (see 437) | – | **Drop** | – | ⌘[ works |
| 452 | `ShowFavoritesBar = false` | Safari 15+ uses `ShowFavoritesBar-v2` [I]. Already the default | – | **Drop** | – | |
| 455 | `ShowSidebarInTopSites = false` | **Obsolete**: Top Sites was replaced by the Start Page (Safari 14) [I] | – | **Drop** | – | |
| 458 | `DebugSnapshotsUpdatePolicy = 2` | **Obsolete** (Top Sites thumbnails) [I] | – | **Drop** | – | |
| 461 | `IncludeInternalDebugMenu = true` | Probably still read [I], container + FDA | `CUP` (FDA) | **Drop** | – | Low value |
| 464 | `FindOnPageMatchesWordStartsOnly = false` | Probably still read [I] | `CUP` (FDA) | **Drop** | – | Low value |
| 467 | `ProxiesInBookmarksBar = ()` | **Obsolete** [I] | – | **Drop** | – | |
| 470 | `IncludeDevelopMenu = true` | Safari 17+ UI: Advanced ▸ "Show features for web developers". The live flag is `com.apple.Safari.SandboxBroker ShowDevelopMenu`, which is **not** containerized [V] | HM-d `"com.apple.Safari".IncludeDevelopMenu = true` (also sets `WebKitDeveloperExtrasEnabledPreferenceKey`, `WebKitPreferences.developerExtrasEnabled` and SandboxBroker `ShowDevelopMenu`). The com.apple.Safari part still needs FDA | Keep the intent. Prefer the UI toggle. Use HM-d only if Ghostty has FDA | W | One checkbox in the UI |
| 471 | `WebKitDeveloperExtrasEnabledPreferenceKey = true` | as 470 | covered by HM-d `IncludeDevelopMenu` | merge into 470 | W | |
| 472 | `…ContentPageGroupIdentifier.WebKit2DeveloperExtrasEnabled` | **Obsolete** (HM warning) | – | **Drop** | – | |
| 475 | `NSGlobalDomain WebKitDeveloperExtras = true` | Only affects legacy `WebView`. Since macOS 13.3, `WKWebView` needs the app to set `isInspectable` [I] | `CUP.NSGlobalDomain.WebKitDeveloperExtras` | **Drop** | – | Almost no current app honours it |
| 478 | `WebContinuousSpellCheckingEnabled = true` | Container + FDA [I] | `CUP` (FDA) | Drop → Edit ▸ Spelling | W(UI) | |
| 481 | `WebAutomaticSpellingCorrectionEnabled = false` | Container + FDA [I] | `CUP` (FDA) | Drop → Edit ▸ Spelling | W(UI) | |
| 484 | `WarnAboutFraudulentWebsites = true` | Already the default | – | **Drop** (no-op) | – | |
| 487 | `WebKitJavaScriptCanOpenWindowsAutomatically = false` | Legacy. Since Safari 12, pop-ups are a per-website setting (default "Block and Notify") [I] | – | **Drop** | – | |
| 488 | `…WebKit2JavaScriptCanOpenWindowsAutomatically = false` | Obsolete family | – | **Drop** | – | |
| 491 | `WebKitPreferences.highlightsEnabled = false` | Key name **unverified**. Container + FDA | `CUP` (FDA) | Drop → UI | W(UI) | Added in the Feb-2026 audit, never verified |
| 492 | `ShowHighlightsInOverview = false` | Unverified | `CUP` (FDA) | Drop → UI | W(UI) | |
| 495 | `PreloadTopHit = false` | Probably still read [I] | `CUP` (FDA) | Drop → UI (Search ▸ "Preload Top Hit") | W(UI) | |
| 498 | `SendDoNotTrackHTTPHeader = true` | **Obsolete**: Apple removed DNT in Safari 12.1 (2019) [I] | – | **Drop** | – | |
| 501 | `InstallExtensionUpdatesAutomatically = true` | Probably still read, already the default [I] | – | **Drop** | – | |

### Mail (lines 503–526) — Mail is containerized, the orphan plist from 2023-06-26 proves none of these ever applied, and the daily mail client is Superhuman

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 508 | `DisableReplyAnimations = true` | Container + FDA. Never applied [V] | `CUP."com.apple.mail"` (FDA, abort risk) | **Drop** | – | |
| 509 | `DisableSendAnimations = true` | same | same | **Drop** | – | |
| 512 | `AddressesIncludeNameOnPasteboard = false` | same | same | **Drop** | – | Could be useful, but Mail.app is unused |
| 515 | `NSUserKeyEquivalents -dict-add Send ⌘↩` | same. A CUP write would replace the whole dict | same | **Drop** | – | If needed: System Settings ▸ Keyboard ▸ App Shortcuts |
| 518 | `DraftsViewerAttributes DisplayInThreadedMode` | same (also a -dict-add) | same | **Drop** | – | |
| 519 | `DraftsViewerAttributes SortedDescending` | same | same | **Drop** | – | |
| 520 | `DraftsViewerAttributes SortOrder` | same | same | **Drop** | – | |
| 523 | `DisableInlineAttachmentViewing = true` | same | same | **Drop** | – | |
| 526 | `SpellCheckingBehavior = NoSpellCheckingEnabled` | same | same | **Drop** | – | |

### Spotlight (lines 528–565)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 533 | `sudo defaults write /.Spotlight-V100/VolumeConfiguration Exclusions /Volumes` | **Broken since Catalina.** `/.Spotlight-V100` doesn't exist on the sealed system volume [V]. The real store is `/System/Volumes/Data/.Spotlight-V100`, owned by root/_mds_stores and managed by mds | – | **Drop** | – | Per volume: `mdutil -i off /Volumes/X`, or the Spotlight Privacy list in System Settings |
| 536–558 | `com.apple.spotlight orderedItems` (22 categories) | **Legacy, ignored.** Since Ventura, System Settings stores categories in `com.apple.Spotlight EnabledPreferenceRules`: an array of the categories that are **off**, despite the name. macOS 26/27 IDs are bundle-style, e.g. `com.apple.mail`, `System.files`, `com.apple.Safari`, `Custom.relatedContents` [S nix-plist-manager PR #44][V live] | `CUP."com.apple.Spotlight".EnabledPreferenceRules = [ … ];` (a whole-array replace is fine) | **Change**: re-pick the categories in the UI on one Mac, then copy `defaults read com.apple.Spotlight EnabledPreferenceRules` verbatim. Re-check after each major macOS (the ID scheme changed between 15 and 26) | W | `MENU_WEBSEARCH`/Suggestions privacy now lives in `com.apple.assistant.support "Search Queries Data Sharing Status"` (2 = off) [S] |
| 561 | `killall mds` | Needs root to have any effect. Pointless | – | **Drop** | – | |
| 563 | `sudo mdutil -i on /` | Default state [V: "Indexing enabled"] | – (base). Server: `postAct` with an idempotent `mdutil -a -i off` | **Drop** on B/W. **Server: opt-in indexing off** | S | Server: saves CPU/IO. Downside: no `mdfind`, slower Finder search. The nix-installer already sets TM exclusions on /nix [S] |
| 565 | `sudo mdutil -E /` | Works, so it is **harmful when declarative**: it wipes and rebuilds the whole index on **every** `darwin-rebuild switch` | – | **Drop** | – | Hours of `mds_stores` CPU after each rebuild |

### Terminal.app (lines 567–578)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 572 | `com.apple.terminal StringEncodings = (4)` | Works (not sandboxed) [V] | `CUP."com.apple.Terminal".StringEncodings = [ 4 ]` | **Drop** | – | UTF-8 is already the default. Also normalize the domain spelling to `com.apple.Terminal` (the script mixes cases) |
| 575 | `SecureKeyboardEntry = true` | Works [V] | `CUP."com.apple.Terminal".SecureKeyboardEntry = true` | Keep (only if Terminal.app is used) | W | Side effect: blocks text expanders, dictation and automation tools while Terminal is frontmost. Ghostty (the primary terminal) has its own toggle |
| 578 | `ShowLineMarks = 0` | Works [V] | `CUP."com.apple.Terminal".ShowLineMarks = 0` | Keep (optional) | W | Terminal.app is secondary (custom profile "Nicos" exists) |

### Time Machine (lines 580–585)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 585 | `com.apple.TimeMachine DoNotOfferNewDisksForBackup = true` | Key present in the user domain [V]. Effect unverified on 26/27 (macos-defaults: "not sure") | `CUP."com.apple.TimeMachine".DoNotOfferNewDisksForBackup = true` | Keep | B | On a headless server, the prompt would sit unanswered. Backup policy itself (`tmutil setdestination`, exclusions) is a separate decision. `/nix` subdirectories are already excluded by the installer |

### Activity Monitor (lines 587–602)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 592 | `OpenMainWindow = true` | Works | `system.defaults.ActivityMonitor.OpenMainWindow = true` | Keep | W | Live value is `false` (drift) |
| 595 | `IconType = 5` (CPU usage) | Works [V live] | `system.defaults.ActivityMonitor.IconType = 5` | Keep | W | |
| 598 | `ShowCategory = 0` | **Script bug**: valid values are 100–107. The app rewrote it to 100 [V] | `system.defaults.ActivityMonitor.ShowCategory = 100` (an enum; **0 fails evaluation**) | **Change → 100** | W | |
| 601 | `SortColumn = "CPUUsage"` | Works [V] | `system.defaults.ActivityMonitor.SortColumn = "CPUUsage"` | Keep | W | |
| 602 | `SortDirection = 0` | Works [V] | `system.defaults.ActivityMonitor.SortDirection = 0` | Keep | W | |

### TextEdit, Disk Utility, QuickTime (lines 604–620)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 609 | `com.apple.TextEdit RichText = 0` | **Never applied**: containerized, orphan plist from 2023-06-26 [V]. macos-defaults lists it as broken | `CUP."com.apple.TextEdit"` (FDA, abort risk) | **Drop** (or set once in TextEdit ▸ Settings) | – | Use Zed or nvim for plain text anyway |
| 612 | `PlainTextEncoding = 4` | same | same | **Drop** | – | UTF-8 is already the default |
| 613 | `PlainTextEncodingForWrite = 4` | same | same | **Drop** | – | |
| 616 | `com.apple.DiskUtility DUDebugMenuEnabled = true` | **Obsolete** since El Capitan's Disk Utility rewrite [S] | – | **Drop** | – | Modern equivalent: View ▸ Show All Devices |
| 617 | `advanced-image-options = true` | Obsolete (pre-10.11) [I] | – | **Drop** | – | |
| 620 | `com.apple.QuickTimePlayerX MGPlayMovieOnOpen = true` | Containerized → no effect without FDA [V] | `CUP` (FDA) | **Drop** | – | |

### Mac App Store / Software Update (lines 622–651)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 627 | `com.apple.appstore WebKitDeveloperExtras = true` | Probably no effect: App Store was rewritten (Mojave+) and isn't a WebKit UI [I] | (CUP) | **Drop** | – | Lower-case domain also aliases `com.apple.AppStore` on case-insensitive APFS |
| 630 | `com.apple.appstore ShowDebugMenu = true` | Unverified | (CUP) | **Drop** | – | |
| 633 | `com.apple.SoftwareUpdate AutomaticCheckEnabled = true` | **Wrong domain**: written to `~/Library/Preferences`, but softwareupdated reads `/Library/Preferences/com.apple.SoftwareUpdate` [V] | `CSP."/Library/Preferences/com.apple.SoftwareUpdate".AutomaticCheckEnabled = true` | Keep (fixed domain) | B | `softwareupdate --schedule` can only read now, not set [V] |
| 636 | `ScheduleFrequency = 1` | Legacy. Not present in the system plist. softwareupdated schedules itself [V/I] | – | **Drop** | – | |
| 639 | `AutomaticDownload = 1` | Wrong domain (as 633) | `CSP."/Library/Preferences/com.apple.SoftwareUpdate".AutomaticDownload = true` (bool) | Keep | B | Downloads only, never installs |
| 642 | `CriticalUpdateInstall = 1` | Wrong domain | `CSP."…SoftwareUpdate".CriticalUpdateInstall = true` | Keep | B | Security responses and system data. Some take effect only after a restart [S Apple 102657]. The separate "Background Security Improvements" toggle is under Privacy & Security |
| 645 | `ConfigDataInstall = 1` | Wrong domain. **Comment is wrong**: this key installs XProtect/Gatekeeper/MRT data, not "apps purchased on other Macs" | `CSP."…SoftwareUpdate".ConfigDataInstall = true` | Keep | B | Keep on every machine, including servers |
| — | *(not in script)* `AutomaticallyInstallMacOSUpdates` | Native, writes the correct system domain [V]. Live value: `true` | `system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates` | **Add**: `true` on W, **`false` on S** | W/S | Server: no unattended night-time restarts. With FileVault on, a restart needs an SSH unlock |
| 648 | `com.apple.commerce AutoUpdate = true` | Written to the user domain. CIS benchmarks use `/Library/Preferences/com.apple.commerce AutoUpdate` [S]. MDM key: `com.apple.SoftwareUpdate AutomaticallyInstallAppUpdates` | `CSP."/Library/Preferences/com.apple.commerce".AutoUpdate = true` | Keep (fixed domain), verify in the UI after the first switch | W | Servers have no MAS apps (`masApps` is never used on servers), so leave unset |
| 651 | `com.apple.commerce AutoUpdateRestartRequired = true` | **Obsolete**: macOS updates moved out of the App Store in Mojave [I] | – | **Drop** | – | On a server the intent would be harmful anyway |

### Photos (lines 653–658)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 658 | `defaults -currentHost write com.apple.ImageCapture disableHotPlug = true` | ByHost file present and readable [V]. Effect on 26/27 unverified [I] | HM `targets.darwin.currentHostDefaults."com.apple.ImageCapture".disableHotPlug = true` (cleanest, uses `defaults -currentHost import`). Alternative: `CUP."~nico/Library/Preferences/ByHost/com.apple.ImageCapture"` (the path trick nix-darwin uses for controlcenter) | Keep | W | Stops Photos/Image Capture auto-launching when an iPhone connects |

### Messages (lines 660–671) — `com.apple.messageshelper.MessageController` belongs to the pre-Big-Sur AppKit Messages. Today's Messages is a Catalyst app (`com.apple.MobileSMS`, containerized) [V]. Orphan plist from 2023.

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 665 | `SOInputLineSettings automaticEmojiSubstitutionEnablediMessage = false` | **Obsolete domain** | – | **Drop** | – | |
| 668 | `SOInputLineSettings automaticQuoteSubstitutionEnabled = false` | Obsolete domain | – | **Drop** | – | The global `NSAutomaticQuoteSubstitutionEnabled` (Part 1) covers this |
| 671 | `SOInputLineSettings continuousSpellCheckingEnabled = false` | Obsolete domain | – | **Drop** | – | |

### Google Chrome (lines 673–687)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 678 | `com.google.Chrome AppleEnableSwipeNavigateWithScrolls = false` | Works: a Cocoa per-app default, not sandboxed [V live] | `CUP."com.google.Chrome".AppleEnableSwipeNavigateWithScrolls = false` | Keep | W | |
| 681 | `AppleEnableMouseSwipeNavigateWithScrolls = false` | Works | `CUP."com.google.Chrome".AppleEnableMouseSwipeNavigateWithScrolls = false` | Keep (only if a Magic Mouse is used) | W | |
| 684 | `DisablePrintPreview = true` | A Chrome **policy**. A user-domain `defaults write` gives only recommended-level policy, and mandatory policy needs Managed Preferences/MDM [S chromium]. Whether this policy is honoured at recommended level is unverified | `CUP` (weak) | **Drop**, or verify in `chrome://policy` | – | ⌥⌘P opens the system dialog anyway |
| 687 | `PMPrintingExpandedStateForPrint2 = true` | Works (Cocoa print panel) | `CUP."com.google.Chrome".PMPrintingExpandedStateForPrint2 = true` | Keep, or drop if Part 1 sets `NSGlobalDomain.PMPrintingExpandedStateForPrint2` (native) | W | Avoid duplicates |

### Gatekeeper (lines 689–695)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 695 | `sudo spctl --master-disable` | **Ineffective and harmful.** Since Sequoia, `spctl` no longer changes the global assessment state by itself. It only reveals "Anywhere", and the user must confirm in System Settings [S]. Even then, Tahoe 26.6 tests show it doesn't disable Gatekeeper or XProtect. It only allows signed-but-unnotarised apps [S Eclectic Light]. Live: `assessments enabled` [V]. The comment's advice to disable SIP is dangerous | No nix-darwin option. A config profile `EnableAssessment=false` is the only "real" switch | **Drop on every role.** Never on a server | – | Nix-store binaries don't carry quarantine xattrs, so the need mostly disappears. For a single app: `xattr -dr com.apple.quarantine /Applications/X.app` |

### Kill affected applications (lines 697–717)

| Line | Setting | macOS 26/27 status | nix-darwin mapping | Recommendation | Role | Notes |
|---|---|---|---|---|---|---|
| 701–714 | `killall` Activity Monitor, Calendar, cfprefsd, Contacts, Dock, Finder, Google Chrome, Mail, Messages, Photos, Safari, SystemUIServer | Works, but it's destructive (unsaved work in Mail/Safari/Chrome). Killing `cfprefsd` is unnecessary: `defaults write` already goes through cfprefsd. It was only needed because of the out-of-band PlistBuddy edits | nix-darwin already restarts **Dock** when dock options are set [V]. Replace the rest with a `postAct` (`lib.mkAfter`): `activateSettings -u` as the user, plus a Finder restart that's **conditional** (only when `com.apple.finder` changed). Optionally `SystemUIServer` for Part 1 menu-bar settings | **Change** | B | Apps read their prefs at the next launch. Calendar/Contacts aren't touched by any setting in this range |
| 716–717 | `echo "…requires logout/restart"` | – | – | **Drop** (darwin-rebuild has its own output) | – | |

---

## 3. Counts (125 commands)

| Mapping class | Commands | Lines |
|---|---|---|
| **Native `system.defaults.*`** | **26** | Finder 21 (313, 319, 323–326, 329, 332, 335, 338, 341, 344, 347, 350, 356, 359, 362, 365, 368*, 369*, 406), ActivityMonitor 5 (592–602). *desktopservices is native on master only; on 26.05 it's CUP |
| **CustomUserPreferences** | **19** | 316, 353, 377, 378, 379, 409, 422, Desktop dict (382, 387, 390, 395, 400), 536 (→ `EnabledPreferenceRules`), 575, 578, 585, 678, 681, 687 |
| **CustomSystemPreferences** (absolute path) | **5** | 633, 639, 642, 645, 648 |
| **home-manager** (`currentHostDefaults`) | **1** | 658 |
| **Activation script only** (`home.activation` / `postActivation`) | **4** | 415, 416 (HM), 563 (server-only `mdutil -a -i off`), 701 (kill block → postAct) |
| **Drop** | **70** | Safari 28 (all; set once in the UI), Mail 9, Messages 3, TextEdit 3, Disk Utility 2, QuickTime 1, App Store debug 2, ScheduleFrequency, AutoUpdateRestartRequired, Spotlight 533/561/565, Terminal StringEncodings, Finder 320 (eval error), diskimages skip-verify ×3, 8 Standard/FK PlistBuddy, BrowseAllInterfaces, /Volumes chflags, Chrome DisablePrintPreview, Gatekeeper |

Plus one addition: `system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates` (W: true, S: false).

Value changes (not just a remap): 319 (confirm Desktop or Home), 323 (→ true), 365 (→ 0.3), 422 (+MetaData), 536 (→ EnabledPreferenceRules), 598 (0 → 100), 633/639/642/645/648 (user → system domain).

---

## 4. Draft Nix (representative; ~15 settings)

```nix
# nix/modules/darwin/roles/base.nix
{ lib, ... }: {
  system.defaults = {
    NSGlobalDomain.AppleShowAllExtensions = true;
    finder = {
      AppleShowAllFiles = true;
      ShowPathbar = true;
      _FXShowPosixPathInTitle = true;
      FXPreferredViewStyle = "Nlsv";
      FXDefaultSearchScope = "SCcf";
    };
    # master: system.defaults.desktopservices.{DSDontWriteNetworkStores,DSDontWriteUSBStores} = true;
    CustomUserPreferences = {
      "com.apple.desktopservices" = { DSDontWriteNetworkStores = true; DSDontWriteUSBStores = true; };
      "com.apple.TimeMachine".DoNotOfferNewDisksForBackup = true;
    };
    # Absolute path: CSP runs as root, so a bare domain would land in /var/root/Library/Preferences
    CustomSystemPreferences."/Library/Preferences/com.apple.SoftwareUpdate" = {
      AutomaticCheckEnabled = true;
      AutomaticDownload = true;
      CriticalUpdateInstall = true;
      ConfigDataInstall = true;
    };
  };
}

# nix/modules/darwin/roles/workstation.nix
{ config, lib, ... }:
let user = config.system.primaryUser; in {
  system.defaults = {
    SoftwareUpdate.AutomaticallyInstallMacOSUpdates = true;
    finder = { NewWindowTarget = "Home"; QuitMenuItem = true; FXRemoveOldTrashItems = true; }; # live value is Home (PfHm); script had Desktop, so confirm
    NSGlobalDomain."com.apple.springing.delay" = 0.3;          # float literal required
    ActivityMonitor = { ShowCategory = 100; IconType = 5; SortColumn = "CPUUsage"; SortDirection = 0; };
    CustomUserPreferences = {
      "com.apple.finder" = {
        WarnOnEmptyTrash = false;
        FXInfoPanesExpanded = { General = true; OpenWith = true; Privileges = true; MetaData = true; };
        # Replaces the whole dict; DesktopViewSettings holds only IconViewSettings
        DesktopViewSettings.IconViewSettings = {
          arrangeBy = "grid"; gridSpacing = 100.0; iconSize = 80.0; textSize = 12.0;
          labelOnBottom = false; showItemInfo = true; showIconPreview = true;
          backgroundType = 0; gridOffsetX = 0.0; gridOffsetY = 0.0; viewOptionsVersion = 1;
        };
      };
      "com.google.Chrome".AppleEnableSwipeNavigateWithScrolls = false;
    };
    CustomSystemPreferences."/Library/Preferences/com.apple.commerce".AutoUpdate = true;
  };

  # Replacement for the "Kill affected applications" block. Dock is already restarted by nix-darwin.
  system.activationScripts.preActivation.text = ''
    launchctl asuser "$(id -u -- ${user})" sudo --user=${user} -- \
      defaults export com.apple.finder - 2>/dev/null | md5 > /tmp/.nd-finder.pre || true
  '';
  system.activationScripts.postActivation.text = lib.mkAfter ''
    launchctl asuser "$(id -u -- ${user})" sudo --user=${user} -- \
      /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u || true
    post=$(launchctl asuser "$(id -u -- ${user})" sudo --user=${user} -- \
      defaults export com.apple.finder - 2>/dev/null | md5 || true)
    if [ "$post" != "$(cat /tmp/.nd-finder.pre 2>/dev/null)" ]; then
      killall -qu ${user} Finder || true
    fi
    rm -f /tmp/.nd-finder.pre
  '';
}

# nix/modules/darwin/roles/server.nix
{ lib, ... }: {
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;  # no unattended restarts
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if mdutil -s / 2>/dev/null | grep -q "Indexing enabled"; then
      mdutil -a -i off >/dev/null 2>&1 || true   # opt-in: Spotlight off on the headless mini
    fi
  '';
}

# nix/modules/home/darwin-defaults.nix (home-manager)
{ lib, ... }: {
  targets.darwin.currentHostDefaults."com.apple.ImageCapture".disableHotPlug = true;
  home.activation.showUserLibrary = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run /usr/bin/chflags nohidden "$HOME/Library"
    run /usr/bin/xattr -d com.apple.FinderInfo "$HOME/Library" 2>/dev/null || true
  '';
}
```

Notes on the draft:
- Never put `com.apple.Safari`, `com.apple.mail`, `com.apple.TextEdit`, `com.apple.QuickTimePlayerX` or
  `com.apple.universalaccess` into CUP/HM-d unless the launching terminal has FDA. One refused write aborts the
  whole activation, including launchd services (critical on the server: over SSH, FDA would have to go to
  `sshd-keygen-wrapper` via Remote Login ▸ "Allow full disk access for remote users").
- The Finder-restart hash compares the state before and after `userDefaults`. Finder rewriting its own plist in
  that window could cause a spurious restart [I]. That's acceptable. The alternative is never restarting
  automatically and adding a `just macos-apply` target.
- The draft uses `/tmp` for the hash only because activation runs as root without a scratch dir. `$TMPDIR`
  isn't set there.

## 5. Sources

- nix-darwin source: `modules/system/defaults-write.nix`, `activation-scripts.nix`, `defaults/{finder,ActivityMonitor,SoftwareUpdate,CustomPreferences,desktopservices,NSGlobalDomain}.nix` (master 594c680c, 26.05 d31953cf). PR #1812 (desktopservices, merged 2026-11-22).
- nix-darwin issues: [#1049](https://github.com/nix-darwin/nix-darwin/issues/1049) (FDA, `set -e` truncation, Tahoe FDA re-add), [#1111](https://github.com/nix-darwin/nix-darwin/issues/1111) (Safari needs FDA), [#715](https://github.com/nix-darwin/nix-darwin/issues/715) (SoftwareUpdate toggles, system path), [#658](https://github.com/nix-darwin/nix-darwin/issues/658) and [#1475](https://github.com/nix-darwin/nix-darwin/issues/1475) (`activateSettings -u` after the root-activation change).
- home-manager source: `modules/targets/darwin/user-defaults/*` (typed Safari/Finder options, WebKit2 deprecation warning), `nix-darwin/default.nix` (HM runs in postActivation as the user).
- [lapcatsoftware: Containers and defaults](https://lapcatsoftware.com/articles/containers.html) (Safari 13+ sandbox; `defaults` falls back to ~/Library/Preferences without FDA).
- [Eclectic Light: Can you disable Gatekeeper and XProtect? (2026-08-06)](https://eclecticlight.co/2026/08/06/can-you-disable-gatekeeper-and-xprotect/), [How can you run code that hasn't been notarised?](https://eclecticlight.co/2026/08/11/how-can-you-run-code-that-hasnt-been-notarised/)
- [nix-plist-manager PR #44 "update Spotlight for macOS 27"](https://github.com/SushyDev/nix-plist-manager/pull/44) (`EnabledPreferenceRules` lists the OFF categories, plus the macOS 26/27 category IDs).
- [macos-defaults (yannbertrand)](https://github.com/yannbertrand/macos-defaults) `broken.md` (TextEdit RichText, Safari ShowFullURL, _FXSortFoldersFirstOnDesktop broken; TM DoNotOffer and NSToolbarTitleViewRolloverDelay "not sure"). Last tested on Sonoma.
- CIS macOS benchmarks via Tenable ([Sonoma 1.5](https://tenable.com/audits/items/CIS_Apple_macOS_14.0_Sonoma_v1.0.0_L1.audit:143977687090bd71e2071667b8f044ec)): `/Library/Preferences/com.apple.commerce AutoUpdate`, MDM `AutomaticallyInstallAppUpdates`.
- [Chromium Mac quick start](https://www.chromium.org/administrators/mac-quick-start/) (a `defaults write` policy is recommended-level only).
- [Apple: About Background Security Improvements](https://support.apple.com/102657), [Mac User Guide: Background Security Improvements](https://support.apple.com/guide/mac-help/mchl44c4c70c/mac).
- [nix-installer `set_tmutil_exclusions.rs`](https://github.com/NixOS/nix-installer/blob/main/src/action/macos/set_tmutil_exclusions.rs) (TM exclusions for /nix subdirectories).
- Disk Utility debug menu removed in 10.11: [Apple dev forums 3805](https://developer.apple.com/forums/thread/3805). Legacy AirDrop removed in Catalina: [Wikipedia: AirDrop](https://en.wikipedia.org/wiki/AirDrop).
