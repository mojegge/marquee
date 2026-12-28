#!/usr/bin/env bash
# Runs every test file and lists the ones that fail: bash tests/run.sh, or bash tests/run.sh tests/swipe.js for some of them.
# Each file gets its own process: some Python tests swap out shared modules and break others in the same run.
# Needs Node with Playwright, ffmpeg, and Python with numpy and mutagen.
cd "$(dirname "$0")/.." || exit 1
export PYTHONDONTWRITEBYTECODE=1
[ $# -gt 0 ] || set -- tests/*.js tests/test_*.py
failed=()
for f in "$@"; do
  case $f in *.py) run=(python3 -m unittest "$f");; *) run=(node "$f");; esac
  start=$SECONDS
  if out=$(timeout 300 "${run[@]}" 2>&1); then
    echo "ok    $f ($((SECONDS-start))s)"
  else
    echo "FAIL  $f ($((SECONDS-start))s)"; echo "$out"; failed+=("$f")
  fi
done
echo
if [ ${#failed[@]} -gt 0 ]; then
  echo "${#failed[@]} of $# test files failed: ${failed[*]}"
  [ -z "$GITHUB_ACTIONS" ] || echo "::error title=Website tests failed::${failed[*]}"
  exit 1
fi
echo "All $# test files passed."
