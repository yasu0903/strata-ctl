#!/usr/bin/env bash
# strata-ctl.sh - control the Strata server that runs on the Windows side, from WSL.
#
#   ./strata-ctl.sh start [-w]     start the preset in a new PowerShell window (minimized; -w: a normal window)
#   ./strata-ctl.sh stop           stop the model (frees VRAM and RAM)
#   ./strata-ctl.sh restart [-w]
#   ./strata-ctl.sh status         is it serving? (API, Strata's own status, GPU memory)
#   ./strata-ctl.sh monitor        open Strata's monitor in a new PowerShell window
#   ./strata-ctl.sh logs [server|engine] [-f]
#   ./strata-ctl.sh test ["prompt"]   one chat request; prints the answer and tok/s
#
# Environment: STRATA_PRESET (default Qwen36), STRATA_PORT (default 8080), STRATA_START_TIMEOUT seconds (default 300).
set -euo pipefail

PRESET="${STRATA_PRESET:-Qwen36}"
PORT="${STRATA_PORT:-8080}"
URL="http://127.0.0.1:${PORT}"
START_TIMEOUT="${STRATA_START_TIMEOUT:-300}"

die() { echo "strata-ctl: $*" >&2; exit 1; }

command -v powershell.exe >/dev/null || die "powershell.exe not found (is WSL interop enabled?)"

# PowerShell from a Windows drive, so it does not warn about a \\wsl$ working directory
ps_run() { (cd /mnt/c && powershell.exe -NoProfile -NonInteractive -Command "$1") | tr -d '\r'; }

LOCALAPPDATA_WIN="$(ps_run '$env:LOCALAPPDATA')"
[ -n "$LOCALAPPDATA_WIN" ] || die "could not read %LOCALAPPDATA% from Windows"
STRATA_CMD_WIN="${LOCALAPPDATA_WIN}\\Strata\\terminal\\current\\bin\\strata.cmd"
STRATA_DIR="$(wslpath -u "${LOCALAPPDATA_WIN}\\Strata")"
[ -f "$STRATA_DIR/terminal/current/bin/strata.cmd" ] || die "Strata Terminal is not installed ($STRATA_CMD_WIN)"

# the log files are named after the preset in lower case (launch-qwen36.server.log, qwen36.engine.log)
NAME="$(printf '%s' "$PRESET" | tr '[:upper:]' '[:lower:]')"
SERVER_LOG="$STRATA_DIR/runtime/launch-${NAME}.server.log"
ENGINE_LOG="$STRATA_DIR/launch/${NAME}.engine.log"

# run strata.cmd with the given arguments (each one quoted for PowerShell)
strata_win() {
    local args="" a
    for a in "$@"; do args+=" '${a//\'/\'\'}'"; done
    ps_run "& '${STRATA_CMD_WIN}'${args}"
}

is_ready() { curl -sf -m 3 "$URL/v1/models" 2>/dev/null | grep -q '"loaded"'; }

wait_until() {   # wait_until ready|down SECONDS
    local want="$1" limit="$2" t=0
    while [ "$t" -lt "$limit" ]; do
        if [ "$want" = ready ] && is_ready; then echo; return 0; fi
        if [ "$want" = down ] && ! curl -sf -m 2 "$URL/v1/models" >/dev/null 2>&1; then echo; return 0; fi
        printf '.'
        sleep 3
        t=$((t + 3))
    done
    echo
    return 1
}

cmd_start() {
    local style=Minimized
    [ "${1:-}" = "-w" ] && style=Normal
    if is_ready; then
        echo "already serving at $URL/v1"
        return 0
    fi
    local inner="& '${STRATA_CMD_WIN}' launch --preset '${PRESET}' --no-tui"
    ps_run "Start-Process powershell -WindowStyle ${style} -ArgumentList '-NoExit','-Command',\"${inner}\""
    printf 'starting preset %s (window: %s, closing it stops the model) ' "$PRESET" "$style"
    if wait_until ready "$START_TIMEOUT"; then
        echo "ready: $URL/v1"
    else
        echo "not ready after ${START_TIMEOUT}s; see: $0 logs server" >&2
        return 1
    fi
}

cmd_stop() {
    if ! curl -sf -m 3 "$URL/v1/models" >/dev/null 2>&1; then
        echo "not running"
        return 0
    fi
    strata_win launch --stop --preset "$PRESET"
    printf 'waiting for the port to close '
    wait_until down 60 && echo "stopped" || { echo "still answering on $URL" >&2; return 1; }
}

cmd_status() {
    if is_ready; then
        echo "API: serving at $URL/v1"
        curl -sf -m 3 "$URL/v1/models" | python3 -c 'import sys,json
for m in json.load(sys.stdin)["data"]:
    print("  model:", m["id"], "| context:", m.get("meta", {}).get("n_ctx"), "|", m.get("status", {}).get("value"))'
    else
        echo "API: not serving at $URL/v1"
    fi
    echo "Strata:"
    strata_win launch --status | sed 's/^/  /'
    if command -v nvidia-smi >/dev/null; then
        echo "GPU:"
        nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu --format=csv,noheader | sed 's/^/  /'
    fi
}

cmd_monitor() {
    local inner="& '${STRATA_CMD_WIN}' monitor --url '${URL}'"
    ps_run "Start-Process powershell -ArgumentList '-NoExit','-Command',\"${inner}\""
    echo "monitor opened in a new PowerShell window"
}

cmd_logs() {
    local which="server" follow=""
    for a in "$@"; do
        case "$a" in
            server|engine) which="$a" ;;
            -f) follow=1 ;;
            *) die "logs takes server|engine and -f" ;;
        esac
    done
    local f="$SERVER_LOG"
    [ "$which" = engine ] && f="$ENGINE_LOG"
    [ -f "$f" ] || die "no log yet: $f"
    if [ -n "$follow" ]; then tail -n 40 -f "$f"; else tail -n 40 "$f"; fi
}

cmd_test() {
    local prompt="${1:-日本の首都はどこ？一言で答えて。}"
    is_ready || die "not serving at $URL (run: $0 start)"
    PROMPT="$prompt" python3 - "$URL" <<'EOF'
import json, os, sys, urllib.request
body = {"messages": [{"role": "user", "content": os.environ["PROMPT"]}], "max_tokens": 2048}
req = urllib.request.Request(sys.argv[1] + "/v1/chat/completions", json.dumps(body).encode(),
                             {"Content-Type": "application/json"})
d = json.load(urllib.request.urlopen(req, timeout=600))
print(d["choices"][0]["message"].get("content"))
t = d.get("timings") or {}
print(f"-- {t.get('predicted_n')} tokens at {t.get('predicted_per_second')} tok/s "
      f"(prompt {t.get('prompt_n')} tokens at {t.get('prompt_per_second')} tok/s)")
EOF
}

case "${1:-}" in
    start) shift; cmd_start "$@" ;;
    stop) cmd_stop ;;
    restart) shift; cmd_stop; cmd_start "$@" ;;
    status) cmd_status ;;
    monitor) cmd_monitor ;;
    logs) shift; cmd_logs "$@" ;;
    test) shift; cmd_test "$@" ;;
    *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
