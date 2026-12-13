#!/usr/bin/env bash
# Installs the Mac agent as a LaunchAgent. Needs clickhouse/.env (for OTLP_TOKEN).
# Usage: agents/install-mac.sh  (run from clickhouse/)
set -euo pipefail
V=0.166.0
BIN="$HOME/.local/bin/otelcol-contrib"
CONF="$HOME/.config/hostmon"
LABEL=com.nuclearbomb6518.hostmon-agent
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

if ! "$BIN" --version 2>/dev/null | grep -q "$V"; then
  tmp=$(mktemp -d)
  f=otelcol-contrib_${V}_darwin_arm64.tar.gz
  base=https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v$V
  curl -sSfL "$base/$f" -o "$tmp/$f"
  curl -sSfL "$base/$f.sha256" -o "$tmp/$f.sha256"
  (cd "$tmp" && echo "$(awk '{print $1}' "$f.sha256")  $f" | shasum -a 256 -c -)
  mkdir -p "$(dirname "$BIN")"
  tar xzf "$tmp/$f" -C "$(dirname "$BIN")" otelcol-contrib
  rm -rf "$tmp"
fi

mkdir -p "$CONF" "$HOME/Library/Logs" "$(dirname "$PLIST")"
cp agents/agent-mac.yaml "$CONF/agent.yaml"
# Same value Compose reads: strip surrounding quotes, no trailing newline.
( umask 077; grep '^OTLP_TOKEN=' .env | cut -d= -f2- | sed -E 's/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/' | tr -d '\n' > "$CONF/token" )

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN</string>
    <string>--config=$CONF/agent.yaml</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/hostmon-agent.log</string>
</dict>
</plist>
PLIST

"$BIN" validate --config="$CONF/agent.yaml"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
# bootout returns before the old instance is gone; bootstrap fails until it is.
for _ in $(seq 1 20); do launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL"

# macOS memory pressure and swap, which host_metrics cannot read (agents/mac-memory.sh).
MLABEL=com.nuclearbomb6518.hostmon-mac-memory
MPLIST="$HOME/Library/LaunchAgents/$MLABEL.plist"
cp agents/mac-memory.sh "$CONF/mac-memory.sh"
cat > "$MPLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$MLABEL</string>
  <key>ProgramArguments</key>
  <array><string>$CONF/mac-memory.sh</string></array>
  <key>StartInterval</key><integer>60</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/hostmon-mac-memory.log</string>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$MLABEL" 2>/dev/null || true
for _ in $(seq 1 20); do launchctl print "gui/$(id -u)/$MLABEL" >/dev/null 2>&1 || break; sleep 0.5; done
launchctl bootstrap "gui/$(id -u)" "$MPLIST"
echo "installed $MLABEL"
