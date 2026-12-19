#!/usr/bin/env bash
# usage: rr_do.sh <local_script>
set -u
ADB="${ADB:-adb}"
export MSYS2_ARG_CONV_EXCL='*'
"$ADB" shell "rm -f /data/local/tmp/rr.done /data/local/tmp/rr.out" >/dev/null 2>&1
"$ADB" push "$1" /data/local/tmp/rr.cmd >/dev/null 2>&1 || { echo "push fail"; exit 2; }
for i in $(seq 1 300); do
  if [ "$("$ADB" shell 'cat /data/local/tmp/rr.done 2>/dev/null' 2>/dev/null | tr -d '\r')" = "DONE" ]; then break; fi
  sleep 0.2
done
"$ADB" shell "cat /data/local/tmp/rr.out; rm -f /data/local/tmp/rr.done /data/local/tmp/rr.out" 2>&1 | tr -d '\r'
