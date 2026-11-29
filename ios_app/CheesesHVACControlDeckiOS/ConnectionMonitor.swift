import Foundation
import SwiftUI

struct ThermostatReading: Decodable, Equatable {
    let temperature: Double?
    let humidity: Double?
    let coolSetpoint: Double?
    let heatSetpoint: Double?
    let statusCool: Int?
    let statusHeat: Int?
    let fanMode: Int?
}

struct ControllerState: Decodable, Equatable {
    let mode: String?
    let lastAction: String?
}

struct ControllerConfiguration: Decodable, Equatable {
    let controlMode: String
    let hysteresisBand: Double
    let enableHeat: Bool
    let enableCool: Bool
    let heatOnBelow: Double
    let heatOffAt: Double
    let coolOnAbove: Double
    let coolOffAt: Double
    let holdMinutes: Int
    let pollIntervalSeconds: Int
}

enum TemperatureMode: String, CaseIterable {
    case heat
    case cool
}

struct HysteresisDialUpdate: Equatable {
    let hysteresisBand: Double
    let enableHeat: Bool
    let enableCool: Bool
    let heatOnBelow: Double
    let heatOffAt: Double
    let coolOnAbove: Double
    let coolOffAt: Double

    var payload: [String: Any] {
        [
            "control_mode": "hysteresis",
            "hysteresis_enabled": true,
            "hysteresis_band": Int(hysteresisBand),
            "enable_heat": enableHeat,
            "enable_cool": enableCool,
            "heat_on_below": heatOnBelow,
            "heat_off_at": heatOffAt,
            "cool_on_above": coolOnAbove,
            "cool_off_at": coolOffAt,
        ]
    }
}

extension ControllerConfiguration {
    var controlModeTitle: String {
        switch controlMode {
        case "hysteresis":
            return "Hysteresis"
        case "manual":
            return "Manual"
        case "schedule":
            return "Schedule"
        default:
            return controlMode.capitalized
        }
    }

    func dialTarget(for mode: TemperatureMode) -> Double {
        switch mode {
        case .heat:
            return (heatOnBelow + heatOffAt) / 2
        case .cool:
            return (coolOnAbove + coolOffAt) / 2
        }
    }

    func band(for mode: TemperatureMode) -> Double {
        switch mode {
        case .heat:
            return max(0, (heatOffAt - heatOnBelow) / 2)
        case .cool:
            return max(0, (coolOnAbove - coolOffAt) / 2)
        }
    }

    func presetBand(for mode: TemperatureMode) -> Double? {
        let band = band(for: mode)
        let rounded = band.rounded()
        guard (0...3).contains(rounded), abs(band - rounded) < 0.0001 else {
            return nil
        }
        return rounded
    }

    func dialUpdate(
        for mode: TemperatureMode,
        target: Double,
        band: Double? = nil
    ) -> HysteresisDialUpdate {
        let selectedBand = band.map { min(max($0.rounded(), 0), 3) }
        let appliedBand = selectedBand ?? self.band(for: mode)
        let minimumTarget = 40 + appliedBand
        let maximumTarget = 90 - appliedBand
        let centeredTarget = minimumTarget <= maximumTarget
            ? min(max(target.rounded(), minimumTarget), maximumTarget)
            : 65
        let legacyBand = selectedBand ?? hysteresisBand

        switch mode {
        case .heat:
            return HysteresisDialUpdate(
                hysteresisBand: legacyBand,
                enableHeat: true,
                enableCool: false,
                heatOnBelow: centeredTarget - appliedBand,
                heatOffAt: centeredTarget + appliedBand,
                coolOnAbove: coolOnAbove,
                coolOffAt: coolOffAt
            )
        case .cool:
            return HysteresisDialUpdate(
                hysteresisBand: legacyBand,
                enableHeat: false,
                enableCool: true,
                heatOnBelow: heatOnBelow,
                heatOffAt: heatOffAt,
                coolOnAbove: centeredTarget + appliedBand,
                coolOffAt: centeredTarget - appliedBand
            )
        }
    }
}

struct ControllerSnapshot: Decodable, Equatable {
    let status: ThermostatReading?
    let controller: ControllerState
    let config: ControllerConfiguration?
    let error: String?

    var preferredTemperatureAction: String {
        if config?.enableCool == true && config?.enableHeat == false {
            return "cool"
        }
        if config?.enableHeat == true && config?.enableCool == false {
            return "heat"
        }
        if controller.mode == "cool" {
            return "cool"
        }
        if controller.mode == "heat" {
            return "heat"
        }
        return "heat"
    }

    var preferredSetpoint: Double? {
        setpoint(for: TemperatureMode(rawValue: preferredTemperatureAction) ?? .heat)
    }

    func setpoint(for mode: TemperatureMode) -> Double? {
        switch mode {
        case .heat:
            return status?.heatSetpoint
        case .cool:
            return status?.coolSetpoint
        }
    }
}

@MainActor
final class ClimateController: ObservableObject {
    enum ConnectionStatus: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
    }

    @Published private(set) var connectionStatus: ConnectionStatus = .idle
    @Published private(set) var snapshot: ControllerSnapshot?
    @Published private(set) var isWorking = false
    @Published var desiredTemperature = 70.0
    @Published private(set) var selectedMode: TemperatureMode = .heat

    private var refreshTask: Task<Void, Never>?
    private var hasInitializedTemperature = false

    var currentTemperature: Double? {
        snapshot?.status?.temperature
    }

    var operatingMode: String {
        switch snapshot?.controller.mode {
        case "heat":
            return "Heating"
        case "cool":
            return "Cooling"
        default:
            return "Idle"
        }
    }

    var controlMode: String {
        guard let config = snapshot?.config else {
            return "Unknown"
        }
        return config.controlModeTitle
    }

    var preferredTemperatureAction: String {
        selectedMode.rawValue
    }

    var errorMessage: String? {
        if case let .failed(message) = connectionStatus {
            return message
        }
        return snapshot?.error
    }

    func start(baseURL: URL) {
        refreshTask?.cancel()
        hasInitializedTemperature = false
        connectionStatus = .connecting
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.refresh(baseURL: baseURL)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled else { return }
                await self.refresh(baseURL: baseURL)
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refresh(baseURL: URL) async {
        do {
            let latest: ControllerSnapshot = try await get(
                url: baseURL.appendingPathComponent("api/status")
            )
            snapshot = latest
            if !hasInitializedTemperature {
                selectedMode = TemperatureMode(rawValue: latest.preferredTemperatureAction) ?? .heat
                desiredTemperature = latest.config?.dialTarget(for: selectedMode)
                    ?? latest.setpoint(for: selectedMode)
                    ?? latest.status?.temperature
                    ?? desiredTemperature
                hasInitializedTemperature = true
            }
            if latest.status == nil, let error = latest.error, !error.isEmpty {
                connectionStatus = .failed(error)
            } else {
                connectionStatus = .connected
            }
        } catch {
            connectionStatus = .failed(error.localizedDescription)
        }
    }

    @discardableResult
    func setDesiredTemperature(baseURL: URL) async -> Bool {
        await sendCommand(
            action: selectedMode.rawValue,
            setpoint: desiredTemperature,
            holdMinutes: snapshot?.config?.holdMinutes,
            baseURL: baseURL
        )
    }

    func selectMode(_ mode: TemperatureMode) {
        selectedMode = mode
        if let target = snapshot?.config?.dialTarget(for: mode) ?? snapshot?.setpoint(for: mode) {
            desiredTemperature = target
        }
    }

    @discardableResult
    func setHysteresisTarget(baseURL: URL) async -> Bool {
        guard let config = snapshot?.config else {
            connectionStatus = .failed("The controller configuration is unavailable.")
            return false
        }
        let update = config.dialUpdate(
            for: selectedMode,
            target: desiredTemperature
        )
        return await updateConfiguration(update.payload, baseURL: baseURL)
    }

    @discardableResult
    func sendCommand(
        action: String,
        setpoint: Double? = nil,
        holdMinutes: Int? = nil,
        fanMode: String? = nil,
        baseURL: URL
    ) async -> Bool {
        var payload: [String: Any] = ["action": action]
        if let setpoint {
            payload["setpoint"] = Int(setpoint.rounded())
        }
        if let holdMinutes {
            payload["hold_minutes"] = holdMinutes
        }
        if let fanMode {
            payload["mode"] = fanMode
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await post(
                url: baseURL.appendingPathComponent("api/command"),
                payload: payload
            )
            await refresh(baseURL: baseURL)
            return true
        } catch {
            connectionStatus = .failed(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func updateConfiguration(
        _ payload: [String: Any],
        baseURL: URL
    ) async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            try await post(
                url: baseURL.appendingPathComponent("api/config"),
                payload: payload
            )
            await refresh(baseURL: baseURL)
            return true
        } catch {
            connectionStatus = .failed(error.localizedDescription)
            return false
        }
    }

    private func get<T: Decodable>(url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response, data: data)

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private func post(url: URL, payload: [String: Any]) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response, data: data)
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ControllerAPIError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let detail = (try? JSONDecoder().decode(APIErrorResponse.self, from: data).detail)
            throw ControllerAPIError.server(detail ?? "Server returned \(httpResponse.statusCode)")
        }
    }
}

private struct APIErrorResponse: Decodable {
    let detail: String
}

private enum ControllerAPIError: LocalizedError {
    case invalidResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The controller returned an invalid response."
        case let .server(message):
            return message
        }
    }
}
