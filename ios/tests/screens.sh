#!/bin/bash
# Opens each main screen in the simulator against tests/mock.py (made-up titles, no real server) and saves pictures and logs.
set -u
cd "$(dirname "$0")/../.." || exit 1
B=org.example.marquee
T="${RUNNER_TEMP:-/tmp}"
mkdir -p screens
xcodebuild -project ios/Marquee.xcodeproj -target Marquee -configuration Debug -sdk iphonesimulator -arch "$(uname -m)" \
  SYMROOT="$T/sim" OBJROOT="$T/simobj" CODE_SIGNING_ALLOWED=NO build | grep -E 'error:|BUILD ' ; test "${PIPESTATUS[0]}" = 0 || exit 1
runtime=$(xcrun simctl list runtimes | grep -E '^iOS 26' | tail -1 | grep -oE 'com\.apple\S+')
U=$(xcrun simctl create Marquee-Test "iPhone 17" "$runtime") || exit 1
trap 'xcrun simctl delete "$U"; kill $mock 2>/dev/null' EXIT
xcrun simctl boot "$U" && xcrun simctl bootstatus "$U" > /dev/null
python3 ios/tests/mock.py & mock=$!
codesign --force -s - "$T/sim/Debug-iphonesimulator/Marquee.app" # background downloads want a signature
xcrun simctl install "$U" "$T/sim/Debug-iphonesimulator/Marquee.app" || exit 1
shot() {
  name=$1; wait=$2; shift 2
  xcrun simctl terminate "$U" $B 2>/dev/null
  xcrun simctl launch --stderr="$PWD/screens/$name.log" "$U" $B -server http://127.0.0.1:8123 -host http://127.0.0.1:8123 "$@" || exit 1
  sleep "$wait"; xcrun simctl io "$U" screenshot "screens/$name.png"
}
shot home 25 -tab home
shot film 12 -open m0
shot show 12 -tab shows -open s0
shot movies 12 -tab movies
shot music 14 -tab music -album al0
shot player 22 -tab music -album al0 -player YES
shot search 14 -tab search -find tune
shot spotify 14 -tab search -find spotify:playlist:0123456789012345678901
grep -q 'POST /api/import/spotify' ~/mock.log && echo "SPOTIFY import asked for" || echo "SPOTIFY import was never asked for"
shot video 14 -film m0
shot converted 20 -film m1
shot online 22 -tab music -online YES
shot mix 45 -tab music -album almix -seek 50 -player YES
shot saving 14 -tab music -part Downloaded -album al0 -save YES
kill $mock; sleep 1
shot offline 20 -tab music
# Small copies in the log, for when the artifact can't be opened.
for n in mix saving offline; do sips -s format jpeg -s formatOptions 45 -Z 760 "screens/$n.png" --out "$T/$n.jpg" > /dev/null && echo "PICTURE $n $(base64 -i "$T/$n.jpg" | tr -d '\n')"; done
cp ~/mock.log screens/server.log
grep -hE 'Marquee:|REHEARSAL|MIXCHECK' screens/*.log | cut -c1-600
