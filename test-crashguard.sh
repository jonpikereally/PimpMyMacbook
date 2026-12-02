#!/bin/zsh
# Checks the crash guard against the installed app (run in Terminal, not the sandbox).
# 1. A module left "starting" (crashed in start()) is switched off on next launch.
# 2. Two unexpected quits in a row shortly after launch → safe mode (strikes = 2).
# Restores the Charger module to on at the end.
set -u
D=com.jonpike.pimpmymacbook
APP="$HOME/Applications/PimpMyMacbook.app"
relaunch() { pkill -x PimpMyMacbook; sleep 1; open "$APP"; sleep 3; }
pass=0; fail=0
check() { if [[ "$2" == "$3" ]]; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }

defaults write $D module.charger.enabled -bool true
pkill -x PimpMyMacbook; sleep 1
defaults write $D guard.startingModule charger
open "$APP"; sleep 3
check "module that crashed in start() is turned off" "$(defaults read $D module.charger.enabled)" "0"
check "starting marker cleared" "$(defaults read $D guard.startingModule 2>&1 | grep -c 'does not exist')" "1"

defaults write $D module.charger.enabled -bool true
pkill -9 -x PimpMyMacbook; sleep 1          # simulated crash 1 (launch marker left behind)
open "$APP"; sleep 3
check "one crash = 1 strike, no safe mode" "$(defaults read $D guard.strikes)" "1"
pkill -9 -x PimpMyMacbook; sleep 1          # simulated crash 2
open "$APP"; sleep 3
check "two crashes in a row = safe mode" "$(defaults read $D guard.strikes)" "2"

pkill -x PimpMyMacbook; sleep 1             # clean quit resets
check "clean quit resets strikes" "$(defaults read $D guard.strikes)" "0"
open "$APP"; sleep 2
check "Charger module back on" "$(defaults read $D module.charger.enabled)" "1"
echo "$pass passed, $fail failed"
