#!/bin/zsh
# Runs the app's study scenarios (MyApp/Support/StudyScenarios.swift) on a connected iPad:
# builds and installs a debug build once, then launches each scenario with the console
# attached, captures a screenshot when it's ready, and reports PASS/FAIL.
#
#   tools/run_scenarios.sh                       # all scenarios, first connected iPad
#   tools/run_scenarios.sh last-correct last-chain
#   DEVICE=<udid> OUT=/path/to/results tools/run_scenarios.sh
#   SKIP_BUILD=1 tools/run_scenarios.sh          # reuse the last build (still installs it)
#
# Output: $OUT/<scenario>.log and $OUT/<scenario>.png, plus a summary. Exit 1 on any FAIL.
set -u
setopt null_glob
ROOT=${0:A:h:h}
BUNDLE=com.ravonhenson.mathdb
DERIVED=${DERIVED:-$ROOT/build/scenarios}
OUT=${OUT:-$ROOT/build/scenario-results}
ALL=(last-correct last-wrong last-chain last-chain-wrong circle-earlier circle-wrong blank note-to-card
     notes-tap-toggles card-enter-exit card-tap-keeps-kind card-faces card-add card-existing-set card-no-handwriting
     card-add-disabled card-writing card-undo card-open-note card-open-deleted-note card-study
     box-whole-line box-part-of-line box-two-lines box-remove box-mix-tools box-leave
     study-tap-toggles-kind
     samples-off-saves-nothing samples-consent-cancel samples-fix samples-confirm samples-study-correct
     samples-study-wrong samples-turn-off samples-delete samples-export
     pdf-import pdf-pages pdf-search pdf-rename-delete pdf-ink pdf-erase pdf-highlight pdf-postil pdf-tools pdf-workspace pdf-ask pdf-book pdf-chat
     folders-create-move folders-manage cards-folder-set study-all-due set-detail-pane pdf-card-circle pdf-card-write-math pdf-card-clear pdf-card-selection pdf-card-show-in-pdf
     pdf-card-read-math)
SCENARIOS=(${@:-$ALL})

# SIM=<simulator udid> runs on a simulator instead of the iPad (booted if needed).
if [[ -n ${SIM:-} ]]; then
  xcrun simctl boot $SIM 2>/dev/null
  xcrun simctl bootstatus $SIM -b > /dev/null 2>&1
  DEVICE=$SIM
fi
DEVICE=${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPad/ && /(available|connected)/ && /physical/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) { print $i; exit } }')}
if [[ -z $DEVICE ]]; then
  echo "No connected iPad found. Set DEVICE=<udid> (see: xcrun devicectl list devices)." >&2
  exit 2
fi
mkdir -p $OUT

if [[ -z ${SKIP_BUILD:-} ]]; then
  echo "▸ Building for $DEVICE"
  if ! xcodebuild -project $ROOT/mathdb.xcodeproj -scheme MyApp -destination "id=$DEVICE" \
       -derivedDataPath $DERIVED -allowProvisioningUpdates build > $OUT/build.log 2>&1; then
    grep -E "error:" $OUT/build.log | sort -u | head -20
    echo "✘ Build failed (full log: $OUT/build.log)"; exit 2
  fi
fi
echo "▸ Installing"
if [[ -n ${SIM:-} ]]; then
  if ! xcrun simctl install $SIM $DERIVED/Build/Products/Debug-iphonesimulator/mathdb.app > $OUT/install.log 2>&1; then
    cat $OUT/install.log; echo "✘ Install failed"; exit 2
  fi
elif ! xcrun devicectl device install app --device $DEVICE $DERIVED/Build/Products/Debug-iphoneos/mathdb.app > $OUT/install.log 2>&1 \
     || ! grep -q "App installed" $OUT/install.log; then
  cat $OUT/install.log; echo "✘ Install failed"; exit 2
fi

passed=0; failed=0; summary=()
for name in $SCENARIOS; do
  log=$OUT/$name.log
  echo "▸ $name"
  if [[ -n ${SIM:-} ]]; then
    xcrun simctl launch --console-pty --terminate-running-process $SIM $BUNDLE -uiScenario $name > $log 2>&1 &
  else
    xcrun devicectl device process launch --terminate-existing --console --device $DEVICE $BUNDLE -uiScenario $name > $log 2>&1 &
  fi
  pid=$!
  # Take a screenshot for each SNAP (and the older single SCREENSHOT) until the app
  # quits on its own, or give up after 4 minutes.
  rm -f $OUT/$name.png $OUT/$name-*.png
  taken=()
  for i in {1..480}; do
    for label in $(grep -oE "SCENARIO (SNAP $name [^ ]+|SCREENSHOT $name)" $log | tr -d '\r' | awk '{ print ($2 == "SNAP") ? $4 : "final" }'); do
      if (( ! ${taken[(Ie)$label]} )); then
        taken+=($label)
        file=$OUT/$name-$label.png
        [[ $label == final ]] && file=$OUT/$name.png
        if [[ -n ${SIM:-} ]]; then
          xcrun simctl io $SIM screenshot $file > /dev/null 2>&1
        else
          xcrun devicectl device capture screenshot --device $DEVICE --destination $file > /dev/null 2>&1
        fi
      fi
    done
    kill -0 $pid 2>/dev/null || break
    sleep 0.5
  done
  kill $pid 2>/dev/null
  if grep -q "could not be, unlocked" $log; then
    echo "✘ The iPad is locked. Unlock it (and keep it awake) and run again."; exit 3
  fi
  result=$(grep -m1 "SCENARIO RESULT" $log)
  if [[ $result == *" PASS "* ]]; then
    passed=$((passed + 1)); summary+=("✔ ${result#SCENARIO RESULT }")
  else
    failed=$((failed + 1)); summary+=("✘ ${result:-SCENARIO RESULT $name FAIL no result (see $log)}")
  fi
  echo "  ${summary[-1]}"
  grep -E "SCENARIO (LINES|ERROR)|SCENARIO CHECK .* FAIL" $log | sed 's/^/    /'
done

echo
echo "Scenarios: $passed passed, $failed failed. Logs and screenshots: $OUT"
for line in $summary; do echo "  $line"; done
[[ $failed -eq 0 ]]
