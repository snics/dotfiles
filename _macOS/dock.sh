#!/usr/bin/env bash

echo -e "\\n\\nSetup mac dock."
echo ""

###############################################################################
# Dock, Mission Control, and hot corners                                      #
###############################################################################

# Enable highlight hover effect for the grid view of a stack (Dock)
defaults write com.apple.dock mouse-over-hilite-stack -bool true

# Set the icon size of Dock items to 49 pixels
defaults write com.apple.dock tilesize -int 49

# Change minimize/maximize window effect
defaults write com.apple.dock mineffect -string "scale"

# Minimize windows into their application’s icon
defaults write com.apple.dock minimize-to-application -bool true

# Enable spring loading for all Dock items
defaults write com.apple.dock enable-spring-load-actions-on-all-items -bool true

# Show indicator lights for open applications in the Dock
defaults write com.apple.dock show-process-indicators -bool true

# Everything below rebuilds the Dock with dockutil: without it the wipe would leave it empty.
if ! command -v dockutil >/dev/null 2>&1; then
  echo "dock.sh: dockutil not found — leaving the Dock as it is (brew install lotyp/formulae/dockutil)" >&2
  return 1 2>/dev/null || exit 1
fi

# Wipe all (default) app icons from the Dock
# This is only really useful when setting up a new Mac, or if you don’t use
# the Dock to launch apps.
defaults write com.apple.dock persistent-apps -array

# Show only open applications in the Dock
#defaults write com.apple.dock static-only -bool true

# Don’t animate opening applications from the Dock
defaults write com.apple.dock launchanim -bool false

# Speed up Mission Control animations
defaults write com.apple.dock expose-animation-duration -float 0.1

# Don’t group windows by application in Mission Control
# (i.e. use the old Exposé behavior instead)
# NOTE: Key renamed from expose-group-by-app to expose-group-apps in Ventura+
defaults write com.apple.dock expose-group-apps -bool false

# Disable Dock icon bouncing for notifications
defaults write com.apple.dock no-bouncing -bool true
# Don’t automatically rearrange Spaces based on most recent use
defaults write com.apple.dock mru-spaces -bool false

# Remove the auto-hiding Dock delay
defaults write com.apple.dock autohide-delay -float 0
# Remove the animation when hiding/showing the Dock
defaults write com.apple.dock autohide-time-modifier -float 0

# Automatically hide and show the Dock
#defaults write com.apple.dock autohide -bool true

# Make Dock icons of hidden applications translucent
defaults write com.apple.dock showhidden -bool true

# Don’t show recent applications in Dock
defaults write com.apple.dock show-recents -bool false

# Disable the Launchpad gesture (pinch with thumb and three fingers)
#defaults write com.apple.dock showLaunchpadGestureEnabled -int 0

# Reset Launchpad, but keep the desktop wallpaper intact
find "${HOME}/Library/Application Support/Dock" -name "*-*.db" -maxdepth 1 -delete

# Add iOS & Watch Simulator to Launchpad
#sudo ln -sf "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app" "/Applications/Simulator.app"
#sudo ln -sf "/Applications/Xcode.app/Contents/Developer/Applications/Simulator (Watch).app" "/Applications/Simulator (Watch).app"

# Add a spacer to the left side of the Dock (where the applications are)
#defaults write com.apple.dock persistent-apps -array-add '{tile-data={}; tile-type="spacer-tile";}'
# Add a spacer to the right side of the Dock (where the Trash is)
#defaults write com.apple.dock persistent-others -array-add '{tile-data={}; tile-type="spacer-tile";}'

# Hot corners
# Possible values:
#  0: no-op
#  2: Mission Control
#  3: Show application windows
#  4: Desktop
#  5: Start screen saver
#  6: Disable screen saver
#  7: (removed — was Dashboard)
# 10: Put display to sleep
# 11: Launchpad
# 12: Notification Center
# 13: Lock Screen
# Top left screen corner → Mission Control
#defaults write com.apple.dock wvous-tl-corner -int 12
#defaults write com.apple.dock wvous-tl-modifier -int 0
# Top left screen corner → no-op
defaults write com.apple.dock wvous-tl-corner -int 0
defaults write com.apple.dock wvous-tl-modifier -int 0
# Top right screen corner → Notification Center
defaults write com.apple.dock wvous-tr-corner -int 12
defaults write com.apple.dock wvous-tr-modifier -int 0
# Bottom left screen corner → Desktop
defaults write com.apple.dock wvous-bl-corner -int 4
defaults write com.apple.dock wvous-bl-modifier -int 0
# Bottom right screen corner → Mission Control
defaults write com.apple.dock wvous-br-corner -int 2
defaults write com.apple.dock wvous-br-modifier -int 0


###############################################################################
# Add Apps to Dock                                                            #
###############################################################################

# Load central app list
source "$(dirname "${BASH_SOURCE[0]}")/dock-apps.sh"

# Create Projects folder if it doesn't exist
[ ! -d "$HOME/Projects" ] && mkdir "$HOME/Projects"

# Clear dock
dockutil --no-restart --remove all

# Add apps (skip missing apps — they may not be installed yet on fresh setups)
for app in "${DOCK_APPS[@]}"; do
    if [[ "$app" == "SPACER" ]]; then
        defaults write com.apple.dock persistent-apps -array-add '{tile-data={}; tile-type="spacer-tile";}'
    elif [[ -d "$app" ]]; then
        dockutil --no-restart --add "$app"
    else
        echo "  SKIP (not installed): $app"
    fi
done

# Add folders (create missing directories so they appear in the Dock)
for folder in "${DOCK_FOLDERS[@]}"; do
    IFS='|' read -r path view display sort <<< "$folder"
    [[ ! -d "$path" ]] && mkdir -p "$path"
    dockutil --no-restart --add "$path" --view "$view" --display "$display" --sort "$sort"
done

# Restart the Dock so all changes take effect immediately
killall Dock

echo ""
echo "Dock setup done!"
echo ""
