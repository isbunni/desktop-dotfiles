#!/bin/bash
# Polybar click handler for "Start Scan"
export DISPLAY=:0
~/.config/scripts/scan-master-cpp/scan-master > /tmp/scan-ui-last.log 2>&1
PAGES=$(grep -c "→" /tmp/scan-ui-last.log 2>/dev/null || echo 0)
notify-send "Scan Complete" "Processed $PAGES page(s)." 2>/dev/null
