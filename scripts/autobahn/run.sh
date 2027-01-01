#!/bin/sh
# The Autobahn conformance run against mooncat's WebSocket bridge: framing, fragments, UTF-8, close
# handling, limits and permessage-deflate. Needs Docker.
#
#     sh scripts/autobahn/run.sh
#
# The endpoint is `src/examples/05-websocket-echo`. The container shares the host's network so that
# ws://127.0.0.1:9001 reaches it. Cases are split into three sequential phases (core, 12.*, 13.*)
# with a fresh server and wstest container per phase to bound peak memory while covering all 343 cases.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(dirname "$(dirname "$here")")
cd "$root"

# Release, or the compressed cases take hours: deflate is an order of magnitude slower in a debug build.
moon build src/examples/05-websocket-echo --target native --release
bin="./_build/native/release/build/examples/05-websocket-echo/05-websocket-echo.exe"

endpoint=""
cleanup() {
  if [ -n "$endpoint" ]; then
    kill "$endpoint" 2>/dev/null || true
    wait "$endpoint" 2>/dev/null || true
    endpoint=""
  fi
}
trap cleanup EXIT

mkdir -p _build/autobahn

run_phase() {
  phase="$1"
  cases_json="$2"
  cfg="$root/_build/autobahn/phase-$phase.json"
  outdir="$root/_build/autobahn/phase-$phase"
  rm -rf "$outdir"
  mkdir -p "$outdir"
  cat > "$cfg" <<EOF
{
  "outdir": "/reports/phase-$phase",
  "servers": [
    {
      "agent": "mooncat",
      "url": "ws://127.0.0.1:9001"
    }
  ],
  "cases": $cases_json,
  "exclude-cases": [],
  "exclude-agent-cases": {}
}
EOF

  echo "=== Autobahn phase $phase ==="
  "$bin" &
  endpoint=$!
  sleep 1

  docker run --rm --network host \
    -e PYTHONUNBUFFERED=1 \
    -v "$root/_build/autobahn:/reports" \
    crossbario/autobahn-testsuite \
    wstest -m fuzzingclient -s "/reports/phase-$phase.json"

  cleanup
  python3 "$here/summary.py" "$outdir/index.json"
}

run_phase 1 '["1.*", "2.*", "3.*", "4.*", "5.*", "6.*", "7.*", "9.1.*", "9.2.*", "9.7.*", "9.8.*", "10.*"]'
run_phase 2 '["12.1.*", "12.2.*"]'
run_phase 3 '["13.1.*", "13.2.*"]'
