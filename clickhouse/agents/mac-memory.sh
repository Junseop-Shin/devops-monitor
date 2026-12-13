#!/bin/bash
# Mac memory figures the collector cannot read: host_metrics counts file cache as used and its
# paging scraper reports nothing on macOS. Sends macOS's own memory-pressure free percentage
# and swap usage to the gateway every minute (LaunchAgent com.nuclearbomb6518.hostmon-mac-memory).
set -euo pipefail
free_pct=$(/usr/bin/memory_pressure | awk -F': ' '/free percentage/{gsub("%","",$2); print $2}')
swap_mb=$(/usr/sbin/sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9.]+)M.*/\1/')
now=$(date +%s)000000000
used=$(awk "BEGIN{print 1 - $free_pct/100}")
swap=$(awk "BEGIN{printf \"%.0f\", $swap_mb*1048576}")

body=$(cat <<JSON
{"resourceMetrics":[{"resource":{"attributes":[{"key":"host.name","value":{"stringValue":"mac-mini"}}]},
 "scopeMetrics":[{"scope":{"name":"mac-memory"},"metrics":[
  {"name":"macos.memory.utilization","unit":"1","gauge":{"dataPoints":[{"timeUnixNano":"$now","asDouble":$used}]}},
  {"name":"macos.swap.usage","unit":"By","gauge":{"dataPoints":[{"timeUnixNano":"$now","asDouble":$swap}]}}
 ]}]}]}
JSON
)
curl -sS -f -o /dev/null -m 10 -X POST http://127.0.0.1:4319/v1/metrics \
  -H "Authorization: Bearer $(cat "$HOME/.config/hostmon/token")" \
  -H 'Content-Type: application/json' -d "$body"
