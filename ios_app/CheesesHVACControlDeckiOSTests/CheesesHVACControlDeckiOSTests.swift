import XCTest
@testable import CheesesHVACControlDeckiOS

final class AppSettingsTests: XCTestCase {
    func testHomeSettingsUsesExistingControlSettingsSheet() {
        XCTAssertEqual(ControlSheet.settings, .hysteresis)
    }

    func testMonitoringUsesConfiguredServerURL() {
        let defaults = makeUserDefaults()
        let settings = AppSettings(
            userDefaults: defaults,
            environment: [:],
            infoPlistValue: "http://localhost:8000"
        )

        XCTAssertTrue(settings.updateURL("http://controller.example:8000"))
        XCTAssertEqual(
            settings.monitoringURL.absoluteString,
            "http://controller.example:8000/monitoring.html"
        )
        XCTAssertEqual(ControlSheet.monitoring.rawValue, "monitoring")
    }

    func testSnapshotDecodesDashboardValues() throws {
        let data = Data(
            """
            {
              "status": {
                "temperature": 70,
                "humidity": 45,
                "cool_setpoint": 76,
                "heat_setpoint": 72,
                "status_cool": 0,
                "status_heat": 1,
                "fan_mode": 0
              },
              "controller": {"mode": "heat", "last_action": "heat"},
              "config": {
                "control_mode": "hysteresis",
                "hysteresis_band": 1,
                "enable_heat": true,
                "enable_cool": false,
                "heat_on_below": 71,
                "heat_off_at": 72,
                "cool_on_above": 76,
                "cool_off_at": 74,
                "hold_minutes": 60,
                "poll_interval_seconds": 60
              },
              "error": null
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        let snapshot = try decoder.decode(ControllerSnapshot.self, from: data)

        XCTAssertEqual(snapshot.status?.temperature, 70)
        XCTAssertEqual(snapshot.preferredTemperatureAction, "heat")
        XCTAssertEqual(snapshot.preferredSetpoint, 72)
        XCTAssertEqual(snapshot.config?.controlMode, "hysteresis")
    }

    func testSnapshotPrefersCoolingWhenOnlyCoolingIsEnabled() {
        let snapshot = ControllerSnapshot(
            status: ThermostatReading(
                temperature: 78,
                humidity: nil,
                coolSetpoint: 74,
                heatSetpoint: 68,
                statusCool: 0,
                statusHeat: 0,
                fanMode: 0
            ),
            controller: ControllerState(mode: "heat", lastAction: "heat"),
            config: ControllerConfiguration(
                controlMode: "hysteresis",
                hysteresisBand: 1,
                enableHeat: false,
                enableCool: true,
                heatOnBelow: 68,
                heatOffAt: 71,
                coolOnAbove: 76,
                coolOffAt: 74,
                holdMinutes: 60,
                pollIntervalSeconds: 60
            ),
            error: nil
        )

        XCTAssertEqual(snapshot.preferredTemperatureAction, "cool")
        XCTAssertEqual(snapshot.preferredSetpoint, 74)
    }

    func testSnapshotReturnsSetpointForExplicitMode() {
        let snapshot = ControllerSnapshot(
            status: ThermostatReading(
                temperature: 72,
                humidity: nil,
                coolSetpoint: 76,
                heatSetpoint: 69,
                statusCool: 0,
                statusHeat: 0,
                fanMode: 0
            ),
            controller: ControllerState(mode: nil, lastAction: nil),
            config: nil,
            error: nil
        )

        XCTAssertEqual(snapshot.setpoint(for: .heat), 69)
        XCTAssertEqual(snapshot.setpoint(for: .cool), 76)
    }

    func testDialScaleMapsArcEndpointsAndMidpoint() {
        let scale = ThermostatDialScale(minimum: 40, maximum: 90)

        XCTAssertEqual(scale.tickCount, 90)
        XCTAssertEqual(scale.value(atDegrees: 120), 40)
        XCTAssertEqual(scale.value(atDegrees: 270), 65)
        XCTAssertEqual(scale.value(atDegrees: 420), 90)
    }

    func testDialScalePositionsEdgeLabelAlongArc() {
        let scale = ThermostatDialScale(minimum: 40, maximum: 90)
        let center = CGPoint(x: 100, y: 100)

        let minimumPosition = scale.position(for: 40, radius: 80, center: center)
        XCTAssertEqual(minimumPosition.x, 60, accuracy: 0.001)
        XCTAssertEqual(minimumPosition.y, 169.282, accuracy: 0.001)

        let midpointPosition = scale.position(for: 65, radius: 80, center: center)
        XCTAssertEqual(midpointPosition.x, 100, accuracy: 0.001)
        XCTAssertEqual(midpointPosition.y, 20, accuracy: 0.001)

        let offsetPosition = scale.position(
            for: 65,
            radius: 80,
            tangentOffset: 10,
            center: center
        )
        XCTAssertEqual(offsetPosition.x, 110, accuracy: 0.001)
        XCTAssertEqual(offsetPosition.y, 20, accuracy: 0.001)
    }

    func testDialCommitNormalizesAndClampsValue() {
        let scale = ThermostatDialScale(minimum: 40, maximum: 90)

        XCTAssertEqual(scale.committedValue(72.4), 72)
        XCTAssertEqual(scale.committedValue(100), 90)
    }

    func testDialMotionUsesResponsiveRelativeRotation() {
        let motion = ThermostatDialMotion.thermostat

        XCTAssertEqual(motion.degreesPerDegree, 6)

        XCTAssertEqual(
            motion.value(
                startingAt: 70,
                accumulatedDegrees: 12,
                minimum: 41,
                maximum: 89
            ),
            72
        )
        XCTAssertEqual(
            motion.value(
                startingAt: 70,
                accumulatedDegrees: -6,
                minimum: 41,
                maximum: 89
            ),
            69
        )
    }

    func testDialMotionUsesShortestDeltaAcrossZeroDegrees() {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)

        XCTAssertEqual(motion.delta(from: 355, to: 5), 10)
        XCTAssertEqual(motion.delta(from: 5, to: 355), -10)
    }

    func testDialMotionRejectsFlipButPreservesFastRotation() {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)

        XCTAssertEqual(motion.trackedDelta(from: 170, to: 10), 0)
        XCTAssertEqual(motion.trackedDelta(from: 90, to: 10), -80)
        XCTAssertEqual(motion.trackedDelta(from: 90, to: 80), -10)
    }

    func testDialMotionTracksFingerAngleInLowerInnerDial() throws {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)
        let angle = try XCTUnwrap(
            motion.angle(
                at: CGPoint(x: 150, y: 190),
                in: CGSize(width: 300, height: 300)
            )
        )

        XCTAssertEqual(angle, 90, accuracy: 0.001)
    }

    func testDialMotionReanchorsAtCenter() {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)

        XCTAssertNil(
            motion.angle(
                at: CGPoint(x: 150, y: 170),
                in: CGSize(width: 300, height: 300)
            )
        )
    }

    func testDialMotionClampsAtTemperatureLimits() {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)

        XCTAssertEqual(
            motion.value(
                startingAt: 88,
                accumulatedDegrees: 30,
                minimum: 41,
                maximum: 89
            ),
            89
        )
    }

    func testDialMotionDoesNotAccumulateOvershootAtTemperatureLimits() {
        let motion = ThermostatDialMotion(degreesPerDegree: 10)

        let clamped = motion.clampedAccumulatedDegrees(
            startingAt: 88,
            accumulatedDegrees: 100,
            minimum: 41,
            maximum: 89
        )

        XCTAssertEqual(clamped, 10)
        XCTAssertEqual(
            motion.value(
                startingAt: 88,
                accumulatedDegrees: clamped - 10,
                minimum: 41,
                maximum: 89
            ),
            88
        )
    }

    func testHysteresisBandRailSnapsToFourStops() {
        let scale = HysteresisBandScale()

        XCTAssertEqual(scale.value(atX: 0, width: 300), 0)
        XCTAssertEqual(scale.value(atX: 90, width: 300), 1)
        XCTAssertEqual(scale.value(atX: 210, width: 300), 2)
        XCTAssertEqual(scale.value(atX: 300, width: 300), 3)
        XCTAssertEqual(scale.value(atX: 400, width: 300), 3)
    }

    func testHysteresisBandCentersHeatAndCoolThresholds() {
        let scale = HysteresisBandScale()

        XCTAssertEqual(
            scale.thresholds(target: 70, band: 2, mode: .heat),
            HysteresisThresholds(on: 68, off: 72)
        )
        XCTAssertEqual(
            scale.thresholds(target: 70, band: 2, mode: .cool),
            HysteresisThresholds(on: 72, off: 68)
        )
        XCTAssertEqual(
            scale.thresholds(target: 70.5, band: 2, mode: .heat),
            HysteresisThresholds(on: 68.5, off: 72.5)
        )
    }

    func testHysteresisBandDisplaysManualThresholdsAsCustom() {
        let scale = HysteresisBandScale()
        let band = scale.band(on: 69, off: 72, mode: .heat)

        XCTAssertEqual(band, 1.5)
        XCTAssertEqual(scale.fraction(for: band), 0.5)
        XCTAssertFalse(scale.isPreset(band))
        XCTAssertTrue(scale.isPreset(2))
    }

    func testManualThresholdsDeriveCustomAndPresetBands() {
        let custom = makeControllerConfiguration(heatOnBelow: 69, heatOffAt: 72)
        let preset = makeControllerConfiguration(heatOnBelow: 69, heatOffAt: 71)

        XCTAssertEqual(custom.band(for: .heat), 1.5)
        XCTAssertNil(custom.presetBand(for: .heat))
        XCTAssertEqual(preset.band(for: .heat), 1)
        XCTAssertEqual(preset.presetBand(for: .heat), 1)
    }

    func testHeatDialUpdatePreservesExistingThresholdWidth() {
        let config = makeControllerConfiguration()

        let update = config.dialUpdate(for: .heat, target: 70)

        XCTAssertEqual(update.heatOnBelow, 69.5)
        XCTAssertEqual(update.heatOffAt, 70.5)
        XCTAssertTrue(update.enableHeat)
        XCTAssertFalse(update.enableCool)
    }

    func testCoolDialUpdateCentersBandAndEnablesOnlyCool() {
        let config = makeControllerConfiguration()

        let update = config.dialUpdate(for: .cool, target: 70)

        XCTAssertEqual(update.coolOnAbove, 71)
        XCTAssertEqual(update.coolOffAt, 69)
        XCTAssertFalse(update.enableHeat)
        XCTAssertTrue(update.enableCool)
    }

    func testExplicitBandOverridesHeatThresholds() {
        let config = makeControllerConfiguration(hysteresisBand: 3)

        let update = config.dialUpdate(for: .heat, target: 70, band: 3)

        XCTAssertEqual(update.hysteresisBand, 3)
        XCTAssertEqual(update.heatOnBelow, 67)
        XCTAssertEqual(update.heatOffAt, 73)
    }

    func testDialUpdateAllowsZeroHysteresisBand() {
        let config = makeControllerConfiguration(hysteresisBand: 0)

        let update = config.dialUpdate(for: .cool, target: 70, band: 0)

        XCTAssertEqual(update.hysteresisBand, 0)
        XCTAssertEqual(update.coolOnAbove, 70)
        XCTAssertEqual(update.coolOffAt, 70)
    }

    func testDialTargetIsCenterOfHysteresisBand() {
        let config = makeControllerConfiguration()

        XCTAssertEqual(config.dialTarget(for: .heat), 71.5)
        XCTAssertEqual(config.dialTarget(for: .cool), 75)
    }

    func testDialStatusOnlySaysHeatingOrCoolingWhenActive() {
        XCTAssertEqual(TemperatureMode.heat.dialStatus(for: "Idle"), "HEAT")
        XCTAssertEqual(TemperatureMode.heat.dialStatus(for: "Heating"), "HEATING")
        XCTAssertEqual(TemperatureMode.cool.dialStatus(for: "Cooling"), "COOLING")
    }

    func testManualControlModeHasDistinctDisplayName() {
        let config = ControllerConfiguration(
            controlMode: "manual",
            hysteresisBand: 1,
            enableHeat: true,
            enableCool: false,
            heatOnBelow: 69,
            heatOffAt: 71,
            coolOnAbove: 76,
            coolOffAt: 74,
            holdMinutes: 60,
            pollIntervalSeconds: 60
        )

        XCTAssertEqual(config.controlModeTitle, "Manual")
    }

    func testDefaultURLPrefersEnvironment() {
        let env = ["REDLINK_IOS_URL": "http://example.com:8000"]
        let result = AppSettings.defaultURLString(environment: env, infoPlistValue: "http://plist")
        XCTAssertEqual(result, "http://example.com:8000")
    }

    func testDefaultURLFallsBackToInfoPlist() {
        let result = AppSettings.defaultURLString(environment: [:], infoPlistValue: "http://plist")
        XCTAssertEqual(result, "http://plist")
    }

    func testNormalizeURLAddsScheme() {
        let result = AppSettings.normalizeURLString("192.168.1.5:8000")
        XCTAssertEqual(result, "http://192.168.1.5:8000")
    }

    func testUpdateURLPersistsValue() {
        let defaults = makeUserDefaults()
        let settings = AppSettings(
            userDefaults: defaults,
            environment: [:],
            infoPlistValue: "http://localhost:8000"
        )

        XCTAssertTrue(settings.updateURL("192.168.1.5:8000"))
        XCTAssertEqual(
            defaults.string(forKey: AppSettings.serverURLKey),
            "http://192.168.1.5:8000"
        )
        XCTAssertEqual(settings.controllerURL.absoluteString, "http://192.168.1.5:8000")
    }

    func testUpdateURLRejectsInvalidValue() {
        let defaults = makeUserDefaults()
        let settings = AppSettings(
            userDefaults: defaults,
            environment: [:],
            infoPlistValue: "http://localhost:8000"
        )

        XCTAssertFalse(settings.updateURL("not a url"))
        XCTAssertNil(defaults.string(forKey: AppSettings.serverURLKey))
    }

    private func makeUserDefaults() -> UserDefaults {
        let suite = "CheesesHVACControlDeckiOSTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeControllerConfiguration(
        hysteresisBand: Double = 1,
        heatOnBelow: Double = 71,
        heatOffAt: Double = 72
    ) -> ControllerConfiguration {
        ControllerConfiguration(
            controlMode: "hysteresis",
            hysteresisBand: hysteresisBand,
            enableHeat: true,
            enableCool: false,
            heatOnBelow: heatOnBelow,
            heatOffAt: heatOffAt,
            coolOnAbove: 76,
            coolOffAt: 74,
            holdMinutes: 60,
            pollIntervalSeconds: 60
        )
    }
}
