#!/bin/sh
# (Re)start the app. Arguments go to it; see main.swift. Log: build/app.log
set -eu
cd "$(dirname "$0")"
app=$PWD/build/TVRemoteMapper.app log=$PWD/build/app.log
if pkill -TERM -f "^$app/Contents/MacOS/TVRemoteMapper"; then sleep 2; fi
rm -f "$log"
# `open` makes privacy prompts belong to the app instead of the terminal.
open -n --stdout "$log" --stderr "$log" "$app" --args "$@"
echo "log: $log"
