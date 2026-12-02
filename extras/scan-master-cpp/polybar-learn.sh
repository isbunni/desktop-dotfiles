#!/bin/bash
# Polybar click handler for "Learn Vendor"
# Uses terminal input instead of yad to avoid stuck X dialog windows
export DISPLAY=:0
SAVE_DIR="$HOME/OneDrive/Desktop/SCANS 2026"

TERM_CMD="${TERMINAL:-kitty}"

$TERM_CMD --class "learn-vendor" -e bash -c '
echo "=== Learn Vendor ==="
echo ""
read -p "Filename (from SCANS 2026): " FILE
read -p "Vendor Name: " VENDOR
if [ -n "$FILE" ] && [ -n "$VENDOR" ]; then
    if [[ "$FILE" != /* ]]; then
        FILE="'"$SAVE_DIR"'/$FILE"
    fi
    ~/.config/scripts/scan-master-cpp/scan-learn "$FILE" "$VENDOR"
    echo ""
    echo "Done. Press Enter to close."
    read
else
    echo "Cancelled."
    sleep 1
fi
' 2>/dev/null
