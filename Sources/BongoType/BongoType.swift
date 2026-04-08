import AppKit
import SwiftUI
import ApplicationServices

// MARK: - State

final class BongoState: ObservableObject {
    @Published var isLeftPaw: Bool = true
    @Published var isPinned: Bool = false
    @Published var tapCount: Int = 0

    // Intensity: smoothly decaying "heat" value driven by typing speed.
    // Stored as the value at `lastTapTime`; current intensity at any later
    // moment is derived by an exponential decay — no timer required.
    @Published private(set) var rawIntensity: Double = 0
    @Published private(set) var lastTapTime: Date = .distantPast

    private let intensityTau: Double = 0.6   // seconds — decay half-life-ish
    private let intensityKick: Double = 0.18 // added per keystroke

    func recordTap() {
        let now = Date()
        let dt = max(0, now.timeIntervalSince(lastTapTime))
        let decayed = rawIntensity * exp(-dt / intensityTau)
        rawIntensity = min(1.0, decayed + intensityKick)
        lastTapTime = now

        isLeftPaw.toggle()
        tapCount &+= 1
    }

    func intensity(at time: Date) -> Double {
        let dt = max(0, time.timeIntervalSince(lastTapTime))
        return rawIntensity * exp(-dt / intensityTau)
    }
}

// MARK: - SwiftUI View

// MARK: - Flame Canvas

/// Procedural fire effect. Draws ~30 soft blobs that rise and fade, using a
/// plus-lighter blend so overlapping colors add up to a bright white-hot core.
/// Particle position/color is a pure function of (time, index, intensity) —
/// no stored state, which makes it cheap and deterministic.
struct FlameCanvas: View {
    let time: Date
    let intensity: Double

    var body: some View {
        Canvas { ctx, size in
            guard intensity > 0.02 else { return }
            ctx.blendMode = .plusLighter
            draw(into: ctx, size: size)
        }
        .blur(radius: 2.5)
        .allowsHitTesting(false)
    }

    private func draw(into ctx: GraphicsContext, size: CGSize) {
        let baseCount = 34
        let count = max(1, Int(Double(baseCount) * intensity))
        let t = time.timeIntervalSinceReferenceDate
        let centerX = size.width / 2
        let baseY = size.height * 0.92
        let rise = size.height * 0.88

        for i in 0..<count {
            let seed = Double(i)
            let lifetime = 0.75 + hash(seed * 2.31) * 0.35
            let phaseOffset = hash(seed * 1.17) * lifetime * 3
            let speed = 0.95 + intensity * 0.35
            let rawPhase = (t * speed + phaseOffset).truncatingRemainder(dividingBy: lifetime)
            let age = rawPhase / lifetime

            // Lateral drift — widens slightly as the particle ages and rises.
            let xNoise = hash(seed * 3.77 + floor(t * 2) * 0.1) * 2 - 1
            let widthAtAge = (0.45 + age * 0.55) * (0.7 + intensity * 0.6)
            let xDrift = xNoise * 16 * widthAtAge
            let x = centerX + xDrift
            let y = baseY - age * rise

            // Particle shape
            let sizeCurve = sin(age * .pi) // 0 → 1 → 0 across life
            let radius = (0.6 + sizeCurve * 0.9) * 7 * (0.55 + intensity * 0.6)

            // Brightness also follows sin curve so particles fade in and out.
            let alpha = sizeCurve * intensity * 0.82

            // Color by age: white-yellow → orange → deep red.
            let color: Color
            if age < 0.22 {
                color = Color(red: 1.0, green: 0.97, blue: 0.55)
            } else if age < 0.5 {
                color = Color(red: 1.0, green: 0.60, blue: 0.12)
            } else {
                color = Color(red: 0.88, green: 0.18, blue: 0.05)
            }

            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
        }
    }

    /// Deterministic pseudo-random in [0, 1) — same trick used in GLSL shaders.
    private func hash(_ x: Double) -> Double {
        let s = sin(x * 12.9898) * 43758.5453
        return s - floor(s)
    }
}

// MARK: - Bongo View

struct BongoView: View {
    @ObservedObject var state: BongoState

    private static let leftImage: NSImage = {
        guard let url = Bundle.module.url(forResource: "left-tap", withExtension: "png"),
              let img = NSImage(contentsOf: url) else {
            fputs("ERROR: failed to load left-tap.png from Bundle.module\n", stderr)
            return NSImage()
        }
        return img
    }()

    private static let rightImage: NSImage = {
        guard let url = Bundle.module.url(forResource: "right-tap", withExtension: "png"),
              let img = NSImage(contentsOf: url) else {
            fputs("ERROR: failed to load right-tap.png from Bundle.module\n", stderr)
            return NSImage()
        }
        return img
    }()

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        return f
    }()

    private var formattedCount: String {
        Self.numberFormatter.string(from: NSNumber(value: state.tapCount)) ?? "\(state.tapCount)"
    }

    var body: some View {
        VStack(spacing: 2) {
            // The badge + flame both update every frame inside this TimelineView.
            // 30Hz is smooth enough for fire and kind to the battery.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let intensity = state.intensity(at: timeline.date)

                ZStack(alignment: .bottom) {
                    FlameCanvas(time: timeline.date, intensity: intensity)
                        .frame(width: 160, height: 70)

                    Text(formattedCount)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(badgeTextColor(intensity: intensity))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.72))
                        )
                        .shadow(
                            color: Color.orange.opacity(intensity * 0.9),
                            radius: intensity * 9
                        )
                        .shadow(
                            color: Color.red.opacity(intensity * 0.6),
                            radius: intensity * 4
                        )
                        .contentTransition(.numericText(value: Double(state.tapCount)))
                        .animation(.snappy(duration: 0.18), value: state.tapCount)
                }
            }

            Image(nsImage: state.isLeftPaw ? Self.leftImage : Self.rightImage)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        }
    }

    /// White when cold, warm yellow-white when on fire.
    private func badgeTextColor(intensity: Double) -> Color {
        Color(
            red: 1.0,
            green: 1.0 - intensity * 0.15,
            blue: 1.0 - intensity * 0.55
        )
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = BongoState()
    private var window: NSWindow!
    private var globalMonitor: Any?
    private var rightClickMonitor: Any?
    private var permissionTimer: Timer?

    private static let pinnedKey = "BongoType.isPinned"
    private static let originXKey = "BongoType.originX"
    private static let originYKey = "BongoType.originY"
    private static let tapCountKey = "BongoType.tapCount"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No dock icon, no menu bar — pure sticker mode.
        NSApp.setActivationPolicy(.accessory)

        // Restore persisted state
        state.isPinned = UserDefaults.standard.bool(forKey: Self.pinnedKey)
        state.tapCount = UserDefaults.standard.integer(forKey: Self.tapCountKey)

        setupWindow()
        setupKeyMonitor()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = rightClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: - Window setup

    private func setupWindow() {
        let initialSize = NSSize(width: 300, height: 265)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false

        // Restore origin if it's still on a visible screen, otherwise center.
        let defaults = UserDefaults.standard
        var positioned = false
        if defaults.object(forKey: Self.originXKey) != nil,
           defaults.object(forKey: Self.originYKey) != nil {
            let origin = NSPoint(
                x: defaults.double(forKey: Self.originXKey),
                y: defaults.double(forKey: Self.originYKey)
            )
            let proposed = NSRect(origin: origin, size: initialSize)
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(proposed) }
            if onScreen {
                window.setFrameOrigin(origin)
                positioned = true
            }
        }
        if !positioned {
            // Pick the screen the cursor is currently on — that's where the
            // user is actually looking. NSScreen.main is unreliable for an
            // accessory app on multi-monitor setups.
            let cursor = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
                ?? NSScreen.screens.first
                ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let origin = NSPoint(
                    x: visible.midX - initialSize.width / 2,
                    y: visible.midY - initialSize.height / 2
                )
                window.setFrameOrigin(origin)
            } else {
                window.center()
            }
        }

        // Persist origin on move
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidMove(_:)),
            name: NSWindow.didMoveNotification,
            object: window
        )

        // Host the SwiftUI view
        let hostingView = NSHostingView(rootView: BongoView(state: state))
        hostingView.frame = NSRect(origin: .zero, size: initialSize)
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView

        self.window = window
        window.orderFrontRegardless()
        applyPinnedState()
        NSApp.activate(ignoringOtherApps: true)

        // Right-click → context menu (only inside our window)
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            self.showContextMenu(for: event)
            return nil
        }
    }

    @objc private func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let origin = window.frame.origin
        UserDefaults.standard.set(origin.x, forKey: Self.originXKey)
        UserDefaults.standard.set(origin.y, forKey: Self.originYKey)
    }

    private func applyPinnedState() {
        if state.isPinned {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            window.level = .normal
            window.collectionBehavior = [.managed]
        }
    }

    // MARK: - Context menu

    private func showContextMenu(for event: NSEvent) {
        let menu = NSMenu()

        let pinnedItem = NSMenuItem(
            title: "Pinned",
            action: #selector(togglePinned),
            keyEquivalent: ""
        )
        pinnedItem.target = self
        pinnedItem.state = state.isPinned ? .on : .off
        menu.addItem(pinnedItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Bongo Type",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        if let contentView = window.contentView {
            let location = contentView.convert(event.locationInWindow, from: nil)
            menu.popUp(positioning: nil, at: location, in: contentView)
        }
    }

    @objc private func togglePinned() {
        state.isPinned.toggle()
        UserDefaults.standard.set(state.isPinned, forKey: Self.pinnedKey)
        applyPinnedState()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Global key monitor + Accessibility

    private func setupKeyMonitor() {
        if AXIsProcessTrusted() {
            installGlobalMonitor()
            return
        }

        // Trigger the system permission prompt
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts: [String: Any] = [promptKey: true]
        _ = AXIsProcessTrustedWithOptions(opts as CFDictionary)

        // Poll until the user grants permission
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if AXIsProcessTrusted() {
                timer.invalidate()
                self.permissionTimer = nil
                self.installGlobalMonitor()
            }
        }
    }

    private func installGlobalMonitor() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            guard let self else { return }
            // Closure may not be on main; bounce.
            DispatchQueue.main.async {
                self.state.recordTap()
                UserDefaults.standard.set(self.state.tapCount, forKey: Self.tapCountKey)
            }
        }
    }
}

// MARK: - Entry point

@main
struct BongoTypeApp {
    static func main() {
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}
