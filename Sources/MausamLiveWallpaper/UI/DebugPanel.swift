import AppKit
import Observation
import SwiftUI

/// Debug Panel state (docs/rendering.md, Debug overrides). `--dev` only; nothing here is saved.
@MainActor
@Observable
final class DebugSettings {
    var mood = SyntheticField.defaultMood { didSet { onChange?() } }
    /// Stands in for "time of day" until SolarPosition and a region exist (Milestone 3).
    var overrideSun = false { didSet { onChange?() } }
    var sunElevation = -20.0 { didSet { onChange?() } }
    var freeze = false { didSet { onChange?() } }
    var showWindField = false { didSet { onChange?() } }

    // Read-outs, written by the coordinator once a second while the panel is open.
    var framesPerSecond = 0.0
    var gpuMilliseconds: Double?

    @ObservationIgnored var onChange: (() -> Void)?
}

struct DebugPanelView: View {
    @Bindable var settings: DebugSettings

    var body: some View {
        Form {
            Picker("Mood", selection: $settings.mood) {
                ForEach(SyntheticField.Mood.allCases, id: \.self) { mood in
                    Text(Self.title(mood)).tag(mood)
                }
            }
            .pickerStyle(.segmented)

            Toggle("Override sun elevation", isOn: $settings.overrideSun)
            HStack {
                Slider(value: $settings.sunElevation, in: -20...30, step: 1)
                Text("\(Int(settings.sunElevation))°").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            .disabled(!settings.overrideSun)

            Toggle("Freeze simulation", isOn: $settings.freeze)
            Toggle("Show wind field", isOn: $settings.showWindField)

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
