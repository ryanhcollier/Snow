import AppKit
import CoreGraphics
import Foundation
import QuartzCore

// MARK: - Clock Mode

enum ClockMode: Equatable {
    case realTime
    case timelapse(speedMultiplier: Double) // e.g. 2880x = 24h in 30s
    case fixed(progress: Double)            // 0.0 (00:00) .. 1.0 (23:59:59)
}

// MARK: - Shared Simulation State

final class SnowClockState {
    static let shared = SnowClockState()

    var mode: ClockMode = .realTime {
        didSet {
            if case .fixed(let p) = mode {
                simulatedProgress = max(0.0, min(1.0, p))
            } else if case .realTime = mode {
                simulatedProgress = Self.currentRealDayProgress()
            }
            onModeOrJumpChanged?()
        }
    }

    var isEnabled: Bool = true
    var isPaused: Bool = false
    var simulatedProgress: Double = SnowClockState.currentRealDayProgress()
    var onModeOrJumpChanged: (() -> Void)?
    private var lastAdvanceTime: CFTimeInterval = CACurrentMediaTime()

    static func currentRealDayProgress() -> Double {
        let now = Date()
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: now)
        let elapsed = now.timeIntervalSince(startOfDay)
        // 00:00:00 -> 0.0, 23:59:59 -> 1.0
        return max(0.0, min(1.0, elapsed / 86399.0))
    }

    func advance(now: CFTimeInterval) -> Double {
        let dt = min(0.1, max(0.0, now - lastAdvanceTime))
        lastAdvanceTime = now

        switch mode {
        case .realTime:
            simulatedProgress = Self.currentRealDayProgress()
            return simulatedProgress
        case .timelapse(let speed):
            let next = simulatedProgress + (dt * speed) / 86400.0
            simulatedProgress = next >= 1.0 ? next.truncatingRemainder(dividingBy: 1.0) : next
            return simulatedProgress
        case .fixed(let progress):
            simulatedProgress = max(0.0, min(1.0, progress))
            return simulatedProgress
        }
    }

    func formattedTimeString() -> String {
        let totalSeconds = Int((simulatedProgress * 86399.0).rounded())
        let hours24 = (totalSeconds / 3600) % 24
        let minutes = (totalSeconds % 3600) / 60
        let period = hours24 >= 12 ? "PM" : "AM"
        let hours12 = hours24 % 12 == 0 ? 12 : hours24 % 12
        return String(format: "%d:%02d %@", hours12, minutes, period)
    }

    func formattedPercentString() -> String {
        return String(format: "%.1f%%", simulatedProgress * 100.0)
    }
}

// MARK: - Snowflake Particle

struct Snowflake {
    var x: CGFloat
    var y: CGFloat
    var radius: CGFloat
    var speedY: CGFloat
    var driftAmp: CGFloat
    var driftFreq: CGFloat
    var phase: CGFloat
    var alpha: CGFloat
    var settledFlash: CGFloat = 0.0
}

// MARK: - Snow Wallpaper View

final class SnowWallpaperView: NSView {
    private var flakes: [Snowflake] = []
    private var heights: [CGFloat] = []
    private let colWidth: CGFloat = 2.0
    private var numCols: Int = 0

    private var timer: Timer?
    private var lastTickTime: CFTimeInterval = CACurrentMediaTime()
    private var lastDayProgress: Double = -1.0
    private var midnightFadeAlpha: CGFloat = 1.0
    private var isResettingMidnight: Bool = false

    // Snowfall density tuned to match the minimalist black-sky snow aesthetic
    private let flakesPer100kPx: CGFloat = 9.5
    private let maxSlopePerCol: CGFloat = 1.15 // Angle of repose for smooth organic snowdrifts

    override var isOpaque: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        setupSimulation(seedToCurrentTime: true)
        if SnowClockState.shared.isEnabled {
            startAnimation()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAnimation()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width > 0 && newSize.height > 0 {
            setupSimulation(seedToCurrentTime: true)
        }
    }

    func resyncToClock() {
        isResettingMidnight = false
        midnightFadeAlpha = 1.0
        let progress = SnowClockState.shared.simulatedProgress
        seedSnowpack(for: progress)
        lastDayProgress = progress
        needsDisplay = true
    }

    private func setupSimulation(seedToCurrentTime: Bool) {
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)
        numCols = max(2, Int(ceil(w / colWidth)) + 1)
        heights = Array(repeating: 0, count: numCols)

        let area = w * h
        let targetFlakeCount = max(80, min(420, Int((area / 100_000.0) * flakesPer100kPx)))
        flakes = (0..<targetFlakeCount).map { _ in
            makeFlake(randomY: true, width: w, height: h)
        }

        if seedToCurrentTime {
            let progress = SnowClockState.shared.simulatedProgress
            seedSnowpack(for: progress)
            lastDayProgress = progress
        }
    }

    private func makeFlake(randomY: Bool, width: CGFloat, height: CGFloat) -> Snowflake {
        let depth = CGFloat.random(in: 0.0...1.0)
        // Smaller flakes are slightly dimmer and fall slower for natural depth
        let radius = 0.75 + depth * 1.45
        let speedY = 20.0 + depth * 36.0
        let alpha = 0.25 + depth * 0.72
        let yPos = randomY ? CGFloat.random(in: 0...height) : height + CGFloat.random(in: 4...40)

        return Snowflake(
            x: CGFloat.random(in: 0...width),
            y: yPos,
            radius: radius,
            speedY: speedY,
            driftAmp: CGFloat.random(in: 4.0...16.0),
            driftFreq: CGFloat.random(in: 0.35...1.15),
            phase: CGFloat.random(in: 0...(2.0 * .pi)),
            alpha: alpha
        )
    }

    /// Initializes the snow heightfield for a given day progress (0.0 .. 1.0)
    /// with gentle organic snowdrift undulations that flatten cleanly at 0% and 100%.
    private func seedSnowpack(for progress: Double) {
        guard numCols > 0 else { return }
        let h = bounds.height
        let p = CGFloat(max(0.0, min(1.0, progress)))
        let baseHeight = p * h

        // Taper drift amplitude to 0 at midnight (empty) and 11:59 PM (completely full)
        let edgeEnvelope = sin(p * .pi)
        let driftAmp = min(14.0, h * 0.018) * edgeEnvelope

        let phase1 = CGFloat.random(in: 0...(2.0 * .pi))
        let phase2 = CGFloat.random(in: 0...(2.0 * .pi))

        for i in 0..<numCols {
            let t = CGFloat(i) / CGFloat(max(1, numCols - 1))
            let wave = sin(t * .pi * 3.0 + phase1) * 0.65
                     + sin(t * .pi * 7.0 + phase2) * 0.35
            let colH = max(0.0, min(h, baseHeight + wave * driftAmp))
            heights[i] = colH
        }
    }

    func startAnimation() {
        stopAnimation()
        lastTickTime = CACurrentMediaTime()
        // 30 FPS is silky smooth for gentle snowfall while keeping CPU usage very low
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopAnimation() {
        timer?.invalidate()
        timer = nil
    }

    private func averageSnowHeight() -> CGFloat {
        guard !heights.isEmpty else { return 0 }
        var sum: CGFloat = 0
        for v in heights { sum += v }
        return sum / CGFloat(heights.count)
    }

    private func heightAt(x: CGFloat) -> CGFloat {
        guard numCols > 0 else { return 0 }
        let idx = max(0, min(numCols - 1, Int(x / colWidth)))
        return heights[idx]
    }

    /// Deposits a single snowflake onto the snowpack and relaxes nearby columns
    /// so stacked snow forms organic, natural drifts.
    private func depositFlake(at x: CGFloat, volume: CGFloat) {
        guard numCols > 1, volume > 0 else { return }
        let h = bounds.height
        let center = max(0, min(numCols - 1, Int(x / colWidth)))

        // Soft Gaussian-like footprint across 5 columns so each flake visibly stacks
        let weights: [(Int, CGFloat)] = [
            (-2, 0.08), (-1, 0.22), (0, 0.40), (1, 0.22), (2, 0.08)
        ]
        for (offset, weight) in weights {
            let idx = center + offset
            if idx >= 0 && idx < numCols {
                heights[idx] = min(h, heights[idx] + volume * weight)
            }
        }

        // Local angle-of-repose relaxation around the impact site
        let leftBound = max(0, center - 10)
        let rightBound = min(numCols - 2, center + 10)
        for _ in 0..<2 {
            for i in leftBound...rightBound {
                let diff = heights[i] - heights[i + 1]
                if diff > maxSlopePerCol {
                    let shift = (diff - maxSlopePerCol) * 0.45
                    heights[i] -= shift
                    heights[i + 1] = min(h, heights[i + 1] + shift)
                } else if diff < -maxSlopePerCol {
                    let shift = (-diff - maxSlopePerCol) * 0.45
                    heights[i + 1] -= shift
                    heights[i] = min(h, heights[i] + shift)
                }
            }
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0.001, now - lastTickTime))
        lastTickTime = now

        guard !SnowClockState.shared.isPaused else { return }

        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0, numCols > 1 else { return }

        let dayProgress = SnowClockState.shared.advance(now: now)

        // Detect midnight rollover (23:59 -> 00:00) for a smooth clear transition
        if lastDayProgress > 0.92 && dayProgress < 0.08 {
            isResettingMidnight = true
        }
        lastDayProgress = dayProgress

        if isResettingMidnight {
            midnightFadeAlpha -= CGFloat(dt * 0.7)
            if midnightFadeAlpha <= 0.0 {
                for i in 0..<numCols { heights[i] = 0 }
                midnightFadeAlpha = 1.0
                isResettingMidnight = false
            }
        }

        let targetAvg = CGFloat(dayProgress) * h
        let currentAvg = averageSnowHeight()
        let error = targetAvg - currentAvg

        // Calculate calibrated per-flake deposit volume so stacking naturally tracks the 24h clock.
        // Expected landings per second ~ count * avgSpeed / remainingFallDistance
        let avgFallDistance = max(40.0, h - currentAvg)
        let expectedLandingsPerSec = max(1.0, CGFloat(flakes.count) * 38.0 / avgFallDistance)

        let speedFactor: CGFloat
        switch SnowClockState.shared.mode {
        case .realTime:
            speedFactor = 1.0
        case .timelapse(let mult):
            speedFactor = CGFloat(mult)
        case .fixed:
            speedFactor = 0.0
        }

        // Base column-height sum needed per second across all columns
        let baseTotalHeightPerSec = (h * CGFloat(numCols) / 86400.0) * speedFactor
        // Proportional feedback keeps flake-by-flake accumulation locked to the clock
        let correctionHeightPerSec = error * CGFloat(numCols) * 0.35
        let desiredTotalPerSec = max(0.0, baseTotalHeightPerSec + correctionHeightPerSec)

        // In timelapse mode, speed up flakes slightly so they visibly pile up rapidly
        let fallBoost: CGFloat = speedFactor > 10.0 ? 2.6 : 1.0
        let depositVolume = desiredTotalPerSec / (expectedLandingsPerSec * fallBoost)

        // If user jumped backwards in time, gently settle downward
        if error < -4.0 && !isResettingMidnight {
            let decay = min(abs(error), CGFloat(dt) * h * 0.8)
            for i in 0..<numCols {
                heights[i] = max(0.0, heights[i] - decay)
            }
        }

        // Update all snowflakes
        let timeSec = CGFloat(now)
        for i in 0..<flakes.count {
            var f = flakes[i]
            f.y -= f.speedY * fallBoost * CGFloat(dt)
            f.x += sin(timeSec * f.driftFreq + f.phase) * f.driftAmp * CGFloat(dt)

            // Wrap horizontally
            if f.x < -5 { f.x = w + 5 }
            else if f.x > w + 5 { f.x = -5 }

            let surfaceY = isResettingMidnight ? 0.0 : heightAt(x: f.x)
            if f.y <= surfaceY {
                if !isResettingMidnight && depositVolume > 0 {
                    // Scale deposit slightly by flake size so bigger flakes add more snow
                    let sizeScale = max(0.5, min(1.8, f.radius / 1.3))
                    depositFlake(at: f.x, volume: depositVolume * sizeScale)
                }
                // Respawn flake above the top of the screen
                f = makeFlake(randomY: false, width: w, height: h)
            }

            flakes[i] = f
        }

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height

        // 1. Pure pitch-black sky (matching the screenshot)
        ctx.setFillColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0))
        ctx.fill(bounds)

        // 2. Falling snowflakes (crisp tiny white dots with subtle depth alpha)
        for f in flakes {
            // Skip flakes occluded by the snowpack
            if !isResettingMidnight && f.y < heightAt(x: f.x) - 1.0 { continue }

            ctx.setFillColor(CGColor(red: 0.94, green: 0.97, blue: 1.0, alpha: f.alpha))
            let rect = CGRect(
                x: f.x - f.radius,
                y: f.y - f.radius,
                width: f.radius * 2.0,
                height: f.radius * 2.0
            )
            ctx.fillEllipse(in: rect)
        }

        // 3. Accumulated snow bed (cool luminous white / pale ice-blue matching the screenshot)
        guard numCols > 1 else { return }
        let maxH = heights.max() ?? 0
        guard maxH > 0.2 else { return }

        ctx.saveGState()
        ctx.setAlpha(midnightFadeAlpha)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: heights[0]))

        // Smooth quadratic curve through column midpoints
        for i in 0..<(numCols - 1) {
            let x0 = CGFloat(i) * colWidth
            let y0 = heights[i]
            let x1 = CGFloat(i + 1) * colWidth
            let y1 = heights[i + 1]
            let midX = (x0 + x1) * 0.5
            let midY = (y0 + y1) * 0.5
            path.addQuadCurve(to: CGPoint(x: midX, y: midY), control: CGPoint(x: x0, y: y0))
        }

        let lastX = min(w, CGFloat(numCols - 1) * colWidth)
        path.addLine(to: CGPoint(x: w, y: heights[numCols - 1]))
        path.addLine(to: CGPoint(x: w, y: 0))
        path.closeSubpath()

        // Clip and fill with subtle cool-white vertical gradient
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors: [CGColor] = [
            CGColor(red: 0.97, green: 0.99, blue: 1.00, alpha: 1.0), // Crisp luminous white crest
            CGColor(red: 0.91, green: 0.95, blue: 1.00, alpha: 1.0), // Soft pale ice-blue mid
            CGColor(red: 0.85, green: 0.91, blue: 0.98, alpha: 1.0)  // Subtle cool depth at base
        ]
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: colors as CFArray,
            locations: [0.0, 0.35, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: min(h, maxH)),
                end: CGPoint(x: 0, y: 0),
                options: []
            )
        }
        ctx.restoreGState()

        // Crisp subtle top highlight along the snow horizon
        let crestPath = CGMutablePath()
        crestPath.move(to: CGPoint(x: 0, y: heights[0]))
        for i in 0..<(numCols - 1) {
            let x0 = CGFloat(i) * colWidth
            let y0 = heights[i]
            let x1 = CGFloat(i + 1) * colWidth
            let y1 = heights[i + 1]
            crestPath.addQuadCurve(
                to: CGPoint(x: (x0 + x1) * 0.5, y: (y0 + y1) * 0.5),
                control: CGPoint(x: x0, y: y0)
            )
        }
        crestPath.addLine(to: CGPoint(x: lastX, y: heights[numCols - 1]))
        ctx.addPath(crestPath)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.65))
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        ctx.restoreGState()
    }
}

// MARK: - LaunchAgent Helper (Launch at Login)

enum LaunchAgentManager {
    static let label = "com.snowclock.wallpaper"

    static var plistURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return dir.appendingPathComponent("\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enable: Bool) {
        let fm = FileManager.default
        if enable {
            let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            do {
                try fm.createDirectory(
                    at: plistURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try PropertyListSerialization.data(
                    fromPropertyList: plist,
                    format: .xml,
                    options: 0
                )
                try data.write(to: plistURL)
            } catch {
                NSLog("SnowClock: Failed to enable Launch at Login: \(error)")
            }
        } else {
            try? fm.removeItem(at: plistURL)
        }
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [NSWindow] = []
    private var snowViews: [SnowWallpaperView] = []
    private var statusItem: NSStatusItem!

    private var statusHeaderItem: NSMenuItem!
    private var toggleWallpaperItem: NSMenuItem!
    private var liveModeItem: NSMenuItem!
    private var timelapseItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupWallpaperWindows()
        setupMenuBar()

        SnowClockState.shared.onModeOrJumpChanged = { [weak self] in
            self?.snowViews.forEach { $0.resyncToClock() }
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    private func setupWallpaperWindows() {
        snowViews.forEach { $0.stopAnimation() }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        snowViews.removeAll()

        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        let enabled = SnowClockState.shared.isEnabled

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.setFrame(screen.frame, display: true)
            window.level = desktopLevel
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false

            let view = SnowWallpaperView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            if enabled {
                window.orderBack(nil)
            } else {
                window.orderOut(nil)
            }

            windows.append(window)
            snowViews.append(view)
        }
    }

    private func updateStatusIconAppearance() {
        guard let button = statusItem?.button else { return }
        button.appearsDisabled = !SnowClockState.shared.isEnabled
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if #available(macOS 11.0, *),
               let img = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snow Clock") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "❄"
            }
        }
        updateStatusIconAppearance()

        let menu = NSMenu()
        menu.delegate = self

        statusHeaderItem = NSMenuItem(title: "Snow Clock", action: nil, keyEquivalent: "")
        statusHeaderItem.isEnabled = false
        menu.addItem(statusHeaderItem)

        toggleWallpaperItem = NSMenuItem(title: "Turn Off Wallpaper", action: #selector(toggleWallpaper), keyEquivalent: "t")
        toggleWallpaperItem.target = self
        menu.addItem(toggleWallpaperItem)

        menu.addItem(.separator())

        liveModeItem = NSMenuItem(title: "Live Time of Day (24h)", action: #selector(selectLiveMode), keyEquivalent: "")
        liveModeItem.target = self
        menu.addItem(liveModeItem)

        timelapseItem = NSMenuItem(title: "Preview: 24h Timelapse (30s)", action: #selector(selectTimelapse), keyEquivalent: "")
        timelapseItem.target = self
        menu.addItem(timelapseItem)

        let jumpMenu = NSMenu()
        let presets: [(String, Double)] = [
            ("Midnight — 12:00 AM (0%)", 0.0),
            ("Morning — 6:00 AM (25%)", 0.25),
            ("Noon — 12:00 PM (50%)", 0.50),
            ("Evening — 6:00 PM (75%)", 0.75),
            ("Almost Full — 11:45 PM (99%)", 0.99)
        ]
        for (title, progress) in presets {
            let item = NSMenuItem(title: title, action: #selector(jumpToPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = progress
            jumpMenu.addItem(item)
        }
        let jumpParent = NSMenuItem(title: "Jump to Time…", action: nil, keyEquivalent: "")
        jumpParent.submenu = jumpMenu
        menu.addItem(jumpParent)

        menu.addItem(.separator())

        pauseItem = NSMenuItem(title: "Pause Snowfall", action: #selector(togglePause), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)

        launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Snow Clock", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let state = SnowClockState.shared
        if case .realTime = state.mode {
            state.simulatedProgress = SnowClockState.currentRealDayProgress()
        }

        if state.isEnabled {
            statusHeaderItem.title = "Snow: \(state.formattedPercentString()) full  •  \(state.formattedTimeString())"
            toggleWallpaperItem.title = "Turn Off Wallpaper"
        } else {
            statusHeaderItem.title = "Wallpaper Off  •  \(state.formattedTimeString())"
            toggleWallpaperItem.title = "Turn On Wallpaper"
        }

        if case .realTime = state.mode {
            liveModeItem.state = .on
            timelapseItem.state = .off
        } else if case .timelapse = state.mode {
            liveModeItem.state = .off
            timelapseItem.state = .on
        } else {
            liveModeItem.state = .off
            timelapseItem.state = .off
        }

        pauseItem.title = state.isPaused ? "Resume Snowfall" : "Pause Snowfall"
        pauseItem.isEnabled = state.isEnabled
        launchAtLoginItem.state = LaunchAgentManager.isEnabled ? .on : .off
    }

    @objc private func toggleWallpaper() {
        let state = SnowClockState.shared
        state.isEnabled.toggle()
        updateStatusIconAppearance()

        if state.isEnabled {
            if case .realTime = state.mode {
                state.simulatedProgress = SnowClockState.currentRealDayProgress()
            }
            for (window, view) in zip(windows, snowViews) {
                view.resyncToClock()
                window.orderBack(nil)
                view.startAnimation()
            }
        } else {
            for (window, view) in zip(windows, snowViews) {
                view.stopAnimation()
                window.orderOut(nil)
            }
        }
    }

    @objc private func screensDidChange() {
        setupWallpaperWindows()
    }

    @objc private func systemDidWake() {
        if case .realTime = SnowClockState.shared.mode {
            SnowClockState.shared.simulatedProgress = SnowClockState.currentRealDayProgress()
            if SnowClockState.shared.isEnabled {
                snowViews.forEach { $0.resyncToClock() }
            }
        }
    }

    @objc private func selectLiveMode() {
        SnowClockState.shared.mode = .realTime
        if !SnowClockState.shared.isEnabled { toggleWallpaper() }
    }

    @objc private func selectTimelapse() {
        // 2880x real time = full 24-hour snow cycle in 30 seconds
        SnowClockState.shared.mode = .timelapse(speedMultiplier: 2880.0)
        if !SnowClockState.shared.isEnabled { toggleWallpaper() }
    }

    @objc private func jumpToPreset(_ sender: NSMenuItem) {
        guard let progress = sender.representedObject as? Double else { return }
        SnowClockState.shared.mode = .fixed(progress: progress)
        if !SnowClockState.shared.isEnabled { toggleWallpaper() }
    }

    @objc private func togglePause() {
        SnowClockState.shared.isPaused.toggle()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAgentManager.setEnabled(!LaunchAgentManager.isEnabled)
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // Menu bar only, no Dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
