#!/bin/bash
# Runs every script in tmpci/scripts against the stub server, filming each.
set -u
here=$(cd "$(dirname "$0")" && pwd); out=/tmp/out; mkdir -p $out
LOG=$out/stub.log node $here/stub/server.mjs & STUB=$!
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']; c=[(r,x) for r in d for x in d[r] if 'iOS' in r and x['name'].startswith('iPhone')]
pick=[x for r,x in sorted(c,key=lambda t:t[0],reverse=True) if x['name'] in ('iPhone 17','iPhone 16','iPhone 17 Pro','iPhone 16 Pro')]
print((pick or [x for _,x in c])[0]['udid'])")
xcrun simctl list devices | grep $udid
xcrun simctl boot $udid; xcrun simctl bootstatus $udid -b >/dev/null
xcrun simctl status_bar $udid override --time 9:41 --batteryLevel 100 --batteryState charged
run=$(ls /tmp/dd/Build/Products/*.xctestrun | head -1); fail=0
for p in "$@"; do f=$(ls $here/scripts/$p-*.txt | head -1)
  n=$(basename $f .txt); mkdir -p $out/$n
  s=$(grep -v '^#' $f | tr '\n' '|' | sed 's/|$//'); a=$(grep '^#args ' $f | sed 's/^#args //'); e=$(grep '^#env ' $f | sed 's/^#env //')
  if [ -n "$e" ]; then kill $STUB; sleep 1; env $e LOG=$out/stub.log KEEP=1 node $here/stub/server.mjs & STUB=$!; fi
  grep -q '^#keep' $f || xcrun simctl uninstall $udid dev.fallwater.cascade
  xcrun simctl spawn $udid log stream --level debug --style compact --predicate 'process CONTAINS "ascade"' > $out/$n/raw.log 2>/dev/null & L=$!
  xcrun simctl io $udid recordVideo --codec h264 --force $out/$n/video.mp4 >/dev/null 2>&1 & V=$!
  TEST_RUNNER_SCRIPT="$s" TEST_RUNNER_OUT_DIR=$out/$n TEST_RUNNER_APP_ARGS="$a" \
    perl -e 'alarm 700; exec @ARGV' xcodebuild test-without-building -xctestrun $run -destination "id=$udid" -only-testing:CascadeiOSUITests/TapScript/testScript > $out/$n/log.txt 2>&1 || { echo "== $n FAILED"; grep -E "error:|failed" $out/$n/log.txt | head -5; fail=1; xcrun simctl io $udid screenshot $out/$n/at-failure.png >/dev/null 2>&1; }
  pkill -INT -f 'simctl io .*recordVideo'; for i in $(seq 15); do kill -0 $V 2>/dev/null || break; sleep 1; done; pkill -9 -f recordVideo
  kill $L; grep -E 'HANDOVER|\[Cascade\]|Fatal' $out/$n/raw.log | tail -400 > $out/$n/app.log; wc -l $out/$n/raw.log; rm -f $out/$n/raw.log
done
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i cascade && cp ~/Library/Logs/DiagnosticReports/Cascade* $out/ ; kill $STUB
exit $fail
