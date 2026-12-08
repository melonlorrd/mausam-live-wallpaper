import AppKit

/// Text of the optional overlay (docs/visual-design.md, Overlay). Pure, so it is testable without AppKit views.
enum OverlayText {
    static let attribution = "Weather data by Open-Meteo.com"

    struct Lines: Equatable, Sendable {
        var place: String
        /// Nil until a point forecast exists.
        var weather: String?
        var status: String
    }

    static func lines(place: String, point: PointForecast?, status: WeatherScheduler.Status, now: Date,
                      locale: Locale = .autoupdatingCurrent) -> Lines {
        Lines(place: place, weather: point.map { weatherLine($0, locale: locale) }, status: statusLine(status, now: now))
    }

    /// "24°  ·  ↗ 3.4 m/s  ·  Clouds 40%", units from the locale.
    static func weatherLine(_ point: PointForecast, locale: Locale) -> String {
        let temperature = MeasurementFormatter()
        temperature.locale = locale
        temperature.unitOptions = []  // convert to the locale's unit
        temperature.unitStyle = .short
        temperature.numberFormatter.maximumFractionDigits = 0
        let speed = MeasurementFormatter()
        speed.locale = locale
        speed.unitOptions = []
        speed.unitStyle = .medium
        speed.numberFormatter.maximumFractionDigits = 1
        let percent = NumberFormatter()
        percent.locale = locale
        percent.numberStyle = .percent
        let t = temperature.string(from: Measurement(value: point.temperature, unit: UnitTemperature.celsius))
        let s = speed.string(from: Measurement(value: point.windSpeed, unit: UnitSpeed.metersPerSecond))
        let c = percent.string(from: NSNumber(value: point.cloudCover)) ?? ""
        return "\(t)  ·  \(arrow(fromDirection: point.windDirection)) \(s)  ·  Clouds \(c)"
    }

    /// The arrow points where the wind blows **to**: "from" + 180°, rounded to one of eight directions.
    static func arrow(fromDirection degrees: Double) -> String {
        let arrows = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
        let to = (degrees + 180).truncatingRemainder(dividingBy: 360)
        let index = Int(((to < 0 ? to + 360 : to) / 45).rounded()) % 8
        return arrows[index]
    }

    /// Line 3. The attribution stays when offline too (CC BY 4.0, docs/weather-data.md).
    static func statusLine(_ status: WeatherScheduler.Status, now: Date) -> String {
        switch status {
        case .idle, .fetching:
            return attribution
        case .ok(let updated):
            return "Updated \(WeatherStatusText.age(of: updated, now: now))  ·  \(attribution)"
        case .failed(let last):
            let age = last.map { "Offline · last updated \(WeatherStatusText.age(of: $0, now: now))" } ?? "Offline · no weather yet"
            return "\(age)  ·  \(attribution)"
        }
    }
}

/// Transparent text above the Metal view, bottom-left of the primary display. Not drawn in Metal and not
/// part of the mirrored wallpaper still. Updated at most once a minute, so it costs nothing per frame.
@MainActor
final class OverlayView: NSView {
    static let leftInset: CGFloat = 24
    static let bottomInset: CGFloat = 72  // above the Dock area
    static let fadeSeconds: TimeInterval = 1.5

    private let placeLabel = OverlayView.label(size: 13, opacity: 0.55)
    private let weatherLabel = OverlayView.label(size: 13, opacity: 0.55)
    private let statusLabel = OverlayView.label(size: 11, opacity: 0.35)
    private var shown: OverlayText.Lines?
    private(set) var isVisible = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        let stack = NSStackView(views: [placeLabel, weatherLabel, statusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leftInset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.bottomInset),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Fills the superview (the Metal view), following its size.
    func attach(to parent: NSView) {
        guard superview !== parent else { return }
        removeFromSuperview()
        frame = parent.bounds
        autoresizingMask = [.width, .height]
        parent.addSubview(self)
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeSeconds
            animator().alphaValue = visible ? 1 : 0
        }
    }

    /// Cross-fades only the lines that changed.
    func show(_ lines: OverlayText.Lines) {
        guard lines != shown else { return }
        set(placeLabel, lines.place)
        set(weatherLabel, lines.weather ?? "")
        weatherLabel.isHidden = lines.weather == nil
        set(statusLabel, lines.status)
        shown = lines
    }

    private func set(_ label: NSTextField, _ text: String) {
        guard label.stringValue != text else { return }
        if shown != nil, isVisible {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.5
            label.layer?.add(fade, forKey: "text")
        }
        label.stringValue = text
    }

    private static func label(size: CGFloat, opacity: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        label.textColor = NSColor.white.withAlphaComponent(opacity)
        label.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 1
        label.shadow = shadow
        return label
    }
}
