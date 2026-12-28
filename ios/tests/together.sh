#!/bin/bash
# Watch together in the simulator, against the real room code in server/together.py and a pretend friend (see mock.py).
# Fails if any step of Together.rehearse does.
set -u
cd "$(dirname "$0")/../.." || exit 1
B=org.example.marquee
T="${RUNNER_TEMP:-/tmp}"
mkdir -p party
xcodebuild -project ios/Marquee.xcodeproj -target Marquee -configuration Debug -sdk iphonesimulator -arch "$(uname -m)" \
  SYMROOT="$T/sim" OBJROOT="$T/simobj" CODE_SIGNING_ALLOWED=NO build | grep -E 'error:|BUILD ' ; test "${PIPESTATUS[0]}" = 0 || exit 1
runtime=$(xcrun simctl list runtimes | grep -E '^iOS 26' | tail -1 | grep -oE 'com\.apple\S+')
U=$(xcrun simctl create Marquee-Party "iPhone 17" "$runtime") || exit 1
trap 'xcrun simctl delete "$U"; kill $mock 2>/dev/null' EXIT
xcrun simctl boot "$U" && xcrun simctl bootstatus "$U" > /dev/null
xcrun simctl install "$U" "$T/sim/Debug-iphonesimulator/Marquee.app" || exit 1
serve() {
  xcrun simctl terminate "$U" $B 2>/dev/null # or the last app would bring its old room along to the new server
  kill "${mock:-}" 2>/dev/null; wait "${mock:-}" 2>/dev/null; FRIEND=$1 python3 ios/tests/mock.py & mock=$!
  for n in $(seq 1 60); do curl -s -m 2 -o /dev/null http://127.0.0.1:8123/System/Info/Public && return; sleep 1; done
  echo "The pretend server didn't start"; exit 1
}
launch() {
  name=$1; shift
  xcrun simctl terminate "$U" $B 2>/dev/null
  xcrun simctl launch --stderr="$PWD/party/$name.log" "$U" $B -server http://127.0.0.1:8123 -host http://127.0.0.1:8123 -winter off "$@" || exit 1
}
picture() { xcrun simctl io "$U" screenshot "party/$1.png" 2>/dev/null; }
serve ""; launch warm -tab home; sleep 25 # the first start of a new simulator is slow
serve ""; launch title -open m2; sleep 12; picture title
serve host; launch invite -tab home; sleep 14; picture invite
serve host; launch code -go together; sleep 12; picture code
serve host; launch join -party join; sleep 40; picture joined; cp ~/mock.log party/join-server.log
serve guest; launch evening -party start
for n in $(seq 1 26); do sleep 5; picture "evening$n"; done
for _ in $(seq 1 12); do grep -q 'closing the film' party/evening.log && break; sleep 5; done
cp ~/mock.log party/evening-server.log
for p in title invite code joined evening3 evening5 evening9 evening12; do
  sips -s format jpeg -s formatOptions 45 -Z 760 "party/$p.png" --out "$T/$p.jpg" > /dev/null && echo "PICTURE $p $(base64 -i "$T/$p.jpg" | tr -d '\n')"
done
echo "Server log:"; head -30 party/join-server.log | cut -c1-160
grep -hE 'ROOM|ROBIN' party/evening-server.log | cut -c1-260
grep -hE 'Marquee:|TOGETHER|REHEARSAL' party/*.log | cut -c1-400
ok=$(cat party/*.log | grep -c 'TOGETHER ok'); bad=$(cat party/*.log | grep -c 'TOGETHER FAILED')
echo "Watch together: $ok of 13 steps passed, $bad failed"
test "$ok" = 13
