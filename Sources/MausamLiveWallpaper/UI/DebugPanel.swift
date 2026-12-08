import AppKit
import Observation
import SwiftUI

/// Debug Panel state (docs/rendering.md, Debug overrides). `--dev` only; nothing here is saved.
@MainActor
@Observable
final class DebugSettings {
    /// nil = Live: the real forecast (synthetic calm until one exists). A mood replaces it with a synthetic field.
    var mood: SyntheticField.Mood? { didSet { onChange?() } }
    /// Seconds added to the clock used for forecast hours (`--dev` hour-boundary test).
    var clockOffset: Double = 0 { didSet { onChange?() } }
    @ObservationIgnored var onJumpToNextHour: (() -> Void)?
    /// Time of day: local solar time (12 = sun highest) at the region centre, today.
    var overrideTime = false { didSet { onChange?() } }
    var solarHour = 12.0 { didSet { onChange?() } }
    /// A test location instead of the config one; the config file is not changed.
    var testLocation: TestLocation = .config { didSet { onChange?() } }
    var freeze = false { didSet { onChange?() } }
    var showWindField = false { didSet { onChange?() } }
    /// Every weather request fails like a lost network, to watch the retry schedule.
    var simulateOffline = false { didSet { onChange?() } }

    // Read-outs, written by the coordinator once a second while the panel is open.
    var framesPerSecond = 0.0
    var gpuMilliseconds: Double?

    @ObservationIgnored var onChange: (() -> Void)?
}

extension DebugSettings {
    /// The test locations of docs/location-and-regions.md. Hard-coded places are allowed here only (rule 6).
    enum TestLocation: String, CaseIterable, Sendable {
        case config = "From config", bengaluru = "Bengaluru", lisbon = "Lisbon", midPacific = "Mid-Pacific"
        case tromso = "Tromsø", suva = "Suva, Fiji"

        var coordinate: Coordinate? {
            switch self {
            case .config: nil
            case .bengaluru: Coordinate(latitude: 12.97, longitude: 77.59)
            case .lisbon: Coordinate(latitude: 38.72, longitude: -9.14)
            case .midPacific: Coordinate(latitude: 0, longitude: -150)
            case .tromso: Coordinate(latitude: 69.65, longitude: 18.96)
            case .suva: Coordinate(latitude: -18.14, longitude: 178.44)
            }
        }
    }

    /// The moment on `day` (UTC calendar day) when local solar time at `longitude` is `solarHour`.
    /// Solar time runs 4 minutes per degree east of Greenwich, so no time-zone data is needed.
    nonisolated static func date(solarHour: Double, longitude: Double, day: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        let midnight = calendar.startOfDay(for: day)
        return midnight.addingTimeInterval((solarHour - longitude / 15) * 3600)
    }
}

struct DebugPanelView: View {
    @Bindable var settings: DebugSettings

    var body: some View {
        Form {
            Picker("Mood", selection: $settings.mood) {
                Text("Live").tag(SyntheticField.Mood?.none)
                ForEach(SyntheticField.Mood.allCases, id: \.self) { mood in
                    Text(Self.title(mood)).tag(SyntheticField.Mood?.some(mood))
                }
            }
            .pickerStyle(.segmented)

            Picker("Location", selection: $settings.testLocation) {
                ForEach(DebugSettings.TestLocation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }

            Toggle("Override time of day", isOn: $settings.overrideTime)
            HStack {
                Slider(value: $settings.solarHour, in: 0...24, step: 0.25)
                Text(String(format: "%02d:%02d", Int(settings.solarHour) % 24, Int(settings.solarHour * 60) % 60))
                    .monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            .disabled(!settings.overrideTime)

            Toggle("Freeze simulation", isOn: $settings.freeze)
            Toggle("Show wind field", isOn: $settings.showWindField)
            Toggle("Simulate offline", isOn: $settings.simulateOffline)
            HStack {
                Text("Forecast clock")
                Spacer()
                Text(settings.clockOffset == 0 ? "now" : String(format: "%+.0f s", settings.clockOffset)).monospacedDigit()
                Button("Next hour - 10 s") { settings.onJumpToNextHour?() }
                Button("Reset") { settings.clockOffset = 0 }
            }

            LabeledContent("Frame rate", value: String(format: "%.1f fps", settings.framesPerSecond))
            LabeledContent("GPU time", value: settings.gpuMilliseconds.map { String(format: "%.2f ms per frame", $0) } ?? "–")
        }
        .formStyle(.grouped)
        // A grouped form scrolls and reports no height of its own; take its ideal height.
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 420)
    }

    private static func title(_ mood: SyntheticField.Mood) -> String {
        switch mood {
        case .calm: "Calm"
        case .windy: "Windy"
        case .monsoon: "Monsoon"
        case .clearNight: "Clear night"
        }
    }
}

/// The Debug Panel window. Opening it starts GPU timing; closing it stops it.
@MainActor
final class DebugPanelController: NSObject, NSWindowDelegate {
    let settings = DebugSettings()
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    private var window: NSWindow?

    func show() {
        if window == nil {
            // A hosting controller sizes the window to the form.
            let window = NSWindow(contentViewController: NSHostingController(rootView: DebugPanelView(settings: settings)))
            window.styleMask = [.titled, .closable]
            window.title = "\(AppInfo.name) Debug Panel"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        onOpen?()
        // An accessory app has to activate itself for its window to come to the front.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
