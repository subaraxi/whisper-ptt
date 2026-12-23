#!/usr/bin/env bash
# Dictation. Hold the shortcut key to talk, let go to transcribe and paste.
# whisper-ptt-keys.service reports the release. If it is not running: press once to start, again to stop.
# Errors and timings: /tmp/whisper-ptt.log
# Settings can be changed with the environment variables below.
set -uo pipefail
umask 077

SELF="$(readlink -f "$0")"
HELPER="$(dirname "$SELF")/whisper-ptt-text.py"
WHISPER_DIR="${WHISPER_PTT_DIR:-$HOME/tools/whisper.cpp}"
LOG="${WHISPER_PTT_LOG:-/tmp/whisper-ptt.log}"
MAX_SECONDS="${WHISPER_PTT_MAX:-120}"
SOUNDS="${WHISPER_PTT_SOUNDS:-1}"
SERVER="${WHISPER_PTT_SERVER:-http://127.0.0.1:8178}"
SERVICE="whisper-server.service"
FALLBACK_BIN="$WHISPER_DIR/build/bin/whisper-cli"
FALLBACK_MODEL="$WHISPER_DIR/models/ggml-base.bin"

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export YDOTOOL_SOCKET="$XDG_RUNTIME_DIR/.ydotool_socket"
DIR="$XDG_RUNTIME_DIR/whisper-ptt"
PID_FILE="$DIR/pid"
WAV="$DIR/rec.wav"
REPLY="$DIR/reply.json"
CLIP="$DIR/clipboard"
NOTE_ID="$DIR/notification-id"
KEY="$DIR/key"            # pressed / released, written by whisper-ptt-keys.py
mkdir -p "$DIR"

[ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 1000000 ] && : > "$LOG"
exec 2>>"$LOG"
log() { printf '%s [%s] %s\n' "$(date '+%F %T.%3N')" "$$" "$*" >&2; }

# fd 9 is the lock. Programs that stay alive after this script must not inherit it (9>&-).
exec 9>"$DIR/lock"

notify() { # icon, milliseconds (0 = stays), title, text
    local old new
    old="$(cat "$NOTE_ID" 2>/dev/null)"
    [[ "$old" =~ ^[0-9]+$ ]] || old=0
    new="$(timeout 2 notify-send -p -r "$old" -e -a "Whisper Dictation" -i "$1" -t "$2" "$3" "${4:-}" 9>&-)" \
        && printf '%s' "$new" > "$NOTE_ID"
}

sound() {
    [ "$SOUNDS" = 1 ] || return 0
    pw-play --volume=0.4 "/usr/share/sounds/ocean/stereo/$1.oga" </dev/null >/dev/null 2>&1 9>&- &
}

fail() {
    log "FAILED: $1"
    notify dialog-error 6000 "Dictation failed" "$1"
    sound completion-fail
}

# The start time makes sure a reused PID is never mistaken for our recorder.
start_time() { local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1; s="${s##*) }"; set -- $s; echo "${20}"; }
is_recorder() { [ -n "${1:-}" ] && [ -n "${2:-}" ] && [ "$(start_time "$1")" = "$2" ]; }

start_recording() {
    local pid started i
    rm -f "$WAV"
    pw-record --rate=16000 --channels=1 --format=s16 "$WAV" </dev/null >/dev/null 9>&- &
    pid=$!
    started="$(start_time "$pid")"
    echo "$pid $started" > "$PID_FILE"

    # Say "Listening" only when sound is really arriving.
    for ((i = 0; i < 60; i++)); do
        [ "$(stat -c %s "$WAV" 2>/dev/null || echo 0)" -gt 200 ] && break
        is_recorder "$pid" "$started" || break
        sleep 0.05
    done
    if ! is_recorder "$pid" "$started" || ((i == 60)); then
        kill "$pid" 2>/dev/null
        rm -f "$PID_FILE" "$WAV"
        fail "The microphone did not start."
        return 1
    fi
    setsid "$SELF" --watch "$pid" "$started" </dev/null >/dev/null 9>&- &
    log "recording, pid $pid"
    if [ -f "$KEY" ]; then
        notify audio-input-microphone 0 "Listening..." "Let go of the key to stop."
    else
        notify audio-input-microphone 0 "Listening..." "Press the key again to stop."
    fi
    sound button-pressed
}

stop_recorder() {
    local pid="$1" started="$2" i
    rm -f "$PID_FILE"   # first, so the watcher knows this stop is intended
    sleep 0.15          # keep the end of the last word
    kill -INT "$pid" 2>/dev/null
    for ((i = 0; i < 40; i++)); do
        is_recorder "$pid" "$started" || return 0
        sleep 0.05
    done
    log "recorder ignored INT, killing it"
    kill -KILL "$pid" 2>/dev/null
}

server_ready() { curl -fs --max-time 1 "$SERVER/health" >/dev/null 2>&1; }

post() { # language, extra curl arguments
    local lang="$1"; shift
    curl -fsS --connect-timeout 1 --max-time 30 -o "$REPLY" \
        -F "file=@$WAV" -F "language=$lang" -F response_format=verbose_json -F max_len=100000 "$@" "$SERVER/inference"
}

ask_server() {
    local lang
    post auto -F no_language_probabilities=true || return 1
    lang="$(python3 "$HELPER" lang < "$REPLY")" || return 1
    case "$lang" in en|fr|ar) ;; *)
        post auto || return 1
        log "heard '$lang', trying again with '$(python3 "$HELPER" best < "$REPLY")'"
        lang="$(python3 "$HELPER" best < "$REPLY")"
        post "$lang" -F no_language_probabilities=true || return 1 ;;
    esac
    log "language: $lang"
}

transcribe() { # prints the clean text
    local i
    if ask_server; then
        python3 "$HELPER" clean "$DB" < "$REPLY"; return
    fi
    log "server did not answer, restarting it"
    if timeout 25 systemctl --user restart "$SERVICE" 9>&-; then
        for ((i = 0; i < 50; i++)); do server_ready && break; sleep 0.2; done
        if ask_server; then
            python3 "$HELPER" clean "$DB" < "$REPLY"; return
        fi
    fi
    log "server still down, using whisper-cli with the base model"
    timeout 90 "$FALLBACK_BIN" -m "$FALLBACK_MODEL" -f "$WAV" -l auto -nt 2>/dev/null > "$REPLY" || return 1
    python3 "$HELPER" clean "$DB" < "$REPLY"
}

save_clipboard() { # sets CLIP_TYPE: a type, "empty" or "skip"
    local types
    CLIP_TYPE=empty CLIP_FLAGS=()
    types="$(timeout 2 wl-paste --list-types 2>/dev/null)" || return 0
    [ -n "$types" ] || return 0
    # Passwords stay marked, so the clipboard history does not store them.
    grep -q 'x-kde-passwordManagerHint' <<< "$types" && CLIP_FLAGS=(--sensitive)
    CLIP_TYPE="$(grep -m1 -x 'text/uri-list' <<< "$types" \
        || grep -m1 -x 'text/plain;charset=utf-8' <<< "$types" \
        || grep -m1 -x 'text/plain' <<< "$types" \
        || grep -m1 -x 'image/png' <<< "$types" \
        || head -n1 <<< "$types")"
    timeout 3 wl-paste -n -t "$CLIP_TYPE" > "$CLIP" || { log "could not save the clipboard"; CLIP_TYPE=skip; }
}

restore_clipboard() { # the dictated text
    [ "$CLIP_TYPE" = skip ] && return 0
    sleep 0.5               # the app needs a moment to read the clipboard
    # If you copied something new in the meantime, leave it alone.
    [ "$(timeout 2 wl-paste -n 2>/dev/null)" = "$1" ] || { log "clipboard changed, not restoring"; return 0; }
    if [ "$CLIP_TYPE" = empty ]; then
        wl-copy --clear 9>&-
    else
        wl-copy "${CLIP_FLAGS[@]}" -t "$CLIP_TYPE" < "$CLIP" >/dev/null 9>&-
    fi
}

send_ctrl_v() { timeout 3 ydotool key 29:1 47:1 47:0 29:0 >/dev/null; }

press_paste() { # sets FRESH=1 when the virtual keyboard was just created
    local made
    FRESH=0
    made="$(stat -c %Y "$YDOTOOL_SOCKET" 2>/dev/null || echo 0)"
    if [ "$made" != 0 ] && (( $(date +%s) - made > 3 )); then
        send_ctrl_v && return 0
    fi
    # KDE ignores keys from a new virtual keyboard for 1 to 1.5 s (measured), without any error.
    log "ydotoold is new or not answering"
    FRESH=1
    if ! ydotool key 0:0 >/dev/null 2>&1; then
        timeout 5 systemctl --user restart ydotoold.service 9>&- || return 1
    fi
    sleep 2
    send_ctrl_v
}

finish_recording() { # pid, start time, paste|copy
    local text level rc t0 ms
    stop_recorder "$1" "$2"
    t0="$(date +%s%3N)"
    level="$(python3 "$HELPER" level "$WAV")"; rc=$?
    log "recorded $level"
    DB="${level##*loudest }"; DB="${DB% dB}"
    [[ "$DB" =~ ^-?[0-9]+$ ]] || DB=0
    case $rc in
        0) ;;
        3) rm -f "$WAV"; notify dialog-information 3000 "Too short" "Hold the key while you talk."; return ;;
        4) rm -f "$WAV"; notify dialog-warning 5000 "No sound heard" "Is the microphone muted?"; sound completion-fail; return ;;
        *) rm -f "$WAV"; fail "The recording could not be read."; return ;;
    esac
    notify view-refresh 0 "Transcribing..."
    if ! text="$(transcribe)"; then
        mv -f "$WAV" "$DIR/failed.wav"
        fail "Whisper gave no answer. Your recording is kept in $DIR/failed.wav"
        return
    fi
    rm -f "$WAV" "$REPLY"
    if [ -z "$text" ]; then
        log "no speech in the recording"
        notify dialog-information 3000 "No speech heard" "Nothing was pasted."
        return
    fi

    save_clipboard
    if ! printf '%s' "$text" | wl-copy -t 'text/plain;charset=utf-8' >/dev/null 9>&-; then
        rm -f "$CLIP"
        fail "Could not copy the text."
        return
    fi
    ms=$(( $(date +%s%3N) - t0 ))
    if [ "$3" = copy ]; then
        log "time limit: ${#text} characters copied, not pasted"
        notify dialog-information 15000 "Stopped after $MAX_SECONDS seconds" "The text is copied. Press Ctrl+V to paste it."
        sound completion-success
    elif press_paste; then
        log "pasted ${#text} characters, $ms ms after the stop"
        notify dialog-ok 2000 "Done" "${text:0:120}"
        sound completion-success
        # After a keyboard restart the paste is less certain, so the text also stays copied.
        [ "$FRESH" = 1 ] || restore_clipboard "$text"
    else
        fail "Could not press Ctrl+V. The text is copied: press Ctrl+V yourself."
    fi
    rm -f "$CLIP"
}

watch_recorder() { # pid, start time: enforce the limit, notice a crash
    local limit=0 now
    timeout "$MAX_SECONDS" tail --pid="$1" -f /dev/null
    [ $? -eq 124 ] && limit=1
    now="$(cat "$PID_FILE" 2>/dev/null)"
    [ "$now" = "$1 $2" ] || return 0          # stopped normally
    flock -w 10 9 || return 0
    now="$(cat "$PID_FILE" 2>/dev/null)"
    [ "$now" = "$1 $2" ] || return 0
    if [ $limit = 1 ]; then
        log "limit of $MAX_SECONDS s reached"
        finish_recording "$1" "$2" copy
    else
        rm -f "$PID_FILE" "$WAV"
        fail "The recording stopped by itself. Use the key to try again."
    fi
}

if [ "${1:-}" = --watch ]; then
    watch_recorder "$2" "$3"
    exit 0
fi

if [ "${1:-}" = --release ]; then
    flock -w 10 9 || exit 0     # a press that is still starting the microphone goes first
    pid='' started=''
    [ -f "$PID_FILE" ] && read -r pid started < "$PID_FILE"
    is_recorder "$pid" "$started" && finish_recording "$pid" "$started" paste
    exit 0
fi

# A press while text is still being pasted waits for its turn.
if ! flock -w 5 9; then
    log "busy, press ignored"
    exit 0
fi

pid='' started=''
[ -f "$PID_FILE" ] && read -r pid started < "$PID_FILE"
if is_recorder "$pid" "$started"; then
    finish_recording "$pid" "$started" paste
else
    [ -n "$pid" ] && log "removed a stale pid file (pid $pid)"
    rm -f "$PID_FILE"
    # The key can already be up again if we had to wait for the previous text.
    if [ "$(cat "$KEY" 2>/dev/null)" = released ]; then
        log "key already released, not recording"
        exit 0
    fi
    start_recording
fi
