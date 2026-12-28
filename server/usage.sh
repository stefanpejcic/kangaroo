#!/bin/bash

# Usage:
#   ./usage.sh [options]
#
# Options:
#   --user=USERNAME     Open sessions for a specific user directly
#   --speed=N           Playback speed (default: 2)
#
# Examples:
#   ./usage.sh
#   ./usage.sh --user=petar
#   ./usage.sh --user=petar --speed=5

DEBUG=0
dbg() { [ "$DEBUG" = "1" ] && echo "DEBUG: $*" >&2; }

for cmd in fzf tlog-play python3; do
    command -v "$cmd" >/dev/null || { echo "$cmd not installed."; exit 1; }
done


SPEED=2
USERNAME=""

for arg in "$@"; do
    case $arg in
        --speed=*)
            SPEED="${arg#*=}"
            shift
            ;;
        --user=*)
            USERNAME="${arg#*=}"
            shift
            ;;      
    esac
done



menu_file=$(mktemp) || exit 1
trap 'rm -f "$menu_file"' EXIT

# one line per session from the last 24h: recording, time, user, server
journalctl -q -t tlog-rec-session TLOG_ID=1 --since "-24 hours" -o json \
    --output-fields=TLOG_REC,TLOG_USER,_CMDLINE --no-pager | python3 -c '
import json, sys, time
for line in sys.stdin:
    d = json.loads(line)
    words = str(d.get("_CMDLINE", "")).replace("\"", " ").split()
    server = words[-1] if any(w.endswith("/ssh") for w in words) else "unknown"
    when = time.strftime("%m-%d %H:%M:%S", time.localtime(int(d["__REALTIME_TIMESTAMP"]) / 1e6))
    print(d["TLOG_REC"], when, d["TLOG_USER"], server, sep="\t")
' > "$menu_file"

[ -s "$menu_file" ] || { echo "No recorded sessions in the last 24 hours."; exit 0; }

sort -t$'\t' -k3,3 -k2,2 -o "$menu_file" "$menu_file"

dbg "Menu lines: $(wc -l < "$menu_file")"

while true; do

    if [ -n "$USERNAME" ]; then
        selected_user="$USERNAME"
        dbg "Using provided user: [$selected_user]"
    else
        # Stage 1: user list with counts
        user_list=$(cut -f3 "$menu_file" | sort | uniq -c | awk '{printf "%-15s %d sessions\n", $2, $1}')

        dbg "User list:"
        dbg "$user_list"

        selected_user_line=$(echo "$user_list" | fzf --header="Select user (Ctrl-C to quit)")
        [ -z "$selected_user_line" ] && { dbg "No user selected, exiting."; exit 0; }

        selected_user=$(echo "$selected_user_line" | awk '{print $1}')
        dbg "Selected user: [$selected_user]"
    fi

    # Stage 2: sessions for that user
    session_list=$(awk -F'\t' -v u="$selected_user" '$3==u' "$menu_file")
    dbg "Sessions for $selected_user:"
    dbg "$session_list"

    if [ -z "$session_list" ]; then
        echo "No sessions found for user: $selected_user"
        exit 1
    fi

    selected_session=$(echo "$session_list" | fzf --delimiter=$'\t' --with-nth=2,3,4 --header="$selected_user - select session to play (Esc = back to user list)")

    if [ -z "$selected_session" ]; then
        [ -n "$USERNAME" ] && exit 0
        dbg "No session selected, back to user list."
        continue
    fi

    rec=$(echo "$selected_session" | cut -f1)
    dbg "Selected rec: [$rec]"

    echo "--- playing rec=$rec ..."

    tlog-play -r journal -M TLOG_REC="$rec" --speed="$SPEED"

    echo "--- playback ended, press Enter to return to menu ---"
    read -r

    # If user was supplied, exit after playback
    [ -n "$USERNAME" ] && exit 0
done
