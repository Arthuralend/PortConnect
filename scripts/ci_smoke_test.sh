#!/usr/bin/env bash
# CI only: does on a clean Mac what a user does in the app, through portconnect-cli,
# and writes everything to build/ci-logs.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$(swift build -c release --arch arm64 --package-path "$REPO" --show-bin-path)/portconnect-cli"
LOGS="$REPO/build/ci-logs"
mkdir -p "$LOGS"
export PORTCONNECT_HOME="${RUNNER_TEMP:-/tmp}/portconnect-home"
rm -rf "$PORTCONNECT_HOME"
FAILED=0
step() { echo; echo "######## $*"; }
check() { local name="$1"; shift; step "$name"; if "$@"; then echo "OK: $name"; else echo "FAIL($?): $name"; FAILED=1; fi; }

{
step "system"; sw_vers; uname -m; df -h "$HOME" | tail -1
step "rosetta"; ls /Library/Apple/usr/libexec/oah/ 2>&1 | head -3; arch -x86_64 /usr/bin/true && echo "rosetta works"

step "diagnostics: where Wine builds live"
"$CLI" repos Gcenx | grep -iE "wine|gptk|porting|crossover|dxvk" || true
"$CLI" releases Gcenx/macOS_Wine_builds | head -60 || true
"$CLI" releases Gcenx/game-porting-toolkit | head -30 || true
"$CLI" releases Gcenx/DXVK-macOS | head -20 || true

check "channels resolve" "$CLI" channels
CHANNEL="${SMOKE_CHANNEL:-gptk}"
check "install $CHANNEL" "$CLI" runtime-install "$CHANNEL"
if ! "$CLI" runtimes | grep -q .; then
  echo "falling back to wine-stable"
  check "install wine-stable" "$CLI" runtime-install wine-stable
fi
"$CLI" runtimes
GPTK_ROOT="$("$CLI" runtimes | awk -F'\t' '/^gptk/ {print $NF; exit}')"
if [[ -n "$GPTK_ROOT" ]]; then
  step "gptk runtime layout"
  ls "$GPTK_ROOT" "$GPTK_ROOT/bin" "$GPTK_ROOT/lib" 2>&1 | head -40
  ls "$GPTK_ROOT/lib/external" 2>&1 | head
  find "$GPTK_ROOT/.." -maxdepth 3 | head -30
fi

check "create bottle" "$CLI" create "Smoke Test"
"$CLI" bottles
check "cmd ver" "$CLI" wine smoke-test cmd /c ver
check "registry ProductName" "$CLI" wine smoke-test reg query "HKLM\\Software\\Microsoft\\Windows NT\\CurrentVersion" /v ProductName
check "registry RetinaMode" "$CLI" wine smoke-test reg query "HKCU\\Software\\Wine\\Mac Driver" /v RetinaMode
check "dxvk download" "$CLI" dxvk-download
check "backend dxvk" "$CLI" set smoke-test backend dxvk
check "run with dxvk (cmd)" "$CLI" run smoke-test 'C:\windows\system32\cmd.exe' /c echo dxvk-run-ok
ls -la "$PORTCONNECT_HOME/Bottles/smoke-test/prefix/drive_c/windows/system32/" | grep -iE "d3d11|dxgi" || true
cat "$PORTCONNECT_HOME"/Logs/*.log 2>/dev/null | tail -20
check "backend back to wined3d" "$CLI" set smoke-test backend wined3d

with_timeout() {  # seconds command…  (macOS has no timeout(1))
  local limit="$1"; shift
  "$@" & local pid=$!
  ( sleep "$limit"; kill "$pid" 2>/dev/null ) & local watchdog=$!
  wait "$pid"; local rc=$?
  kill "$watchdog" 2>/dev/null
  return $rc
}

step "steam install (best effort, 15 min max)"
if with_timeout 900 "$CLI" store-install smoke-test steam; then echo "OK: steam installed"; else echo "WARN: steam install did not finish ($?)"; fi
"$CLI" programs smoke-test
"$CLI" kill smoke-test
step "result: FAILED=$FAILED"
} 2>&1 | tee "$LOGS/smoke.log"

grep -q "result: FAILED=0" "$LOGS/smoke.log"
