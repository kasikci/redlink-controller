# Cheeses HVAC Control Deck (iOS app)

This native SwiftUI iPhone app connects to the Redlink server running on your Mac
(or another machine on the same network). The home screen shows the current
temperature, operating mode, control mode, and a simple temperature control.
The main control is a circular thermostat dial: rotate your finger around the
ring and release to update the persistent hysteresis target. The dial gives an
audible click and selection haptic at each whole-degree detent. The comfort-band
control in Control Settings provides 0–3°F presets on either side of the target.
For example, Heat 70° with a 1°F band turns on at 69° and off at 71°. Manual
threshold edits take precedence and display as a custom band; choosing a preset
later rewrites both thresholds while preserving their midpoint. Use the Heat/Cool control
above the dial to choose which system is enabled; changing the selection alone
does not update the controller until the dial is adjusted.

The **Monitoring** button at the bottom of the home screen opens the live runtime
dashboard using the same server address as the thermostat. The **Settings** button
opens Control Settings, including the control mode, hysteresis thresholds, enabled
systems, and poll interval.

The top-right menu contains the remaining less frequently used controls:

- Manual heat/cool holds, fan mode, and cancel hold
- Server settings and manual refresh

## Run the server on your Mac

From the repo root:

```
python -m redlink_controller server --config config.json
```

By default the server binds to `0.0.0.0:8000`, which is reachable from your phone on the same
Wi-Fi network.

Find your Mac's LAN IP (Wi-Fi):

```
ipconfig getifaddr en0
```

You will use that IP in the iOS app, for example: `http://192.168.1.42:8000`.

## Launch in the iOS Simulator (on Mac)

1. Open `ios_app/CheesesHVACControlDeckiOS.xcodeproj` in Xcode.
2. Select an iPhone simulator (e.g. iPhone 15).
3. Run the app (Cmd+R).
4. Open the top-right menu, choose **Server Settings**, and set the server URL
   to your Mac's LAN IP. The default `http://localhost:8000` works when the
   server and iOS Simulator are running on the same Mac.

Optional: set the server URL as an environment variable in the Xcode scheme:

- `REDLINK_IOS_URL=http://192.168.1.42:8000`

## Launch on a physical iPhone

1. Connect the iPhone to your Mac and trust the device.
2. In **Signing & Capabilities**, select your Apple development team. The
   repository intentionally does not store a personal team identifier.
3. In Xcode, select your device and run the app.
4. Set the server URL from **Menu > Server Settings** if needed.

## Tests

Run from Xcode: `Product > Test` (Cmd+U).

If you have Xcode command line tools configured, you can also run:

```
xcodebuild test -project ios_app/CheesesHVACControlDeckiOS.xcodeproj \
  -scheme CheesesHVACControlDeckiOS \
  -destination "platform=iOS Simulator,name=iPhone 15"
```
