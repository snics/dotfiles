# UniFi Remote on the Macs

Screen access to `pikachu` and the Mac mini servers from a browser, through Ubiquiti's UniFi Site
Manager. Decided on 2027-01-01 ("UniFi Remote: ja mach das"). SSH over Tailscale stays the main
way in; this is for the moments that need a screen.

**Installed by hand.** The agent comes from an installation link that Site Manager creates for your
own account, so neither Nix nor Homebrew installs it. The cask `unifi-identity-endpoint` is a
different app. Never commit the link: it may let someone enrol a device in the account.

**State of this page:** written from reviews and forum posts (December 2026). Ubiquiti's own guide
was not found and the steps have not been run here yet. The feature is Early Access; correct this
page after the first install.

## Once per account

1. Turn on Early Access in the UI account, and two-factor sign-in: whoever gets into this account
   can control the Macs.
2. Turn on remote management for the UniFi console.

## Per Mac

Do this in front of the Mac, or in a Screen Sharing session on a mini. macOS does not let Screen
Recording be granted silently, so somebody has to click once.

1. In Site Manager, open Remote Desktop and create an installation link. Open it on the Mac and
   install the package.
2. System Settings → Privacy & Security: allow the agent under **Screen Recording** and
   **Accessibility**. macOS may ask for Screen Recording again later.
3. Approve it under General → Login Items & Extensions if macOS asks.
4. In Site Manager, allow only your own user for this Mac, and set the optional connection password
   (keep it in 1Password).

## Check

- [ ] The screen shows up from another network, and mouse and keyboard work.
- [ ] Mini: `sudo reboot`, then connect again without touching the device.
- [ ] `pikachu`: lock the screen, connect, unlock.

## Limits

- The agent only runs once macOS has started. `pikachu` uses FileVault, so after a restart it stays
  unreachable until someone unlocks the disk. The minis have no FileVault and sign in on their own,
  so the agent should come back after a power loss.
- One forum report: at the login window after a restart the screen was visible, but the keyboard
  did nothing.
- A Mac that does not boot needs hardware. The UniFi Remote KVM ($199, shipping from January 2027)
  shows the screen over USB-C before macOS runs, but cannot press a Mac's power button. Not bought.

## Remove

Remove the device in Site Manager, uninstall the agent, and take it out of the two privacy lists.

Sources: [LazyAdmin](https://lazyadmin.nl/home-network/unifi-remote/),
[WoodApplez](https://woodapplez.com/en/unifi-remote-mac-remote-access/),
[UniFi forum: questions](https://community.ui.com/questions/Unifi-Remote-Questions/5ad34752-8782-4de3-8f87-e5328771e351),
[UniFi forum: input at the login window](https://community.ui.com/questions/unifi-endpoint-Remote-Desktop-macOS-input-issue/6a1f056f-6443-4ec8-92b0-dcdb817ed000)
