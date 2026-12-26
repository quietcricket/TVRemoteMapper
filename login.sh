#!/bin/sh
# Start the app at login: ./login.sh on | off. Run it again if you move this folder.
set -eu
cd "$(dirname "$0")"
id=io.github.quietcricket.tvremotemapper
plist=$HOME/Library/LaunchAgents/$id.plist
case "${1:-}" in
on)
  mkdir -p "$HOME/Library/LaunchAgents"
  rm -f "$plist"
  # plutil escapes any special characters in the path.
  plutil -create xml1 "$plist"
  plutil -insert Label -string "$id" "$plist"
  plutil -insert RunAtLoad -bool true "$plist"
  plutil -insert ProgramArguments -array "$plist"
  plutil -insert ProgramArguments.0 -string "$PWD/run.sh" "$plist"
  echo "starts at login" ;;
off) rm -f "$plist"; echo "does not start at login" ;;
*) echo "usage: ./login.sh on | off"; exit 2 ;;
esac
