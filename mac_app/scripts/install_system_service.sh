#!/usr/bin/env bash
set -euo pipefail

if [[ $(id -u) -ne 0 ]]; then
  echo "Run this installer with sudo." >&2
  exit 1
fi

target_user=${SUDO_USER:-}
if [[ -z "$target_user" || "$target_user" == "root" ]]; then
  echo "Run with sudo from the macOS user that owns the controller service." >&2
  exit 1
fi

target_uid=$(id -u "$target_user")
target_gid=$(id -g "$target_user")
target_home=$(dscl . -read "/Users/$target_user" NFSHomeDirectory | awk '{print $2}')
service_label="com.cheeses.hvaccontroldeck.server"
support_dir="$target_home/Library/Application Support/CheesesHVACControlDeck"
runtime_dir="$support_dir/runtime"
python_path="$support_dir/venv/bin/python"
config_path="$support_dir/config.json"
logs_dir="$target_home/Library/Logs/CheesesHVACControlDeck"
agent_path="$target_home/Library/LaunchAgents/$service_label.plist"
daemon_path="/Library/LaunchDaemons/$service_label.plist"
temporary_plist=$(mktemp "/tmp/$service_label.XXXXXX.plist")

cleanup() {
  rm -f "$temporary_plist"
}
trap cleanup EXIT

for required_path in "$python_path" "$config_path" "$runtime_dir/redlink_controller"; do
  if [[ ! -e "$required_path" ]]; then
    echo "Required controller path is missing: $required_path" >&2
    exit 1
  fi
done

mkdir -p "$logs_dir"
chown "$target_uid:$target_gid" "$logs_dir"

cat >"$temporary_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$service_label</string>
  <key>UserName</key>
  <string>$target_user</string>
  <key>GroupName</key>
  <string>$(id -gn "$target_user")</string>
  <key>ProgramArguments</key>
  <array>
    <string>$python_path</string>
    <string>-m</string>
    <string>redlink_controller</string>
    <string>--config</string>
    <string>$config_path</string>
    <string>server</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$runtime_dir</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PYTHONPATH</key>
    <string>$runtime_dir</string>
    <key>PYTHONUNBUFFERED</key>
    <string>1</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>10</integer>
  <key>StandardOutPath</key>
  <string>$logs_dir/server-launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$logs_dir/server-launchd.err.log</string>
</dict>
</plist>
PLIST

plutil -lint "$temporary_plist" >/dev/null

launchctl bootout "gui/$target_uid" "$agent_path" 2>/dev/null || true
if [[ -f "$agent_path" && ! -f "$agent_path.disabled" ]]; then
  mv "$agent_path" "$agent_path.disabled"
fi

launchctl bootout system "$daemon_path" 2>/dev/null || true
install -o root -g wheel -m 644 "$temporary_plist" "$daemon_path"
launchctl bootstrap system "$daemon_path"
launchctl enable "system/$service_label"
launchctl kickstart -k "system/$service_label"

echo "Installed $service_label as a system startup service."
