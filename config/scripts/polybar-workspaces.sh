#!/bin/bash
# Polybar workspace module for i3
# Left-click = switch workspace
# Right-click = kill all windows on workspace (i3 auto-removes empty ones)

export PATH="$HOME/.local/bin:/usr/bin:$PATH"

# Get workspace and tree data
workspaces=$(i3-msg -t get_workspaces 2>/dev/null)
[ -z "$workspaces" ] && exit 1

output=""
first=true

while IFS='|' read -r name focused_ws urgent; do
    [ -z "$name" ] && continue

    if [ "$first" = true ]; then
        first=false
    else
        output+=" "
    fi

    if [ "$focused_ws" = "true" ]; then
        style="%{F#cc241d}$name%{F-}"
    elif [ "$urgent" = "true" ]; then
        style="%{F#A54242}$name%{F-}"
    else
        style="$name"
    fi

    # Escape quotes for i3-msg
    safe_name=$(printf '%s' "$name" | sed 's/"/\\"/g')

    left="i3-msg workspace \"$safe_name\""
    # Kill all windows matching this workspace, then switch away if needed
    right="i3-msg '[workspace=\"$safe_name\"] kill'"

    output+="%{A1:$left:}%{A3:$right:}$style%{A}%{A}"
done < <(echo "$workspaces" | jq -r '.[] | "\(.name)|\(.focused)|\(.urgent)"' 2>/dev/null)

echo "$output"
