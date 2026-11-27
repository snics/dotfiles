# Fonts via Nix (decisions log "Fonts"), replacing the ten font casks in brew/Brewfile.88-fonts.
# nix-darwin copies them into /Library/Fonts/Nix Fonts. Ghostty, Zed and T3 Code use
# "Lilex Nerd Font"; Cursor "MesloLGS Nerd Font Mono"; Cursor and Obsidian "JetBrains Mono".
#
# Every cask has a nixpkgs equivalent (checked on nixpkgs-unstable, 2026-11-27) — none missing.
# Differences: nerd-fonts are 3.5.0 (casks 3.5.1); inconsolata and open-sans ship static
# instances instead of the casks' variable fonts; cascadia-code and ubuntu-classic also bring the
# sibling families (Cascadia Code, Ubuntu Mono/Condensed).
#
# Homebrew put the cask fonts into ~/Library/Fonts; until they are uninstalled at the cutover,
# macOS sees each family twice (harmless; Font Book flags duplicates).
{ pkgs, ... }:
{
  fonts.packages = with pkgs; [
    cascadia-code # font-cascadia-mono
    fira-code # font-fira-code
    inconsolata # font-inconsolata
    jetbrains-mono # font-jetbrains-mono
    nerd-fonts.hack # font-hack-nerd-font
    nerd-fonts.jetbrains-mono # font-jetbrains-mono-nerd-font
    nerd-fonts.lilex # font-lilex-nerd-font
    nerd-fonts.meslo-lg # font-meslo-lg-nerd-font
    open-sans # font-open-sans
    ubuntu-classic # font-ubuntu
  ];
}
