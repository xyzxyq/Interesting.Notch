#!/usr/bin/env python3
"""Check local launch isolation without signalling any running applications."""
from pathlib import Path
import subprocess

script = Path(__file__).resolve().parents[1] / 'script/build_and_run.sh'
source = script.read_text()
subprocess.run(['bash', '-n', script], check=True)
assert 'pkill' not in source and 'kill -KILL' not in source
assert source.index('python3 scripts/sign-development.py') < source.index('\nstop_local_build\n') < source.index('mv "$APP_BUNDLE"')
guard = source[source.index('stop_local_build()'):source.index('cd "$ROOT_DIR"')]
fixture = r'''
set -eu
APP_BINARY="/test user/Applications/InterestingNotch Debug.app/Contents/MacOS/Interesting Notch"
pgrep() { [ -n "$pids" ] && echo "$pids"; }
ps() {
  if [ "$3" = 1 ]; then echo "$APP_BINARY"
  else echo "/Applications/Interesting Notch.app/Contents/MacOS/Interesting Notch"; fi
}
sleep() { :; }
kill() { [ "$*" = "-TERM 1" ] || exit 4; calls=$((calls + 1)); pids="$after"; }
calls=0
after=""
pids=""
stop_local_build
pids="1 2"
if stop_local_build; then exit 5; fi
[ "$calls" = 0 ]
pids=1
stop_local_build
[ "$calls" = 1 ]
pids=1
after=1
if stop_local_build; then exit 6; fi
[ "$calls" = 2 ]
'''
subprocess.run(['bash', '-c', guard + fixture], check=True, capture_output=True)
print("PASS: sign before replacing, preserve other apps, stop only the selected local build, refuse on timeout")
