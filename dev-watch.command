#!/bin/bash
# AgentCut dev watcher: rebuilds and reinstalls on every source change.
# Writes build.log (full output) and build.status (OK / FAILED / BUILDING). Keep this window open.
cd "$(dirname "$0")"
last=""
echo "AgentCut dev watcher running in $(pwd). Keep this window open; close it to stop."
while true; do
  sig=$(find Sources Package.swift Resources build.sh -type f -exec stat -f '%m %N' {} + 2>/dev/null | md5)
  if [ "$sig" != "$last" ]; then
    last="$sig"
    echo "BUILDING $(date '+%H:%M:%S')" > build.status
    echo "=== build started $(date '+%H:%M:%S')"
    if ./build.sh > build.log 2>&1; then
      echo "OK $(date '+%H:%M:%S')" > build.status
    else
      echo "FAILED $(date '+%H:%M:%S')" > build.status
    fi
    cat build.status
  fi
  sleep 3
done
