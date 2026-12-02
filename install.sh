#!/bin/zsh
# Build PimpMyMacbook and install it to ~/Applications, then launch it. Run from
# Terminal: apps can't run from inside Dropbox, and Claude's sandbox can't
# write to ~/Applications.
set -e
cd "$(dirname "$0")"
fail() {
  echo
  echo "Error $1: $2"
  echo "Look up this code on the PimpMyMacbook error list:"
  echo "  https://github.com/jonpikereally/PimpMyMacbook/blob/main/ERRORS.md"
  exit 1
}
./build.sh
APP="$HOME/Applications/PimpMyMacbook.app"
pkill -x PimpMyMacbook 2>/dev/null || true
sleep 0.5
mkdir -p ~/Applications || fail PM-601 "Couldn't create ~/Applications."
rm -rf "$APP"
ditto --norsrc PimpMyMacbook.app "$APP" || fail PM-601 "Couldn't copy PimpMyMacbook into ~/Applications."
# Sign outside Dropbox, after stripping xattrs, so the sync client can't slip any in between.
xattr -cr "$APP"
codesign --force --sign - "$APP" || fail PM-602 "Couldn't sign PimpMyMacbook for this Mac."
open "$APP" || fail PM-603 "PimpMyMacbook was installed but couldn't be opened. Open it from ~/Applications yourself."
echo "Installed $APP"
echo "Look for the laptop icon in your menu bar."
