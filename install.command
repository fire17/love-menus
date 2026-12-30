#!/bin/zsh
# Install the signed bundle for the current account. No administrator is needed.
set -eu
cd "$(dirname "$0")"
src="${1:-$PWD/../Love Menus.app}"
id=com.fire17.LoveMenus
domain="gui/$(id -u)"
app="$HOME/Applications/Love Menus.app"
plist="$HOME/Library/LaunchAgents/$id.plist"
/usr/bin/codesign --verify --deep --strict "$src"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$src/Contents/Info.plist")" == "$id" ]]
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -e "$app" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "$id" ]] || exit 1
fi
if [[ -e "$plist" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist")" == "$id" ]] || exit 1
fi
stage=$(mktemp -d "$HOME/Applications/.LoveMenus.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "$src" "$stage/Love Menus.app"
codesign --verify --deep --strict "$stage/Love Menus.app"
plutil -create xml1 "$stage/agent.plist"
plutil -insert Label -string "$id" "$stage/agent.plist"
plutil -insert ProgramArguments -json '[]' "$stage/agent.plist"
plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/LoveMenus" "$stage/agent.plist"
plutil -insert RunAtLoad -bool YES "$stage/agent.plist"
plutil -insert KeepAlive -json '{"SuccessfulExit":false}' "$stage/agent.plist"
plutil -insert ThrottleInterval -integer 10 "$stage/agent.plist"
plutil -insert ProcessType -string Interactive "$stage/agent.plist"
plutil -insert LimitLoadToSessionType -string Aqua "$stage/agent.plist"
plutil -lint "$stage/agent.plist"
if launchctl print "$domain/$id" >/dev/null 2>&1; then launchctl bootout "$domain/$id"; fi
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
if [[ -e "$plist" ]]; then cp "$plist" "$stage/previous.plist"; fi
mv "$stage/Love Menus.app" "$app"
cp "$stage/agent.plist" "$plist"
if ! launchctl bootstrap "$domain" "$plist"; then
  mv "$app" "$stage/failed.app"
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
  if [[ -f "$stage/previous.plist" ]]; then
    cp "$stage/previous.plist" "$plist"
    launchctl bootstrap "$domain" "$plist" || true
  else
    rm "$plist"
  fi
  exit 1
fi
echo "Installed $app"
