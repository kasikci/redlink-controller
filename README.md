# Redlink controller scaffolding

This repo provides a small Python 3 scaffolding client for Honeywell Total Connect Comfort / Redlink thermostats.
It mirrors the public web flow used at `mytotalconnectcomfort.com` and follows the gist you linked, but is structured as a library.

## Quick start

```
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

## Usage

```python
from redlink_controller import RedlinkClient

client = RedlinkClient(
    username="your@email.com",
    password="your_password",
    device_id=12345678,
)

client.login()
status = client.get_status()
print(status.temperature, status.humidity)

client.set_cool_setpoint(78, hold_minutes=120)
client.set_heat_setpoint(68, hold_minutes=240)
client.set_fan_mode("auto")
client.cancel_hold()
```

## Configuration

Copy the sample config and keep it local (it contains credentials):

```
cp config.example.json config.json
```

`config.json` is ignored by git. Edit it directly for username, password, device_id,
and defaults like hysteresis thresholds.

## CLI

Use environment variables or flags to supply credentials:

```
export REDLINK_USERNAME="your@email.com"
export REDLINK_PASSWORD="your_password"
export REDLINK_DEVICE_ID="12345678"
```

The CLI will also read `config.json` (via `--config`) if present.

Examples:

```
python -m redlink_controller status
python -m redlink_controller cool --setpoint 78 --hold-minutes 120
python -m redlink_controller heat --setpoint 68 --hold-minutes 240
python -m redlink_controller fan --mode auto
python -m redlink_controller cancel
```

### Scripted running

Run the local web controller from a shell script or terminal:

```
python -m redlink_controller --config config.json server
```

This starts the UI at `http://localhost:8000` (or the bind host/port in config).

The server binds to `0.0.0.0:8000` by default (LAN-accessible). Open `http://localhost:8000`.

Schedule endpoints must be wired in (see the next section):

```
python -m redlink_controller schedule-get \\
  --schedule-get-path "/portal/Device/YourScheduleEndpoint/{device_id}" \\
  --out schedule.json

python -m redlink_controller schedule-set \\
  --schedule-submit-path "/portal/Device/YourScheduleSubmitEndpoint" \\
  --in schedule.json
```

## Web UI + Hysteresis

The web UI reads/writes `config.json` and runs a background loop that enforces hysteresis:

- Heat turns on at `heat_on_below` and resets to `heat_on_below` at `heat_off_at`.
- Cool turns on at `cool_on_above` and resets to `cool_on_above` at `cool_off_at`.
- The loop polls at `poll_interval_seconds` and refreshes login sessions at `login_refresh_seconds`.
- Heat and cool thresholds are authoritative. The comfort-band control is a 0–3°F
  editing preset that rewrites the selected threshold pair around its current midpoint.
  Manual threshold changes are preserved and appear as a custom band when they do not
  match a preset. The legacy `hysteresis_band` value records the last selected preset.
- Set `control_mode` to `hysteresis`, `manual`, or `schedule` to choose which system is in control. Hysteresis is the default.
- In `hysteresis` mode, temperature changes use a permanent hold so the thermostat schedule cannot take back control.
- In `manual` mode, the background loop leaves the thermostat alone. Sending any command from Manual Control automatically switches to this mode; heat and cool commands use their configured timed hold.
- In `schedule` mode, the server cancels any active hold so the thermostat can resume its schedule.

## macOS app

This repo includes a lightweight macOS wrapper around the web UI.

```
cd mac_app
swift run
```

To build a standalone `.app`, place your icon at `mac_app/Assets/AppIcon.png` and run:

```
cd mac_app
./scripts/build_app.sh
```

The app auto-starts the server and loads `http://localhost:8000` by default.
Override the URL with:

```
REDLINK_UI_URL="http://localhost:8000" swift run
```

If you launch the `.app` bundle, it uses the repo `config.json` if found, otherwise
`~/Library/Application Support/CheesesHVACControlDeck/config.json`.

Notes:
- The `.app` is built into `mac_app/build/` and can be launched by double-clicking.
- Keep `config.json` local; it should not be committed.

## iOS app

This repo includes a lightweight iPhone wrapper around the web UI. The iOS app
connects to a running Redlink server on your LAN (it does not start the server
itself).

Project location:

```
ios_app/CheesesHVACControlDeckiOS.xcodeproj
```

Open the project in Xcode, run the server on your Mac, and set the server URL
in the app (gear icon). See `ios_app/README.md` for step-by-step instructions.

## Multi-client (LAN access)

You can run the server on one machine and connect to it from other devices on
the same network.

Server machine:

```
python -m redlink_controller server --config config.json --host 0.0.0.0
```

Find the server machine's LAN IP (macOS Wi-Fi):

```
ipconfig getifaddr en0
```

Client options:
- Web UI: open `http://<server-ip>:8000` in a browser.
- macOS app: launch the `.app` with `REDLINK_UI_URL` set (see `mac_app/README.md`).
- iOS app: set the URL in the gear menu (see `ios_app/README.md`).

If clients cannot connect, verify the server machine firewall allows inbound
connections to port 8000.

## HVAC monitoring

The server can continuously record thermostat demand cycles, indoor temperature,
hysteresis settings, and outdoor temperature. Monitoring uses SQLite from the
Python standard library and the nearest available National Weather Service
observation station for the configured location.

Enable it in the server's local `config.json`:

```json
{
  "monitoring_enabled": true,
  "monitoring_db_path": "",
  "monitoring_retention_days": 365,
  "outdoor_location": "98115",
  "outdoor_latitude": 47.6967,
  "outdoor_longitude": -122.3016,
  "weather_poll_seconds": 300
}
```

An empty `monitoring_db_path` stores `monitoring.sqlite3` next to `config.json`.
The dashboard is available from **Controller Menu > Monitoring** or directly at:

```
http://<server-address>:8000/monitoring.html
```

The dashboard provides 24-hour, 7-day, and 30-day views of:

- heat and cool runtime, trigger counts, average cycle length, and duty cycle;
- indoor and outdoor temperature with HVAC demand windows;
- heat/cool targets and the hysteresis settings active at each trigger;
- per-cycle start time, duration, indoor temperature, and outdoor temperature.

Hover over or tap the timeline to inspect a recorded sample. Drag horizontally
to zoom into a time window; use **Reset zoom** or double-click the chart to return.

Cycle runtime uses Honeywell's reported equipment output when the thermostat
provides it. Thermostats that omit that field fall back to the controller's
commanded heat/cool demand window. Weather failures do not interrupt thermostat
control; the dashboard retains the last available reading and reports it as stale.

### Start before login after a reboot

The normal macOS LaunchAgent starts after its user logs in. For a dedicated Mac
Studio that must start the controller at boot even while the login screen is
showing, run this once from that user's account:

```bash
sudo ./mac_app/scripts/install_system_service.sh
```

The installer replaces the user LaunchAgent with a system LaunchDaemon that runs
the controller as the same non-root user and keeps the existing configuration,
database, runtime, and logs in that user's Library directory.


## Schedule scaffolding

The schedule endpoints and payload shapes are not stable across accounts and firmware. The web UI does not include schedule support yet, but the client can be wired in manually:

```python
from redlink_controller import EndpointConfig, RedlinkClient

endpoints = EndpointConfig(
    get_schedule_path="/portal/Device/YourScheduleEndpoint/{device_id}",
    submit_schedule_path="/portal/Device/YourScheduleSubmitEndpoint",
)

client = RedlinkClient(
    username="your@email.com",
    password="your_password",
    device_id=12345678,
    endpoints=endpoints,
)
client.login()

schedule = client.get_schedule()
# capture a payload from the web UI and re-submit it after editing
client.set_schedule(schedule)
```

To find the correct schedule endpoints and payloads:

1. Open the web UI in a browser and open Developer Tools.
2. In the Network tab, filter for XHR requests while changing the schedule.
3. Copy the request URL and JSON payload.
4. Plug the URL path into `EndpointConfig` and pass the payload to `set_schedule`.

## Notes

- The client uses `Device/CheckDataSession/{device_id}` and `Device/SubmitControlScreenChanges`, which are the same endpoints used in the gist.
- Heat/cool setpoints set `SystemSwitch` to the appropriate value (cool = 3, heat = 1). Verify your account if these values differ.
- This is a scaffold only. Expect to adjust headers, endpoints, and payload fields to match your account.
