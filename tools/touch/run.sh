#!/bin/zsh
# Real-touch test of PDF card making on the simulator: circles the front, taps the Back
# slot, circles the back, with real touch events (the scenarios press controls directly
# and can't catch gesture fights). Install the app first (tools/run_scenarios.sh does).
#   SIM=<udid> [PENCIL=1] [FRONT=x1,y1,x2,y2] [BACK=x1,y1,x2,y2] OUT=dir tools/touch/run.sh
# PENCIL=1 sets the app's gestures up as with "Only Draw with Apple Pencil", a finger
# standing in for the Pencil. Screenshots: 0-open, 1-front, 2-back-picked, 3-back.
# LARGE_TEXT=1: the simulator is set to an accessibility text size.
# ONLY=TouchTests, FolderTouchTests, EraseTouchTests, AskTouchTests, BookTouchTests, ChatTouchTests
# WorkspaceTouchTests or PostilTouchTests runs one; PostilTouchTests needs MARKER=x,y, where the first postil's
# marker is on screen (see postil-2-marker.png); folders-*.png, erase-*.png, ask-*.png, book-*.png and chat-*.png are those tests'.
set -e
HERE=${0:A:h}
OUT=${OUT:A}; mkdir -p $OUT
cd $HERE
TEST_RUNNER_OUT=$OUT TEST_RUNNER_MARKER=$MARKER TEST_RUNNER_LARGE_TEXT=${LARGE_TEXT:-0} TEST_RUNNER_PENCIL=${PENCIL:-0} TEST_RUNNER_FRONT=$FRONT TEST_RUNNER_BACK=$BACK \
  xcodebuild test -project Touch.xcodeproj -scheme Touch -destination "id=$SIM" ${ONLY:+-only-testing:Touch/$ONLY} \
  -derivedDataPath ${DERIVED:-$HERE/../../build/touch} CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "error:|XCTAssert|failed|TEST (SUCCEEDED|FAILED)"
