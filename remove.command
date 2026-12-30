#!/bin/zsh
# Move just this application and login agent to the Trash, keeping preferences and history.
set -eu
id=com.fire17.LoveMenus
domain="gui/$(id -u)"
app="$HOME/Applications/Love Menus.app"
plist="$HOME/Library/LaunchAgents/$id.plist"
if [[ -e "$app" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "$id" ]] || exit 1
fi
if [[ -e "$plist" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist")" == "$id" ]] || exit 1
fi
if launchctl print "$domain/$id" >/dev/null 2>&1; then launchctl bootout "$domain/$id"; fi
target=$(mktemp -d "$HOME/.Trash/LoveMenus.XXXXXX")
if [[ -f "$plist" ]]; then mv "$plist" "$target/"; fi
if [[ -d "$app" ]]; then mv "$app" "$target/"; fi
echo "Removed Love Menus. Local history and preferences remain."
