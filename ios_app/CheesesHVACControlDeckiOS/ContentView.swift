import AVFoundation
import Foundation
import SwiftUI
import UIKit
import WebKit

struct ThermostatDialScale: Equatable {
    let minimum: Double
    let maximum: Double

    let startDegrees = 120.0
    let sweepDegrees = 300.0
    let tickCount = 90

    func fraction(for value: Double) -> Double {
        let clamped = min(max(value, minimum), maximum)
        return (clamped - minimum) / (maximum - minimum)
    }

    func degrees(for value: Double) -> Double {
        startDegrees + (fraction(for: value) * sweepDegrees)
    }

    func position(
        for value: Double,
        radius: Double,
        tangentOffset: Double = 0,
        center: CGPoint
    ) -> CGPoint {
        let radians = degrees(for: value) * .pi / 180
        return CGPoint(
            x: center.x + (cos(radians) * radius) - (sin(radians) * tangentOffset),
            y: center.y + (sin(radians) * radius) + (cos(radians) * tangentOffset)
        )
    }

    func value(atDegrees degrees: Double) -> Double {
        let clamped = min(max(degrees, startDegrees), startDegrees + sweepDegrees)
        let fraction = (clamped - startDegrees) / sweepDegrees
        return (minimum + (fraction * (maximum - minimum))).rounded()
    }

    func committedValue(_ value: Double) -> Double {
        min(max(value, minimum), maximum).rounded()
    }

    func value(at location: CGPoint, in size: CGSize) -> Double {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        var degrees = atan2(location.y - center.y, location.x - center.x) * 180 / .pi
        if degrees < 0 {
            degrees += 360
        }

        if degrees < startDegrees {
            if degrees > 45 {
                degrees = degrees >= 90 ? startDegrees : startDegrees + sweepDegrees
            } else {
                degrees += 360
            }
        }
        return value(atDegrees: degrees)
    }
}

struct ThermostatDialMotion: Equatable {
    static let thermostat = ThermostatDialMotion(degreesPerDegree: 6)

    let degreesPerDegree: Double

    func delta(from previous: Double, to current: Double) -> Double {
        var change = current - previous
        if change > 180 {
            change -= 360
        } else if change < -180 {
            change += 360
        }
        return change
    }

    func trackedDelta(from previous: Double, to current: Double) -> Double {
        let change = delta(from: previous, to: current)
        return abs(change) > 90 ? 0 : change
    }

    func value(
        startingAt start: Double,
        accumulatedDegrees: Double,
        minimum: Double,
        maximum: Double
    ) -> Double {
        let value = start + (accumulatedDegrees / degreesPerDegree)
        return min(max(value, minimum), maximum)
    }

    func clampedAccumulatedDegrees(
        startingAt start: Double,
        accumulatedDegrees: Double,
        minimum: Double,
        maximum: Double
    ) -> Double {
        min(
            max(accumulatedDegrees, (minimum - start) * degreesPerDegree),
            (maximum - start) * degreesPerDegree
        )
    }

    func angle(at location: CGPoint, in size: CGSize) -> Double? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let deltaX = location.x - center.x
        let deltaY = location.y - center.y
        let minimumRadius = min(size.width, size.height) * 0.1
        guard hypot(deltaX, deltaY) >= minimumRadius else { return nil }

        var degrees = Double(atan2(deltaY, deltaX) * 180 / .pi)
        if degrees < 0 {
            degrees += 360
        }
        return degrees
    }
}

struct HysteresisThresholds: Equatable {
    let on: Double
    let off: Double
}

struct HysteresisBandScale: Equatable {
    let maximum = 3.0

    func fraction(for value: Double) -> Double {
        min(max(value, 0), maximum) / maximum
    }

    func value(atX x: Double, width: Double) -> Double {
        guard width > 0 else { return 0 }
        let fraction = min(max(x / width, 0), 1)
        return (fraction * maximum).rounded()
    }

    func thresholds(
        target: Double,
        band: Double,
        mode: TemperatureMode
    ) -> HysteresisThresholds {
        let center = target
        let offset = min(max(band.rounded(), 0), maximum)
        switch mode {
        case .heat:
            return HysteresisThresholds(on: center - offset, off: center + offset)
        case .cool:
            return HysteresisThresholds(on: center + offset, off: center - offset)
        }
    }

    func band(on: Double, off: Double, mode: TemperatureMode) -> Double {
        switch mode {
        case .heat:
            return max(0, (off - on) / 2)
        case .cool:
            return max(0, (on - off) / 2)
        }
    }

    func isPreset(_ band: Double) -> Bool {
        let rounded = band.rounded()
        return (0...maximum).contains(rounded) && abs(band - rounded) < 0.0001
    }
}

private final class DialFeedback: ObservableObject {
    private let haptic = UISelectionFeedbackGenerator()
    private var audioPlayer: AVAudioPlayer?

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        audioPlayer = try? AVAudioPlayer(data: Self.makeClickData())
        audioPlayer?.volume = 0.28
        audioPlayer?.prepareToPlay()
    }

    func prepare() {
        haptic.prepare()
    }

    func tick() {
        haptic.selectionChanged()
        haptic.prepare()
        audioPlayer?.currentTime = 0
        audioPlayer?.play()
    }

    private static func makeClickData() -> Data {
        let sampleRate: UInt32 = 44_100
        let frameCount = Int(Double(sampleRate) * 0.012)
        var samples = Data(capacity: frameCount * MemoryLayout<Int16>.size)

        for frame in 0..<frameCount {
            let time = Double(frame) / Double(sampleRate)
            let envelope = exp(-time * 230)
            let tone = sin(2 * .pi * 1_900 * time)
                + (0.35 * sin(2 * .pi * 3_100 * time))
            let amplitude = max(-1, min(1, tone * envelope * 0.5))
            append(Int16(amplitude * Double(Int16.max)), to: &samples)
        }

        let dataSize = UInt32(samples.count)
        var wave = Data()
        wave.append(contentsOf: "RIFF".utf8)
        append(UInt32(36) + dataSize, to: &wave)
        wave.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16), to: &wave)
        append(UInt16(1), to: &wave)
        append(UInt16(1), to: &wave)
        append(sampleRate, to: &wave)
        append(sampleRate * 2, to: &wave)
        append(UInt16(2), to: &wave)
        append(UInt16(16), to: &wave)
        wave.append(contentsOf: "data".utf8)
        append(dataSize, to: &wave)
        wave.append(samples)
        return wave
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { bytes in
            data.append(contentsOf: bytes)
        }
    }
}

struct ContentView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var controller: ClimateController

    @State private var activeSheet: ControlSheet?

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    thermostatCard(minHeight: max(0, proxy.size.height - 32))

                    if let error = controller.errorMessage, !error.isEmpty {
                        errorCard(error)
                    }
                }
                .padding()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                controlMenu
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .manual:
                ManualControlView(settings: settings, controller: controller)
            case .hysteresis:
                HysteresisView(settings: settings, controller: controller)
            case .server:
                SettingsView(settings: settings)
            case .monitoring:
                MonitoringView(url: settings.monitoringURL)
            }
        }
        .refreshable {
            await controller.refresh(baseURL: settings.controllerURL)
        }
        .onAppear {
            controller.start(baseURL: settings.controllerURL)
        }
        .onDisappear {
            controller.stop()
        }
        .onChange(of: settings.controllerURL) { newURL in
            controller.start(baseURL: newURL)
        }
    }

    private func thermostatCard(minHeight: CGFloat) -> some View {
        VStack(spacing: 20) {
            HStack {
                Label(controller.controlMode, systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                connectionBadge
            }

            modeSelector

            Spacer(minLength: 0)

            ThermostatDial(
                temperature: $controller.desiredTemperature,
                currentTemperature: controller.currentTemperature,
                mode: controller.selectedMode,
                operatingMode: controller.operatingMode,
                onCommit: { value in
                    controller.desiredTemperature = value
                    Task {
                        await controller.setHysteresisTarget(baseURL: settings.controllerURL)
                    }
                }
            )
            .frame(maxWidth: 330)
            .allowsHitTesting(!controller.isWorking && controller.currentTemperature != nil)

            Spacer(minLength: 0)

            if controller.isWorking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Applying hysteresis target")
            }

            VStack(spacing: 10) {
                monitoringButton
                settingsButton
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var settingsButton: some View {
        Button {
            activeSheet = .settings
        } label: {
            HStack(spacing: 12) {
                Label("Settings", systemImage: "gearshape")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color(uiColor: .tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home-settings-button")
    }

    private var monitoringButton: some View {
        Button {
            activeSheet = .monitoring
        } label: {
            HStack(spacing: 12) {
                Label("Monitoring", systemImage: "chart.xyaxis.line")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color(uiColor: .tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home-monitoring-button")
    }

    private var modeSelector: some View {
        HStack(spacing: 6) {
            ForEach(TemperatureMode.allCases, id: \.self) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controller.selectMode(mode)
                    }
                } label: {
                    Label(mode.title, systemImage: mode.icon)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(controller.selectedMode == mode ? .white : mode.color)
                        .background(controller.selectedMode == mode ? mode.color : Color.clear)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(controller.selectedMode == mode ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color(uiColor: .tertiarySystemFill))
        .clipShape(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Temperature mode")
    }

    private var controlMenu: some View {
        Menu {
            Button {
                activeSheet = .manual
            } label: {
                Label("Manual Control", systemImage: "hand.tap")
            }

            Button {
                activeSheet = .monitoring
            } label: {
                Label("Monitoring", systemImage: "chart.xyaxis.line")
            }

            Divider()

            Button {
                Task {
                    await controller.refresh(baseURL: settings.controllerURL)
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button {
                activeSheet = .server
            } label: {
                Label("Server Settings", systemImage: "network")
            }
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Controller Menu")
    }

    private var connectionBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(connectionColor)
                .frame(width: 8, height: 8)
            Text(connectionLabel)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(connectionColor.opacity(0.12))
        .clipShape(Capsule())
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Controller needs attention", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button("Retry") {
                    Task {
                        await controller.refresh(baseURL: settings.controllerURL)
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Server Settings") {
                    activeSheet = .server
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.orange.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var connectionLabel: String {
        switch controller.connectionStatus {
        case .idle: return "Idle"
        case .connecting: return "Connecting"
        case .connected: return "Online"
        case .failed: return "Attention"
        }
    }

    private var connectionColor: Color {
        switch controller.connectionStatus {
        case .connected: return .green
        case .failed: return .orange
        default: return .secondary
        }
    }
}

private enum MonitoringLoadState: Equatable {
    case loading
    case loaded
    case failed(String)
}

private struct MonitoringView: View {
    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var loadState: MonitoringLoadState = .loading
    @State private var reloadToken = UUID()

    var body: some View {
        NavigationStack {
            ZStack {
                MonitoringWebView(url: url, loadState: $loadState)
                    .id(reloadToken)
                    .ignoresSafeArea(edges: .bottom)

                switch loadState {
                case .loading:
                    ProgressView("Loading monitoring…")
                        .padding(18)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                case .loaded:
                    EmptyView()
                case let .failed(message):
                    VStack(spacing: 12) {
                        Label("Unable to load monitoring", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Retry") {
                            loadState = .loading
                            reloadToken = UUID()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(22)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding()
                }
            }
            .navigationTitle("Monitoring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MonitoringWebView: UIViewRepresentable {
    let url: URL
    @Binding var loadState: MonitoringLoadState

    func makeCoordinator() -> Coordinator {
        Coordinator(loadState: $loadState)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let hideWebNavigation = WKUserScript(
            source: "document.addEventListener('DOMContentLoaded',function(){const link=document.querySelector('.back-link');if(link){link.style.display='none';}});",
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        configuration.userContentController.addUserScript(hideWebNavigation)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.currentURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.currentURL != url else { return }
        context.coordinator.currentURL = url
        webView.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding private var loadState: MonitoringLoadState
        var currentURL: URL?

        init(loadState: Binding<MonitoringLoadState>) {
            _loadState = loadState
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            loadState = .loading
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loadState = .loaded
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            handle(error)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            handle(error)
        }

        private func handle(_ error: Error) {
            let nsError = error as NSError
            guard !(nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) else {
                return
            }
            loadState = .failed(error.localizedDescription)
        }
    }
}

private struct HysteresisBandRail: View {
    @Binding var band: Double

    let target: Double
    let mode: TemperatureMode
    let isDisabled: Bool
    let onCommit: () -> Void

    private let scale = HysteresisBandScale()
    private let thumbSize = 44.0

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Comfort band")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(bandLabel)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { proxy in
                let trackWidth = max(proxy.size.width - thumbSize, 1)
                let progress = scale.fraction(for: band)
                let thumbOffset = trackWidth * progress

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.1))
                        .frame(width: trackWidth, height: 8)
                        .offset(x: thumbSize / 2)

                    Capsule()
                        .fill(mode.color)
                        .frame(width: max(thumbOffset, 4), height: 8)
                        .offset(x: thumbSize / 2)

                    ForEach(0...3, id: \.self) { value in
                        Capsule()
                            .fill(Color.white.opacity(Double(value) <= band ? 0.9 : 0.35))
                            .frame(width: 3, height: 15)
                            .position(
                                x: (thumbSize / 2) + (trackWidth * Double(value) / 3),
                                y: proxy.size.height / 2
                            )
                    }

                    Circle()
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay {
                            Text("\(format(band))°")
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(mode.color)
                        }
                        .shadow(color: .black.opacity(0.45), radius: 7, y: 4)
                        .offset(x: thumbOffset)
                        .animation(.easeOut(duration: 0.12), value: band)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            band = scale.value(
                                atX: gesture.location.x - (thumbSize / 2),
                                width: trackWidth
                            )
                        }
                        .onEnded { _ in onCommit() }
                )
            }
            .frame(height: 52)

            HStack {
                ForEach(0...3, id: \.self) { value in
                    Text("\(value)")
                    if value < 3 { Spacer() }
                }
            }
            .padding(.horizontal, thumbSize / 2 - 3)
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack {
                Text("Starts \(format(startThreshold))°")
                Spacer()
                Text("Stops \(format(stopThreshold))°")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .opacity(isDisabled ? 0.55 : 1)
        .allowsHitTesting(!isDisabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Comfort band")
        .accessibilityValue(bandLabel)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                band = min(scale.maximum, floor(band) + 1)
                onCommit()
            case .decrement:
                band = max(0, ceil(band) - 1)
                onCommit()
            @unknown default:
                break
            }
        }
    }

    private var bandLabel: String {
        let value = "±\(format(band))°F"
        return scale.isPreset(band) ? value : "Custom · \(value)"
    }

    private var startThreshold: Double {
        mode == .heat ? target - band : target + band
    }

    private var stopThreshold: Double {
        mode == .heat ? target + band : target - band
    }

    private func format(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        if (value * 2).rounded() == value * 2 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }
}

private struct ThermostatDialTicks: View, Animatable {
    var progress: Double
    let scale: ThermostatDialScale

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side * 0.405
            let clampedProgress = min(max(progress, 0), 1)

            for index in 0...scale.tickCount {
                let tickProgress = Double(index) / Double(scale.tickCount)
                let radians = angle(for: tickProgress)
                let isLit = tickProgress <= clampedProgress
                let length = side * (isLit ? 0.043 : 0.032)
                var path = Path()
                path.move(to: point(at: radius, angle: radians, center: center))
                path.addLine(to: point(at: radius - length, angle: radians, center: center))
                context.stroke(
                    path,
                    with: .color(.white.opacity(isLit ? 0.86 : 0.28)),
                    style: StrokeStyle(
                        lineWidth: max(1.25, side * 0.005),
                        lineCap: .round
                    )
                )
            }

            let markerRadians = angle(for: clampedProgress)
            var marker = Path()
            marker.move(to: point(at: radius + 2, angle: markerRadians, center: center))
            marker.addLine(
                to: point(
                    at: radius - (side * 0.1),
                    angle: markerRadians,
                    center: center
                )
            )
            context.stroke(
                marker,
                with: .color(.white),
                style: StrokeStyle(lineWidth: max(4, side * 0.016), lineCap: .round)
            )
        }
    }

    private func angle(for progress: Double) -> Double {
        (scale.startDegrees + (scale.sweepDegrees * progress)) * .pi / 180
    }

    private func point(at radius: Double, angle: Double, center: CGPoint) -> CGPoint {
        CGPoint(
            x: center.x + (cos(angle) * radius),
            y: center.y + (sin(angle) * radius)
        )
    }
}

private struct ThermostatDial: View {
    @Binding var temperature: Double

    @StateObject private var feedback = DialFeedback()
    @State private var dragStartTemperature: Double?
    @State private var lastDragDegrees: Double?
    @State private var accumulatedDragDegrees = 0.0
    @State private var lastFeedbackTemperature: Int?

    let currentTemperature: Double?
    let mode: TemperatureMode
    let operatingMode: String
    let onCommit: (Double) -> Void

    private var scale: ThermostatDialScale {
        ThermostatDialScale(minimum: 41, maximum: 89)
    }

    private let motion = ThermostatDialMotion.thermostat

    private var settleAnimation: Animation {
        .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let progress = scale.fraction(for: temperature)
            let isDragging = dragStartTemperature != nil
            let edgeLabelPosition = scale.position(
                for: temperature,
                radius: side * 0.455,
                tangentOffset: side * 0.09,
                center: CGPoint(x: side / 2, y: side / 2)
            )

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.black, Color(white: 0.18), .black],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 2))
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 5)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [mode.color, mode.color.opacity(0.72)],
                            center: .center,
                            startRadius: 10,
                            endRadius: side * 0.48
                        )
                    )
                    .padding(side * 0.065)

                ThermostatDialTicks(progress: progress, scale: scale)
                    .animation(isDragging ? nil : settleAnimation, value: progress)

                if isDragging {
                    Text("\(Int(temperature.rounded()))°")
                        .font(
                            .system(
                                size: max(18, side * 0.06),
                                weight: .bold,
                                design: .rounded
                            )
                        )
                        .monospacedDigit()
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                        .overlay {
                            Capsule().stroke(Color.black.opacity(0.14), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.38), radius: 5, y: 2)
                        .position(edgeLabelPosition)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .zIndex(10)
                }

                VStack(spacing: 2) {
                    Text(mode.dialStatus(for: operatingMode))
                        .font(.caption.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.9))

                    Text("\(Int(temperature.rounded()))°")
                        .font(.system(size: 76, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }

                if let currentTemperature {
                    VStack(spacing: 1) {
                        Text("\(Int(currentTemperature.rounded()))°")
                            .font(.title3.weight(.medium))
                            .monospacedDigit()

                        Text("CURRENT")
                            .font(.system(size: 8, weight: .semibold))
                            .tracking(0.8)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .position(x: side * 0.79, y: side * 0.5)
                    .accessibilityLabel("Current temperature")
                    .accessibilityValue("\(Int(currentTemperature.rounded())) degrees")
                }

            }
            .frame(width: side, height: side)
            .scaleEffect(isDragging ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: isDragging)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        updateDrag(
                            at: gesture.location,
                            in: CGSize(width: side, height: side)
                        )
                    }
                    .onEnded { _ in
                        let start = dragStartTemperature
                        let value = scale.committedValue(temperature)
                        resetDrag()
                        temperature = value
                        if start.map(scale.committedValue) != value {
                            onCommit(value)
                        }
                    }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mode.title) temperature")
        .accessibilityValue("\(Int(temperature.rounded())) degrees")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                let value = min(scale.maximum, temperature + 1)
                temperature = value
                feedback.tick()
                onCommit(scale.committedValue(value))
            case .decrement:
                let value = max(scale.minimum, temperature - 1)
                temperature = value
                feedback.tick()
                onCommit(scale.committedValue(value))
            @unknown default:
                break
            }
        }
    }

    private func updateDrag(at location: CGPoint, in size: CGSize) {
        guard let currentDegrees = motion.angle(at: location, in: size) else {
            lastDragDegrees = nil
            return
        }

        guard let start = dragStartTemperature else {
            dragStartTemperature = temperature
            lastDragDegrees = currentDegrees
            accumulatedDragDegrees = 0
            lastFeedbackTemperature = Int(temperature.rounded())
            feedback.prepare()
            return
        }

        guard let previousDegrees = lastDragDegrees else {
            lastDragDegrees = currentDegrees
            return
        }

        let proposedDegrees = accumulatedDragDegrees
            + motion.trackedDelta(from: previousDegrees, to: currentDegrees)
        accumulatedDragDegrees = motion.clampedAccumulatedDegrees(
            startingAt: start,
            accumulatedDegrees: proposedDegrees,
            minimum: scale.minimum,
            maximum: scale.maximum
        )
        lastDragDegrees = currentDegrees
        let value = motion.value(
            startingAt: start,
            accumulatedDegrees: accumulatedDragDegrees,
            minimum: scale.minimum,
            maximum: scale.maximum
        )
        let detent = Int(value.rounded())
        if detent != lastFeedbackTemperature {
            lastFeedbackTemperature = detent
            feedback.tick()
        }
        temperature = value
    }

    private func resetDrag() {
        dragStartTemperature = nil
        lastDragDegrees = nil
        accumulatedDragDegrees = 0
        lastFeedbackTemperature = nil
    }
}

extension TemperatureMode {
    var title: String {
        rawValue.capitalized
    }

    var icon: String {
        self == .heat ? "flame.fill" : "snowflake"
    }

    var color: Color {
        self == .heat ? .orange : .blue
    }

    func dialStatus(for operatingMode: String) -> String {
        switch (self, operatingMode) {
        case (.heat, "Heating"):
            return "HEATING"
        case (.cool, "Cooling"):
            return "COOLING"
        default:
            return rawValue.uppercased()
        }
    }
}

enum ControlSheet: String, Identifiable {
    case manual
    case hysteresis
    case server
    case monitoring

    static let settings = ControlSheet.hysteresis

    var id: String { rawValue }
}

struct ManualControlView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var controller: ClimateController
    @Environment(\.dismiss) private var dismiss

    @State private var heatSetpoint = 70.0
    @State private var coolSetpoint = 76.0
    @State private var holdMinutes = 60
    @State private var fanMode = "auto"

    var body: some View {
        NavigationStack {
            Form {
                Section("Heat Hold") {
                    Stepper(
                        "Setpoint: \(Int(heatSetpoint))°",
                        value: $heatSetpoint,
                        in: 40...90,
                        step: 1
                    )
                    holdStepper
                    Button("Start Heat") {
                        Task {
                            await controller.sendCommand(
                                action: "heat",
                                setpoint: heatSetpoint,
                                holdMinutes: holdMinutes,
                                baseURL: settings.controllerURL
                            )
                        }
                    }
                }

                Section("Cool Hold") {
                    Stepper(
                        "Setpoint: \(Int(coolSetpoint))°",
                        value: $coolSetpoint,
                        in: 40...90,
                        step: 1
                    )
                    holdStepper
                    Button("Start Cool") {
                        Task {
                            await controller.sendCommand(
                                action: "cool",
                                setpoint: coolSetpoint,
                                holdMinutes: holdMinutes,
                                baseURL: settings.controllerURL
                            )
                        }
                    }
                }

                Section("Fan & Hold") {
                    Picker("Fan Mode", selection: $fanMode) {
                        Text("Auto").tag("auto")
                        Text("On").tag("on")
                    }
                    Button("Set Fan") {
                        Task {
                            await controller.sendCommand(
                                action: "fan",
                                fanMode: fanMode,
                                baseURL: settings.controllerURL
                            )
                        }
                    }
                    Button("Cancel Hold", role: .destructive) {
                        Task {
                            await controller.sendCommand(
                                action: "cancel",
                                baseURL: settings.controllerURL
                            )
                        }
                    }
                }

                if controller.isWorking {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Sending command…")
                        }
                    }
                }
            }
            .navigationTitle("Manual Control")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                heatSetpoint = controller.snapshot?.status?.heatSetpoint ?? heatSetpoint
                coolSetpoint = controller.snapshot?.status?.coolSetpoint ?? coolSetpoint
                holdMinutes = controller.snapshot?.config?.holdMinutes ?? holdMinutes
                fanMode = controller.snapshot?.status?.fanMode == 1 ? "on" : "auto"
            }
        }
    }

    private var holdStepper: some View {
        Stepper(
            "Hold: \(holdMinutes) minutes",
            value: $holdMinutes,
            in: 15...1440,
            step: 15
        )
    }
}

struct HysteresisView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var controller: ClimateController
    @Environment(\.dismiss) private var dismiss

    @State private var controlMode = "hysteresis"
    @State private var enableHeat = true
    @State private var enableCool = false
    @State private var heatOnBelow = 68.0
    @State private var heatOffAt = 71.0
    @State private var coolOnAbove = 76.0
    @State private var coolOffAt = 74.0
    @State private var hysteresisBand = 1.0
    @State private var legacyHysteresisBand = 1.0
    @State private var bandMode: TemperatureMode = .heat
    @State private var pollInterval = 60

    var body: some View {
        NavigationStack {
            Form {
                Section("Control Mode") {
                    Picker("Control Mode", selection: $controlMode) {
                        Text("Hysteresis").tag("hysteresis")
                        Text("Manual").tag("manual")
                        Text("Schedule").tag("schedule")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Enabled Systems") {
                    Toggle("Heat", isOn: $enableHeat)
                    Toggle("Cool", isOn: $enableCool)
                }

                if controlMode == "hysteresis" {
                    Section("Hysteresis") {
                        Picker("Comfort band system", selection: $bandMode) {
                            Text("Heat").tag(TemperatureMode.heat)
                            Text("Cool").tag(TemperatureMode.cool)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: bandMode) { newMode in
                            syncBandFromThresholds(for: newMode)
                        }

                        HysteresisBandRail(
                            band: $hysteresisBand,
                            target: hysteresisTarget,
                            mode: bandMode,
                            isDisabled: controller.isWorking,
                            onCommit: applyHysteresisBand
                        )
                        .padding(.vertical, 4)
                    }
                }

                Section("Heat Thresholds") {
                    Stepper("On at or below: \(format(heatOnBelow))°", value: heatOnBelowBinding, in: 40...89, step: 0.5)
                    Stepper("Off at: \(format(heatOffAt))°", value: heatOffAtBinding, in: 41...90, step: 0.5)
                }

                Section("Cool Thresholds") {
                    Stepper("On at or above: \(format(coolOnAbove))°", value: coolOnAboveBinding, in: 41...90, step: 0.5)
                    Stepper("Off at: \(format(coolOffAt))°", value: coolOffAtBinding, in: 40...89, step: 0.5)
                }

                Section("Timing") {
                    Stepper("Poll every \(pollInterval) seconds", value: $pollInterval, in: 5...3600, step: 5)
                }
            }
            .navigationTitle("Control Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            let saved = await controller.updateConfiguration(
                                [
                                    "control_mode": controlMode,
                                    "enable_heat": enableHeat,
                                    "enable_cool": enableCool,
                                    "hysteresis_band": legacyHysteresisBand,
                                    "heat_on_below": heatOnBelow,
                                    "heat_off_at": heatOffAt,
                                    "cool_on_above": coolOnAbove,
                                    "cool_off_at": coolOffAt,
                                    "poll_interval_seconds": pollInterval,
                                ],
                                baseURL: settings.controllerURL
                            )
                            if saved { dismiss() }
                        }
                    }
                    .disabled(
                        controller.isWorking
                            || heatOnBelow > heatOffAt
                            || coolOnAbove < coolOffAt
                    )
                }
            }
            .onAppear(perform: loadConfiguration)
        }
    }

    private func loadConfiguration() {
        guard let config = controller.snapshot?.config else { return }
        controlMode = config.controlMode
        enableHeat = config.enableHeat
        enableCool = config.enableCool
        heatOnBelow = config.heatOnBelow
        heatOffAt = config.heatOffAt
        coolOnAbove = config.coolOnAbove
        coolOffAt = config.coolOffAt
        legacyHysteresisBand = config.hysteresisBand
        bandMode = config.enableCool && !config.enableHeat ? .cool : .heat
        syncBandFromThresholds(for: bandMode)
        pollInterval = config.pollIntervalSeconds
    }

    private var hysteresisTarget: Double {
        switch bandMode {
        case .heat:
            return (heatOnBelow + heatOffAt) / 2
        case .cool:
            return (coolOnAbove + coolOffAt) / 2
        }
    }

    private func applyHysteresisBand() {
        let thresholds = HysteresisBandScale().thresholds(
            target: hysteresisTarget,
            band: hysteresisBand,
            mode: bandMode
        )
        legacyHysteresisBand = hysteresisBand.rounded()
        switch bandMode {
        case .heat:
            heatOnBelow = thresholds.on
            heatOffAt = thresholds.off
        case .cool:
            coolOnAbove = thresholds.on
            coolOffAt = thresholds.off
        }
    }

    private func syncBandFromThresholds(for mode: TemperatureMode) {
        guard bandMode == mode else { return }
        let scale = HysteresisBandScale()
        switch mode {
        case .heat:
            hysteresisBand = scale.band(on: heatOnBelow, off: heatOffAt, mode: .heat)
        case .cool:
            hysteresisBand = scale.band(on: coolOnAbove, off: coolOffAt, mode: .cool)
        }
    }

    private var heatOnBelowBinding: Binding<Double> {
        Binding(
            get: { heatOnBelow },
            set: {
                heatOnBelow = $0
                syncBandFromThresholds(for: .heat)
            }
        )
    }

    private var heatOffAtBinding: Binding<Double> {
        Binding(
            get: { heatOffAt },
            set: {
                heatOffAt = $0
                syncBandFromThresholds(for: .heat)
            }
        )
    }

    private var coolOnAboveBinding: Binding<Double> {
        Binding(
            get: { coolOnAbove },
            set: {
                coolOnAbove = $0
                syncBandFromThresholds(for: .cool)
            }
        )
    }

    private var coolOffAtBinding: Binding<Double> {
        Binding(
            get: { coolOffAt },
            set: {
                coolOffAt = $0
                syncBandFromThresholds(for: .cool)
            }
        )
    }

    private func format(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        if (value * 2).rounded() == value * 2 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var urlString: String
    @State private var errorMessage: String?

    init(settings: AppSettings) {
        self.settings = settings
        _urlString = State(initialValue: settings.controllerURLString)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("http://192.168.1.10:8000", text: $urlString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    Text("Use the LAN address where the Redlink server is running.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundColor(.red)
                }
            }
            .navigationTitle("Server Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        if settings.updateURL(urlString) {
                            dismiss()
                        } else {
                            errorMessage = "Enter a valid http(s) URL."
                        }
                    }
                }
            }
        }
    }
}
