import AppKit
import Darwin

/// Manages the native macOS menu bar icon (`NSStatusItem`), popover lifecycle, single-instance lock,
/// LaunchAgent installation, and headless `--shot` rendering for visual QA.
final class MonitorAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let popoverVC = MonitorPopoverController()
    private let telemetry = TelemetryEngine()
    private let clipboard = ClipboardRecorder()

    private var activeMetric: ResourceMetric = .cpu
    private var pollTimer: Timer?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var lastJunkScan: Date = .distantPast
    private var currentJunk: [JunkCategory] = MonitorActions.defaultJunkCategories()

    static var pidFilePath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/Blood Finder/monitor.pid"
    }

    static var launchAgentLabel: String { "dev.blood.finder.monitor" }

    static var launchAgentPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/LaunchAgents/\(launchAgentLabel).plist"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        writePIDFile()

        // Configure status bar item with native live dithered 3-bar icon + compact metric value
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Blood Finder — Monitor CPU / RAM / GPU"
        }

        // Configure popover
        popover.contentViewController = popoverVC
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        // Wire callbacks
        popoverVC.onPreferredSizeChanged = { [weak self] size in
            guard let self = self else { return }
            self.popover.contentSize = size
        }
        popoverVC.onMetricChanged = { [weak self] m in
            guard let self = self else { return }
            self.activeMetric = m
            self.refreshTelemetry()
        }
        popoverVC.onQuitApp = { [weak self] entry, force in
            guard let self = self else { return }
            MonitorActions.quitApp(entry, force: force) { [weak self] fb in
                self?.popoverVC.showToast(fb)
                self?.refreshTelemetry()
            }
        }
        popoverVC.onOptimizeRAM = { [weak self] in
            guard let self = self else { return }
            MonitorActions.optimizeRAM(
                telemetry: self.telemetry,
                beforePrompt: { [weak self] in
                    // Close popover cleanly so the one-time native auth dialog sits front-and-center
                    self?.closePopover()
                },
                completion: { [weak self] fb in
                    guard let self = self else { return }
                    self.popoverVC.setOptimizingRAM(false)
                    self.popoverVC.setPurgeAuthorized(MonitorActions.isPurgeAuthorizedWithoutPassword())
                    if !self.popover.isShown {
                        self.openPopover()
                    }
                    self.popoverVC.showToast(fb)
                    self.refreshTelemetry()
                }
            )
        }
        popoverVC.onCleanJunk = { [weak self] cats in
            guard let self = self else { return }
            MonitorActions.cleanSelectedJunk(cats) { [weak self] updated, fb in
                self?.currentJunk = updated
                self?.popoverVC.setCleaningJunk(false)
                self?.popoverVC.updateJunkCategories(updated)
                self?.popoverVC.showToast(fb)
            }
        }
        popoverVC.onRescanJunk = { [weak self] in
            self?.triggerJunkScan(force: true)
        }
        popoverVC.onOpenMainApp = { [weak self] in
            self?.closePopover()
            MonitorActions.openMainApp()
        }
        popoverVC.onExitMonitor = {
            NSApp.terminate(nil)
        }

        // Warm up telemetry deltas cleanly before first display
        _ = telemetry.sample()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshTelemetry()
        }
        popoverVC.updateJunkCategories(currentJunk)
        triggerJunkScan(force: true)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let auth = MonitorActions.isPurgeAuthorizedWithoutPassword()
            DispatchQueue.main.async {
                self?.popoverVC.setPurgeAuthorized(auth)
            }
        }

        schedulePolling(fast: false)
        clipboard.start()

        // Listen for SIGTERM to exit cleanly (status 0 so LaunchAgent KeepAlive.SuccessfulExit=false stays stopped)
        signal(SIGTERM) { _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        clipboard.stop()
        removeEventMonitors()
        cleanupPIDFile()
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let button = statusItem.button else { return }
        popoverVC.applyPalette(.current())
        popover.appearance = popoverVC.view.appearance
        refreshTelemetry(opening: true)
        triggerJunkScan(force: false)
        popoverVC.relayoutPopoverSize()
        popover.contentSize = popoverVC.preferredContentSize

        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        schedulePolling(fast: true)
        installEventMonitors()
    }

    private func closePopover() {
        popover.performClose(nil)
        schedulePolling(fast: false)
        removeEventMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        schedulePolling(fast: false)
        removeEventMonitors()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.popover.isShown == true {
                self?.closePopover()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            if ev.keyCode == 53, self?.popover.isShown == true { // Escape
                self?.closePopover()
                return nil
            }
            return ev
        }
    }

    private func removeEventMonitors() {
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }

    private func schedulePolling(fast: Bool) {
        pollTimer?.invalidate()
        let interval: TimeInterval = fast ? 1.4 : 2.8
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshTelemetry()
        }
        t.tolerance = 0.25
        pollTimer = t
    }

    private func refreshTelemetry(opening: Bool = false) {
        let snap = telemetry.sample()
        if let button = statusItem.button {
            button.image = MenuBarIconRenderer.render(
                cpu: snap.cpuPercent,
                ram: snap.ramPercent,
                gpu: snap.gpuPercent,
                activeMetric: activeMetric
            )
            let valText: String
            switch activeMetric {
            case .cpu: valText = " \(formatPercent(snap.cpuPercent))"
            case .ram: valText = " \(formatPercent(snap.ramPercent))"
            case .gpu: valText = " \(formatPercent(snap.gpuPercent))"
            }
            button.title = valText
        }
        if opening || popover.isShown {
            popoverVC.update(snapshot: snap)
        }
    }

    private func triggerJunkScan(force: Bool) {
        if !force && Date().timeIntervalSince(lastJunkScan) < 45 { return }
        lastJunkScan = Date()
        MonitorActions.scanJunkCategories(currentJunk) { [weak self] updated in
            self?.currentJunk = updated
            self?.popoverVC.updateJunkCategories(updated)
        }
    }

    private func writePIDFile() {
        let path = Self.pidFilePath
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? "\(getpid())\n".write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func cleanupPIDFile() {
        let path = Self.pidFilePath
        if let text = try? String(contentsOfFile: path, encoding: .utf8),
           let stored = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           stored == getpid() {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}

// MARK: - Single-Instance, LaunchAgent & CLI Flags (--quit, --install-agent, --shot)

private func runningMonitorPID() -> pid_t? {
    let path = MonitorAppDelegate.pidFilePath
    guard let text = try? String(contentsOfFile: path, encoding: .utf8),
          let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
          pid > 1, pid != getpid() else { return nil }
    guard kill(pid, 0) == 0 else { return nil }
    var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
    guard len > 0 else { return nil }
    let exe = String(cString: pathBuf)
    if exe.hasSuffix("/BloodFinderMonitor") || exe.hasSuffix("/blood-finder-monitor")
        || exe.hasSuffix("/VeloMonitor") || exe.hasSuffix("/velo-monitor") {
        return pid
    }
    return nil
}

/// Installs & starts the background macOS LaunchAgent (`~/Library/LaunchAgents/dev.blood.finder.monitor.plist`)
/// so Blood Finder's menu bar monitor runs invisibly in the background with zero Terminal window and persists across logins.
private func installBackgroundLaunchAgent() {
    let fm = FileManager.default
    let installedBin = "/Applications/Blood Finder.app/Contents/MacOS/BloodFinderMonitor"
    let exePath = fm.isExecutableFile(atPath: installedBin)
        ? installedBin
        : (Bundle.main.executablePath ?? CommandLine.arguments[0])

    let plistPath = MonitorAppDelegate.launchAgentPath
    let agentsDir = (plistPath as NSString).deletingLastPathComponent
    try? fm.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)

    let plistContent = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key>
        <string>\(MonitorAppDelegate.launchAgentLabel)</string>
        <key>ProgramArguments</key>
        <array>
            <string>\(exePath)</string>
        </array>
        <key>RunAtLoad</key>
        <true/>
        <key>KeepAlive</key>
        <dict>
            <key>SuccessfulExit</key>
            <false/>
        </dict>
        <key>ProcessType</key>
        <string>Interactive</string>
        <key>LimitLoadToSessionType</key>
        <string>Aqua</string>
    </dict>
    </plist>
    """
    try? plistContent.write(toFile: plistPath, atomically: true, encoding: .utf8)

    let uid = getuid()
    let domain = "gui/\(uid)"
    let service = "\(domain)/\(MonitorAppDelegate.launchAgentLabel)"

    // Bootout previous registration if any, then bootstrap cleanly
    func runLaunchctl(_ arguments: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = arguments
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
    }

    if let oldPID = runningMonitorPID() {
        kill(oldPID, SIGTERM)
        Thread.sleep(forTimeInterval: 0.15)
    }
    runLaunchctl(["bootout", service])
    runLaunchctl(["bootstrap", domain, plistPath])
    runLaunchctl(["kickstart", "-k", service])
}

/// Offscreen Retina capture for visual QA (`BloodFinderMonitor --shot OUT.png [--theme obsidiana] [--metric cpu|ram|gpu] [--junk]`).
private func renderHeadlessShot(outPath: String, themeName: String?, metricName: String?, expandJunk: Bool) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let telemetry = TelemetryEngine()
    _ = telemetry.sample()
    Thread.sleep(forTimeInterval: 0.18)
    var snap = telemetry.sample()
    for _ in 0..<14 {
        Thread.sleep(forTimeInterval: 0.16)
        snap = telemetry.sample()
    }

    let junk = MonitorActions.scanJunkCategoriesSync(MonitorActions.defaultJunkCategories())

    let palette = MonitorPalette.loadFromBloodFinderPrefs(overrideTheme: themeName)
    let vc = MonitorPopoverController()
    _ = vc.view
    vc.applyPalette(palette)
    if let m = metricName?.lowercased() {
        if m == "ram" { vc.selectMetric(.ram) }
        else if m == "gpu" { vc.selectMetric(.gpu) }
        else { vc.selectMetric(.cpu) }
    }
    vc.updateJunkCategories(junk)
    if expandJunk { vc.setJunkExpandedForCapture(true) }
    vc.update(snapshot: snap)
    vc.relayoutPopoverSize()

    let popSize = vc.preferredContentSize
    let pad: CGFloat = 24
    let barH: CGFloat = 28
    let gap: CGFloat = 8
    let totalW = popSize.width + pad * 2
    let totalH = barH + gap + popSize.height + pad * 2

    let scale: CGFloat = 2.0
    let pxW = Int(totalW * scale)
    let pxH = Int(totalH * scale)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { exit(1) }
    rep.size = NSSize(width: totalW, height: totalH)

    NSGraphicsContext.saveGraphicsState()
    guard let gfx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
    NSGraphicsContext.current = gfx
    let ctx = gfx.cgContext

    let bgGrad = NSGradient(
        starting: palette.isDark ? MonitorPalette.rgb(0x11151E) : MonitorPalette.rgb(0xDDE4F0),
        ending: palette.isDark ? MonitorPalette.rgb(0x090B10) : MonitorPalette.rgb(0xC5D1E4)
    )
    bgGrad?.draw(in: NSRect(x: 0, y: 0, width: totalW, height: totalH), angle: -65)

    // Simulated native macOS menu bar at top
    let barRect = NSRect(x: 0, y: totalH - barH, width: totalW, height: barH)
    (palette.isDark ? NSColor(white: 0.12, alpha: 0.88) : NSColor(white: 0.96, alpha: 0.88)).setFill()
    barRect.fill()
    (palette.isDark ? NSColor(white: 1.0, alpha: 0.10) : NSColor(white: 0.0, alpha: 0.10)).setFill()
    NSRect(x: 0, y: totalH - barH, width: totalW, height: 0.5).fill()

    let activeMetric: ResourceMetric = (metricName?.lowercased() == "ram") ? .ram : ((metricName?.lowercased() == "gpu") ? .gpu : .cpu)
    let barIcon = MenuBarIconRenderer.render(cpu: snap.cpuPercent, ram: snap.ramPercent, gpu: snap.gpuPercent, activeMetric: activeMetric)
    let activeValText = activeMetric == .ram ? formatPercent(snap.ramPercent) : (activeMetric == .gpu ? formatPercent(snap.gpuPercent) : formatPercent(snap.cpuPercent))

    let itemPillW: CGFloat = 76
    let itemPillRect = NSRect(x: totalW - pad - itemPillW - 14, y: totalH - barH + 3, width: itemPillW, height: barH - 6)
    let pillPath = NSBezierPath(roundedRect: itemPillRect, xRadius: 5, yRadius: 5)
    (palette.isDark ? NSColor(white: 1.0, alpha: 0.16) : NSColor(white: 0.0, alpha: 0.10)).setFill()
    pillPath.fill()

    let tintedIcon = NSImage(size: barIcon.size, flipped: false) { r in
        barIcon.draw(in: r)
        (palette.isDark ? NSColor.white : NSColor.black).set()
        r.fill(using: .sourceAtop)
        return true
    }
    tintedIcon.draw(in: NSRect(x: itemPillRect.minX + 7, y: itemPillRect.minY + 2, width: 28, height: 18))
    let barAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
        .foregroundColor: palette.isDark ? NSColor.white : NSColor.black
    ]
    (activeValText as NSString).draw(at: NSPoint(x: itemPillRect.minX + 39, y: itemPillRect.minY + 3.5), withAttributes: barAttrs)

    let popOrigin = NSPoint(x: pad, y: pad)
    let popRect = NSRect(origin: popOrigin, size: popSize)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: NSColor(white: 0, alpha: palette.isDark ? 0.55 : 0.24).cgColor)
    let cardPath = NSBezierPath(roundedRect: popRect, xRadius: 14, yRadius: 14)
    palette.canvas.withAlphaComponent(0.96).setFill()
    cardPath.fill()
    ctx.restoreGState()

    let hostWindow = NSWindow(contentRect: NSRect(origin: .zero, size: popSize), styleMask: [.borderless], backing: .buffered, defer: false)
    hostWindow.isOpaque = false
    hostWindow.backgroundColor = .clear
    hostWindow.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
    vc.view.frame = NSRect(origin: .zero, size: popSize)
    hostWindow.contentView = vc.view
    vc.view.layoutSubtreeIfNeeded()

    if let popRep = vc.view.bitmapImageRepForCachingDisplay(in: vc.view.bounds) {
        vc.view.cacheDisplay(in: vc.view.bounds, to: popRep)
        let popImg = NSImage(size: popSize)
        popImg.addRepresentation(popRep)
        ctx.saveGState()
        cardPath.addClip()
        popImg.draw(in: popRect)
        ctx.restoreGState()
    }

    (palette.isDark ? NSColor(white: 1.0, alpha: 0.16) : NSColor(white: 0.0, alpha: 0.14)).setStroke()
    cardPath.lineWidth = 1.0
    cardPath.stroke()

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try! png.write(to: URL(fileURLWithPath: outPath))
    exit(0)
}

// MARK: - Main Entry Point

let args = CommandLine.arguments

if args.contains("--quit") {
    if let pid = runningMonitorPID() {
        kill(pid, SIGTERM)
    }
    exit(0)
}

if args.contains("--install-agent") {
    installBackgroundLaunchAgent()
    exit(0)
}

if let shotIdx = args.firstIndex(of: "--shot"), shotIdx + 1 < args.count {
    let outPath = args[shotIdx + 1]
    var themeName: String? = nil
    var metricName: String? = nil
    if let ti = args.firstIndex(of: "--theme"), ti + 1 < args.count { themeName = args[ti + 1] }
    if let mi = args.firstIndex(of: "--metric"), mi + 1 < args.count { metricName = args[mi + 1] }
    let expandJunk = args.contains("--junk")
    renderHeadlessShot(outPath: outPath, themeName: themeName, metricName: metricName, expandJunk: expandJunk)
}

// Enforce single instance unless --replace is passed
if let existing = runningMonitorPID() {
    if args.contains("--replace") {
        kill(existing, SIGTERM)
        Thread.sleep(forTimeInterval: 0.15)
    } else {
        exit(0)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MonitorAppDelegate()
app.delegate = delegate
app.run()
