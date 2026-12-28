import AppKit

/// Compact pill button with hover, press, and optional dark-mode top hairline highlight.
final class PillButton: NSView {
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    var fillColor: NSColor = .clear { didSet { needsDisplay = true } }
    var hoverColor: NSColor = NSColor(white: 1.0, alpha: 0.08)
    var borderColor: NSColor = .clear { didSet { needsDisplay = true } }
    var topHighlightColor: NSColor = .clear { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 8.0
    var isEnabled: Bool = true { didSet { alphaValue = isEnabled ? 1.0 : 0.45; needsDisplay = true } }

    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isEnabled { isHovered = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard isEnabled, wasPressed else { return }
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onClick?(event.modifierFlags)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let insetRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: insetRect, xRadius: cornerRadius, yRadius: cornerRadius)
        if isPressed {
            hoverColor.blended(withFraction: 0.30, of: .black)?.setFill() ?? hoverColor.setFill()
        } else if isHovered {
            hoverColor.setFill()
        } else {
            fillColor.setFill()
        }
        path.fill()

        if borderColor.alphaComponent > 0.001 {
            borderColor.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }

        if topHighlightColor.alphaComponent > 0.001 {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            topHighlightColor.setFill()
            NSRect(x: insetRect.minX, y: insetRect.maxY - 1.0, width: insetRect.width, height: 1.0).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

/// Interactive mini metric card (CPU / RAM / GPU) with a compact Bayer-dithered sparkline.
final class MetricCardView: NSView {
    let metric: ResourceMetric
    var onSelect: ((ResourceMetric) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "0%")
    private let graph = DitherGraphView()
    private var isSelected = false
    private var isHovered = false
    private var palette = MonitorPalette(kind: .oscuro, glass: true)
    private var tracking: NSTrackingArea?

    init(metric: ResourceMetric) {
        self.metric = metric
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        titleLabel.stringValue = metric.label
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        graph.cellSize = 2.0
        graph.showGrid = false
        graph.clipCornerRadius = 4.0
        graph.autoScaleFloor = (metric == .ram) ? 100.0 : 25.0
        graph.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(valueLabel)
        addSubview(graph)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 60),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),

            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            valueLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),

            graph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            graph.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            graph.topAnchor.constraint(equalTo: valueLabel.bottomAnchor, constant: 4),
            graph.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    func update(valueText: String, history: [Double], selected: Bool, palette: MonitorPalette) {
        self.palette = palette
        self.isSelected = selected
        let tint = palette.color(for: metric)
        titleLabel.textColor = selected ? tint : palette.text3
        valueLabel.stringValue = valueText
        valueLabel.textColor = selected ? palette.text : palette.text2
        graph.tintColor = tint
        graph.trackColor = palette.track
        graph.values = history
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onSelect?(metric)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        let tint = palette.color(for: metric)

        if isSelected {
            // Calm elevated surface step + restrained tint wash + crisp hairline
            palette.elevated.setFill()
            path.fill()
            tint.withAlphaComponent(palette.isDark ? 0.08 : 0.06).setFill()
            path.fill()
            if palette.isDark {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                NSColor(white: 1.0, alpha: 0.08).setFill()
                NSRect(x: rect.minX, y: rect.maxY - 1.0, width: rect.width, height: 1.0).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            tint.withAlphaComponent(palette.isDark ? 0.55 : 0.45).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        } else {
            (isHovered ? palette.elevated : palette.surface).setFill()
            path.fill()
            palette.border.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
    }
}

/// One row in the Top Consumers list, with native app icon, Bayer dither bar, metric value, and direct Quit button.
final class AppRowView: NSView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let procBadge = NSTextField(labelWithString: "")
    private let barView = DitherBarView()
    private let metricLabel = NSTextField(labelWithString: "")
    private let quitBtn = PillButton()
    private let quitGlyph = NSImageView()
    private let lockGlyph = NSImageView()

    private var isHovered = false
    private var palette = MonitorPalette(kind: .oscuro, glass: true)
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 12.0, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        procBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .regular)
        procBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        procBadge.translatesAutoresizingMaskIntoConstraints = false

        barView.translatesAutoresizingMaskIntoConstraints = false

        metricLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        metricLabel.alignment = .right
        metricLabel.translatesAutoresizingMaskIntoConstraints = false

        quitBtn.cornerRadius = 6.0
        quitBtn.translatesAutoresizingMaskIntoConstraints = false

        quitGlyph.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Cerrar app")
        quitGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium)
        quitGlyph.translatesAutoresizingMaskIntoConstraints = false
        quitBtn.addSubview(quitGlyph)

        lockGlyph.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Sistema")
        lockGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .regular)
        lockGlyph.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(procBadge)
        addSubview(barView)
        addSubview(metricLabel)
        addSubview(quitBtn)
        addSubview(lockGlyph)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            procBadge.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 4),
            procBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            procBadge.trailingAnchor.constraint(lessThanOrEqualTo: barView.leadingAnchor, constant: -8),

            barView.trailingAnchor.constraint(equalTo: metricLabel.leadingAnchor, constant: -8),
            barView.centerYAnchor.constraint(equalTo: centerYAnchor),
            barView.widthAnchor.constraint(equalToConstant: 56),
            barView.heightAnchor.constraint(equalToConstant: 8),

            metricLabel.trailingAnchor.constraint(equalTo: quitBtn.leadingAnchor, constant: -6),
            metricLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            metricLabel.widthAnchor.constraint(equalToConstant: 52),

            quitBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            quitBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            quitBtn.widthAnchor.constraint(equalToConstant: 24),
            quitBtn.heightAnchor.constraint(equalToConstant: 24),

            quitGlyph.centerXAnchor.constraint(equalTo: quitBtn.centerXAnchor),
            quitGlyph.centerYAnchor.constraint(equalTo: quitBtn.centerYAnchor),

            lockGlyph.centerXAnchor.constraint(equalTo: quitBtn.centerXAnchor),
            lockGlyph.centerYAnchor.constraint(equalTo: quitBtn.centerYAnchor)
        ])
    }

    func configure(
        entry: AppUsageEntry,
        metric: ResourceMetric,
        fraction: Double,
        palette: MonitorPalette,
        onQuit: @escaping (AppUsageEntry, Bool) -> Void
    ) {
        self.palette = palette
        iconView.image = entry.icon
        iconView.contentTintColor = entry.icon.isTemplate ? palette.text3 : nil

        nameLabel.stringValue = entry.name
        nameLabel.textColor = palette.text

        if entry.pids.count > 1 {
            procBadge.stringValue = "×\(entry.pids.count)"
            procBadge.textColor = palette.text3
            procBadge.isHidden = false
        } else {
            procBadge.isHidden = true
        }

        let tint = palette.color(for: metric)
        barView.tintColor = tint
        barView.trackColor = palette.track
        barView.fraction = fraction

        switch metric {
        case .cpu:
            metricLabel.stringValue = formatPercent(entry.cpuPercent)
        case .ram:
            metricLabel.stringValue = formatBytesBinary(entry.ramBytes)
        case .gpu:
            metricLabel.stringValue = formatPercent(entry.gpuPercent)
        }
        metricLabel.textColor = palette.text2

        if entry.canQuit {
            quitBtn.isHidden = false
            lockGlyph.isHidden = true
            quitBtn.fillColor = .clear
            quitBtn.hoverColor = palette.danger.withAlphaComponent(palette.isDark ? 0.22 : 0.14)
            quitGlyph.contentTintColor = isHovered ? palette.danger : palette.text3
            quitBtn.toolTip = "Cerrar \(entry.name) (⌥ + clic para forzar)"
            quitBtn.onClick = { mods in
                onQuit(entry, mods.contains(.option))
            }
        } else {
            quitBtn.isHidden = true
            lockGlyph.isHidden = false
            lockGlyph.contentTintColor = palette.text3.withAlphaComponent(0.45)
            lockGlyph.toolTip = "Proceso protegido de macOS"
        }

        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        quitGlyph.contentTintColor = palette.danger
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        quitGlyph.contentTintColor = palette.text3
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            // Nested radius: appsCard (10) - inset (4) = 6
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 6, yRadius: 6)
            palette.hover.setFill()
            path.fill()
        }
    }
}

/// Complete compact native popover view controller for Blood Finder's menu bar monitor.
final class MonitorPopoverController: NSViewController {
    var onMetricChanged: ((ResourceMetric) -> Void)?
    var onQuitApp: ((AppUsageEntry, Bool) -> Void)?
    var onOptimizeRAM: (() -> Void)?
    var onCleanJunk: (([JunkCategory]) -> Void)?
    var onRescanJunk: (() -> Void)?
    var onOpenMainApp: (() -> Void)?
    var onExitMonitor: (() -> Void)?
    var onPreferredSizeChanged: ((NSSize) -> Void)?

    private static let popoverWidth: CGFloat = 360

    private var palette = MonitorPalette(kind: .oscuro, glass: true)
    private var selectedMetric: ResourceMetric = .cpu
    private var latestSnapshot: SystemSnapshot?
    private var junkCategories: [JunkCategory] = []
    private var junkExpanded: Bool = false
    private var confirmCleanArmed: Bool = false
    private var isOptimizingRAM: Bool = false
    private var isCleaningJunk: Bool = false
    private var purgeAuthorized: Bool = false

    // Root & material layers
    private let bgEffect: NSView = {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 0
            return glass
        }
        let blur = NSVisualEffectView()
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.material = .popover
        return blur
    }()
    private let tintPlate = NSView()
    private let rootStack = NSStackView()

    // Header
    private let headerRow = NSView()
    private let brandDot = NSView()
    private let brandTitle = NSTextField(labelWithString: "Blood Finder")
    private let brandMeta = NSTextField(labelWithString: "")
    private let themeButton = NSButton()
    private let openAppBtn = PillButton()
    private let openAppLabel = NSTextField(labelWithString: "Abrir")
    private let exitBtn = PillButton()
    private let exitGlyph = NSImageView()

    // Metric switcher cards
    private let metricStrip = NSStackView()
    private let cpuCard = MetricCardView(metric: .cpu)
    private let ramCard = MetricCardView(metric: .ram)
    private let gpuCard = MetricCardView(metric: .gpu)

    // Hero dither graph card
    private let heroCard = NSView()
    private let heroTitle = NSTextField(labelWithString: "")
    private let heroDetail = NSTextField(labelWithString: "")
    private let heroGraph = DitherGraphView()

    // Top consumers
    private let appsHeaderRow = NSView()
    private let appsHeader = NSTextField(labelWithString: "Mayor consumo")
    private let appsKeycap = NSView()
    private let appsKeycapLabel = NSTextField(labelWithString: "⌥")
    private let appsHint = NSTextField(labelWithString: "forzar cierre")
    private let appsCard = NSView()
    private let appsStack = NSStackView()
    private var appRows: [AppRowView] = []

    // Quick maintenance actions (usable without opening main window)
    private let deckRow = NSView()
    private let ramActionBtn = PillButton()
    private let ramActionIcon = NSImageView()
    private let ramActionTitle = NSTextField(labelWithString: "Optimizar RAM")
    private let ramActionSub = NSTextField(labelWithString: "Purgar caché")

    private let junkActionBtn = PillButton()
    private let junkActionIcon = NSImageView()
    private let junkActionTitle = NSTextField(labelWithString: "Eliminar basura")
    private let junkActionSub = NSTextField(labelWithString: "Analizando…")

    private let junkExpandBtn = PillButton()
    private let junkExpandGlyph = NSImageView()

    // Inline confirmation bar for cleaning junk
    private let confirmRow = NSView()
    private let confirmLabel = NSTextField(labelWithString: "")
    private let confirmYesBtn = PillButton()
    private let confirmYesLabel = NSTextField(labelWithString: "Borrar")
    private let confirmNoBtn = PillButton()
    private let confirmNoLabel = NSTextField(labelWithString: "Cancelar")

    // Expandable junk breakdown card
    private let junkListCard = NSView()
    private let junkListStack = NSStackView()

    // Feedback toast
    private let toastCard = NSView()
    private let toastIcon = NSImageView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastTimer: Timer?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.popoverWidth, height: 484))
        root.wantsLayer = true
        self.view = root

        bgEffect.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bgEffect)

        tintPlate.wantsLayer = true
        tintPlate.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tintPlate)

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.detachesHiddenViews = true
        rootStack.spacing = 8
        rootStack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(rootStack)

        // Pin rootStack to top/leading/trailing ONLY so collapsing hidden sections always
        // shrinks `rootStack.fittingSize` cleanly with zero dead empty space at the bottom.
        NSLayoutConstraint.activate([
            bgEffect.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bgEffect.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bgEffect.topAnchor.constraint(equalTo: root.topAnchor),
            bgEffect.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            tintPlate.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tintPlate.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tintPlate.topAnchor.constraint(equalTo: root.topAnchor),
            tintPlate.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: root.topAnchor),
            root.widthAnchor.constraint(equalToConstant: Self.popoverWidth)
        ])

        buildHeader()
        buildMetricCards()
        buildHeroGraph()
        buildAppsList()
        buildMaintenanceDeck()
        buildToast()

        // Distinct spacing rhythm: tight within groups, clear breaks between groups
        rootStack.setCustomSpacing(9, after: headerRow)
        rootStack.setCustomSpacing(8, after: metricStrip)
        rootStack.setCustomSpacing(9, after: heroCard)
        rootStack.setCustomSpacing(6, after: appsHeaderRow)
        rootStack.setCustomSpacing(9, after: appsCard)
        rootStack.setCustomSpacing(8, after: deckRow)

        applyPalette(palette)
    }

    private func buildHeader() {
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        brandDot.wantsLayer = true
        brandDot.layer?.cornerRadius = 4.0
        brandDot.translatesAutoresizingMaskIntoConstraints = false

        brandTitle.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        brandTitle.translatesAutoresizingMaskIntoConstraints = false

        brandMeta.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
        brandMeta.translatesAutoresizingMaskIntoConstraints = false

        themeButton.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Apariencia")
        themeButton.isBordered = false
        themeButton.toolTip = "Tema y Liquid Glass del monitor"
        themeButton.target = self
        themeButton.action = #selector(showAppearanceMenu)
        themeButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(themeButton)

        openAppBtn.cornerRadius = 8.0
        openAppBtn.translatesAutoresizingMaskIntoConstraints = false
        openAppLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        openAppLabel.translatesAutoresizingMaskIntoConstraints = false
        openAppBtn.addSubview(openAppLabel)
        openAppBtn.onClick = { [weak self] _ in self?.onOpenMainApp?() }

        exitBtn.cornerRadius = 8.0
        exitBtn.toolTip = "Cerrar monitor de barra de menú"
        exitBtn.translatesAutoresizingMaskIntoConstraints = false
        exitGlyph.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Cerrar monitor")
        exitGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .medium)
        exitGlyph.translatesAutoresizingMaskIntoConstraints = false
        exitBtn.addSubview(exitGlyph)
        exitBtn.onClick = { [weak self] _ in self?.onExitMonitor?() }

        headerRow.addSubview(brandDot)
        headerRow.addSubview(brandTitle)
        headerRow.addSubview(brandMeta)
        headerRow.addSubview(openAppBtn)
        headerRow.addSubview(exitBtn)

        NSLayoutConstraint.activate([
            headerRow.heightAnchor.constraint(equalToConstant: 28),

            brandDot.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor, constant: 2),
            brandDot.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            brandDot.widthAnchor.constraint(equalToConstant: 8),
            brandDot.heightAnchor.constraint(equalToConstant: 8),

            brandTitle.leadingAnchor.constraint(equalTo: brandDot.trailingAnchor, constant: 8),
            brandTitle.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            brandMeta.leadingAnchor.constraint(equalTo: brandTitle.trailingAnchor, constant: 8),
            brandMeta.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            exitBtn.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            exitBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            exitBtn.widthAnchor.constraint(equalToConstant: 28),
            exitBtn.heightAnchor.constraint(equalToConstant: 28),
            exitGlyph.centerXAnchor.constraint(equalTo: exitBtn.centerXAnchor),
            exitGlyph.centerYAnchor.constraint(equalTo: exitBtn.centerYAnchor),

            themeButton.trailingAnchor.constraint(equalTo: openAppBtn.leadingAnchor, constant: -6),
            themeButton.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            themeButton.widthAnchor.constraint(equalToConstant: 26),
            themeButton.heightAnchor.constraint(equalToConstant: 28),
            brandMeta.trailingAnchor.constraint(lessThanOrEqualTo: themeButton.leadingAnchor, constant: -4),

            openAppBtn.trailingAnchor.constraint(equalTo: exitBtn.leadingAnchor, constant: -6),
            openAppBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            openAppBtn.heightAnchor.constraint(equalToConstant: 28),
            openAppLabel.leadingAnchor.constraint(equalTo: openAppBtn.leadingAnchor, constant: 10),
            openAppLabel.trailingAnchor.constraint(equalTo: openAppBtn.trailingAnchor, constant: -10),
            openAppLabel.centerYAnchor.constraint(equalTo: openAppBtn.centerYAnchor)
        ])

        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    @objc private func showAppearanceMenu() {
        let menu = NSMenu()
        let defaults = UserDefaults.standard
        let theme = defaults.string(forKey: MonitorPalette.themeKey)
        let followsApp = theme == nil && defaults.object(forKey: MonitorPalette.glassKey) == nil
        func add(_ title: String, checked: Bool, action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        add("Seguir a Blood Finder", checked: followsApp, action: #selector(resetAppearance))
        menu.addItem(.separator())
        for kind in MonitorThemeKind.allCases {
            add(kind.rawValue, checked: !followsApp && kind == palette.kind, action: #selector(selectTheme(_:)))
        }
        menu.addItem(.separator())
        add("Liquid Glass", checked: palette.glass, action: #selector(toggleGlass))
        menu.popUp(positioning: nil, at: .zero, in: themeButton)
    }

    @objc private func resetAppearance() {
        UserDefaults.standard.removeObject(forKey: MonitorPalette.themeKey)
        UserDefaults.standard.removeObject(forKey: MonitorPalette.glassKey)
        applyPalette(.current())
    }

    @objc private func selectTheme(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.title, forKey: MonitorPalette.themeKey)
        applyPalette(.current())
    }

    @objc private func toggleGlass() {
        UserDefaults.standard.set(!palette.glass, forKey: MonitorPalette.glassKey)
        applyPalette(.current())
    }

    private func buildMetricCards() {
        metricStrip.orientation = .horizontal
        metricStrip.distribution = .fillEqually
        metricStrip.spacing = 8
        metricStrip.translatesAutoresizingMaskIntoConstraints = false
        metricStrip.addArrangedSubview(cpuCard)
        metricStrip.addArrangedSubview(ramCard)
        metricStrip.addArrangedSubview(gpuCard)

        let handler: (ResourceMetric) -> Void = { [weak self] m in
            self?.selectMetric(m)
        }
        cpuCard.onSelect = handler
        ramCard.onSelect = handler
        gpuCard.onSelect = handler

        rootStack.addArrangedSubview(metricStrip)
        metricStrip.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    private func buildHeroGraph() {
        heroCard.wantsLayer = true
        heroCard.layer?.cornerRadius = 10
        heroCard.layer?.borderWidth = 0.75
        heroCard.translatesAutoresizingMaskIntoConstraints = false

        heroTitle.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        heroTitle.translatesAutoresizingMaskIntoConstraints = false

        heroDetail.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        heroDetail.alignment = .right
        heroDetail.lineBreakMode = .byTruncatingTail
        heroDetail.translatesAutoresizingMaskIntoConstraints = false

        heroGraph.cellSize = 2.0
        heroGraph.showGrid = true
        heroGraph.clipCornerRadius = 4.0
        heroGraph.translatesAutoresizingMaskIntoConstraints = false

        heroCard.addSubview(heroTitle)
        heroCard.addSubview(heroDetail)
        heroCard.addSubview(heroGraph)

        NSLayoutConstraint.activate([
            heroCard.heightAnchor.constraint(equalToConstant: 78),

            heroTitle.leadingAnchor.constraint(equalTo: heroCard.leadingAnchor, constant: 12),
            heroTitle.topAnchor.constraint(equalTo: heroCard.topAnchor, constant: 8),

            heroDetail.trailingAnchor.constraint(equalTo: heroCard.trailingAnchor, constant: -12),
            heroDetail.firstBaselineAnchor.constraint(equalTo: heroTitle.firstBaselineAnchor),
            heroDetail.leadingAnchor.constraint(greaterThanOrEqualTo: heroTitle.trailingAnchor, constant: 8),

            heroGraph.leadingAnchor.constraint(equalTo: heroCard.leadingAnchor, constant: 8),
            heroGraph.trailingAnchor.constraint(equalTo: heroCard.trailingAnchor, constant: -8),
            heroGraph.topAnchor.constraint(equalTo: heroTitle.bottomAnchor, constant: 6),
            heroGraph.bottomAnchor.constraint(equalTo: heroCard.bottomAnchor, constant: -8)
        ])

        rootStack.addArrangedSubview(heroCard)
        heroCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    private func buildAppsList() {
        appsHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        appsHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        appsHeader.translatesAutoresizingMaskIntoConstraints = false

        // Subtle keycap for the Option-click force-quit shortcut
        appsKeycap.wantsLayer = true
        appsKeycap.layer?.cornerRadius = 4.0
        appsKeycap.layer?.borderWidth = 0.75
        appsKeycap.translatesAutoresizingMaskIntoConstraints = false

        appsKeycapLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .medium)
        appsKeycapLabel.alignment = .center
        appsKeycapLabel.translatesAutoresizingMaskIntoConstraints = false
        appsKeycap.addSubview(appsKeycapLabel)

        appsHint.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        appsHint.alignment = .right
        appsHint.translatesAutoresizingMaskIntoConstraints = false

        appsHeaderRow.addSubview(appsHeader)
        appsHeaderRow.addSubview(appsKeycap)
        appsHeaderRow.addSubview(appsHint)

        NSLayoutConstraint.activate([
            appsHeaderRow.heightAnchor.constraint(equalToConstant: 16),
            appsHeader.leadingAnchor.constraint(equalTo: appsHeaderRow.leadingAnchor, constant: 2),
            appsHeader.centerYAnchor.constraint(equalTo: appsHeaderRow.centerYAnchor),

            appsHint.trailingAnchor.constraint(equalTo: appsHeaderRow.trailingAnchor, constant: -2),
            appsHint.centerYAnchor.constraint(equalTo: appsHeaderRow.centerYAnchor),

            appsKeycap.trailingAnchor.constraint(equalTo: appsHint.leadingAnchor, constant: -4),
            appsKeycap.centerYAnchor.constraint(equalTo: appsHeaderRow.centerYAnchor),
            appsKeycap.widthAnchor.constraint(equalToConstant: 16),
            appsKeycap.heightAnchor.constraint(equalToConstant: 15),
            appsKeycapLabel.centerXAnchor.constraint(equalTo: appsKeycap.centerXAnchor),
            appsKeycapLabel.centerYAnchor.constraint(equalTo: appsKeycap.centerYAnchor)
        ])

        rootStack.addArrangedSubview(appsHeaderRow)
        appsHeaderRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true

        appsCard.wantsLayer = true
        appsCard.layer?.cornerRadius = 10
        appsCard.layer?.borderWidth = 0.75
        appsCard.translatesAutoresizingMaskIntoConstraints = false

        appsStack.orientation = .vertical
        appsStack.alignment = .leading
        appsStack.detachesHiddenViews = true
        appsStack.spacing = 2
        appsStack.edgeInsets = NSEdgeInsets(top: 4, left: 2, bottom: 4, right: 2)
        appsStack.translatesAutoresizingMaskIntoConstraints = false
        appsCard.addSubview(appsStack)

        for _ in 0..<6 {
            let row = AppRowView()
            appRows.append(row)
            appsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: appsStack.widthAnchor, constant: -4).isActive = true
        }

        NSLayoutConstraint.activate([
            appsStack.leadingAnchor.constraint(equalTo: appsCard.leadingAnchor),
            appsStack.trailingAnchor.constraint(equalTo: appsCard.trailingAnchor),
            appsStack.topAnchor.constraint(equalTo: appsCard.topAnchor),
            appsStack.bottomAnchor.constraint(equalTo: appsCard.bottomAnchor)
        ])

        rootStack.addArrangedSubview(appsCard)
        appsCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    private func buildMaintenanceDeck() {
        deckRow.translatesAutoresizingMaskIntoConstraints = false

        setupActionPill(
            button: ramActionBtn,
            iconView: ramActionIcon,
            symbol: "bolt",
            titleLabel: ramActionTitle,
            subLabel: ramActionSub
        )
        ramActionBtn.onClick = { [weak self] _ in
            guard let self = self, !self.isOptimizingRAM else { return }
            self.setOptimizingRAM(true)
            self.onOptimizeRAM?()
        }

        setupActionPill(
            button: junkActionBtn,
            iconView: junkActionIcon,
            symbol: "trash",
            titleLabel: junkActionTitle,
            subLabel: junkActionSub
        )
        junkActionBtn.onClick = { [weak self] _ in
            guard let self = self, !self.isCleaningJunk else { return }
            let selBytes = self.selectedJunkBytes()
            if selBytes == 0 {
                self.onRescanJunk?()
                self.showToast(ActionFeedback(message: "Analizando cachés y Papelera…", isError: false))
                return
            }
            self.confirmCleanArmed.toggle()
            self.refreshJunkUI()
        }

        junkExpandBtn.cornerRadius = 8.0
        junkExpandBtn.toolTip = "Elegir carpetas de basura"
        junkExpandBtn.translatesAutoresizingMaskIntoConstraints = false
        junkExpandGlyph.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Categorías")
        junkExpandGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
        junkExpandGlyph.translatesAutoresizingMaskIntoConstraints = false
        junkExpandBtn.addSubview(junkExpandGlyph)
        junkExpandBtn.onClick = { [weak self] _ in
            guard let self = self else { return }
            self.junkExpanded.toggle()
            self.refreshJunkUI()
        }

        deckRow.addSubview(ramActionBtn)
        deckRow.addSubview(junkActionBtn)
        deckRow.addSubview(junkExpandBtn)

        NSLayoutConstraint.activate([
            deckRow.heightAnchor.constraint(equalToConstant: 48),

            ramActionBtn.leadingAnchor.constraint(equalTo: deckRow.leadingAnchor),
            ramActionBtn.topAnchor.constraint(equalTo: deckRow.topAnchor),
            ramActionBtn.bottomAnchor.constraint(equalTo: deckRow.bottomAnchor),

            junkActionBtn.leadingAnchor.constraint(equalTo: ramActionBtn.trailingAnchor, constant: 8),
            junkActionBtn.topAnchor.constraint(equalTo: deckRow.topAnchor),
            junkActionBtn.bottomAnchor.constraint(equalTo: deckRow.bottomAnchor),
            junkActionBtn.widthAnchor.constraint(equalTo: ramActionBtn.widthAnchor),

            junkExpandBtn.leadingAnchor.constraint(equalTo: junkActionBtn.trailingAnchor, constant: 8),
            junkExpandBtn.trailingAnchor.constraint(equalTo: deckRow.trailingAnchor),
            junkExpandBtn.topAnchor.constraint(equalTo: deckRow.topAnchor),
            junkExpandBtn.bottomAnchor.constraint(equalTo: deckRow.bottomAnchor),
            junkExpandBtn.widthAnchor.constraint(equalToConstant: 40),

            junkExpandGlyph.centerXAnchor.constraint(equalTo: junkExpandBtn.centerXAnchor),
            junkExpandGlyph.centerYAnchor.constraint(equalTo: junkExpandBtn.centerYAnchor)
        ])

        rootStack.addArrangedSubview(deckRow)
        deckRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true

        // Inline confirmation strip for deleting junk
        confirmRow.wantsLayer = true
        confirmRow.layer?.cornerRadius = 10
        confirmRow.layer?.borderWidth = 0.75
        confirmRow.isHidden = true
        confirmRow.translatesAutoresizingMaskIntoConstraints = false

        confirmLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        confirmLabel.lineBreakMode = .byTruncatingTail
        confirmLabel.translatesAutoresizingMaskIntoConstraints = false

        confirmNoBtn.cornerRadius = 6.0
        confirmNoBtn.translatesAutoresizingMaskIntoConstraints = false
        confirmNoLabel.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
        confirmNoLabel.translatesAutoresizingMaskIntoConstraints = false
        confirmNoBtn.addSubview(confirmNoLabel)
        confirmNoBtn.onClick = { [weak self] _ in
            self?.confirmCleanArmed = false
            self?.refreshJunkUI()
        }

        confirmYesBtn.cornerRadius = 6.0
        confirmYesBtn.translatesAutoresizingMaskIntoConstraints = false
        confirmYesLabel.font = NSFont.systemFont(ofSize: 11.0, weight: .semibold)
        confirmYesLabel.translatesAutoresizingMaskIntoConstraints = false
        confirmYesBtn.addSubview(confirmYesLabel)
        confirmYesBtn.onClick = { [weak self] _ in
            guard let self = self, !self.isCleaningJunk else { return }
            self.confirmCleanArmed = false
            self.setCleaningJunk(true)
            self.onCleanJunk?(self.junkCategories)
        }

        confirmRow.addSubview(confirmLabel)
        confirmRow.addSubview(confirmNoBtn)
        confirmRow.addSubview(confirmYesBtn)

        NSLayoutConstraint.activate([
            confirmRow.heightAnchor.constraint(equalToConstant: 36),

            confirmLabel.leadingAnchor.constraint(equalTo: confirmRow.leadingAnchor, constant: 12),
            confirmLabel.centerYAnchor.constraint(equalTo: confirmRow.centerYAnchor),
            confirmLabel.trailingAnchor.constraint(lessThanOrEqualTo: confirmNoBtn.leadingAnchor, constant: -8),

            confirmYesBtn.trailingAnchor.constraint(equalTo: confirmRow.trailingAnchor, constant: -6),
            confirmYesBtn.centerYAnchor.constraint(equalTo: confirmRow.centerYAnchor),
            confirmYesBtn.heightAnchor.constraint(equalToConstant: 24),
            confirmYesLabel.leadingAnchor.constraint(equalTo: confirmYesBtn.leadingAnchor, constant: 10),
            confirmYesLabel.trailingAnchor.constraint(equalTo: confirmYesBtn.trailingAnchor, constant: -10),
            confirmYesLabel.centerYAnchor.constraint(equalTo: confirmYesBtn.centerYAnchor),

            confirmNoBtn.trailingAnchor.constraint(equalTo: confirmYesBtn.leadingAnchor, constant: -6),
            confirmNoBtn.centerYAnchor.constraint(equalTo: confirmRow.centerYAnchor),
            confirmNoBtn.heightAnchor.constraint(equalToConstant: 24),
            confirmNoLabel.leadingAnchor.constraint(equalTo: confirmNoBtn.leadingAnchor, constant: 8),
            confirmNoLabel.trailingAnchor.constraint(equalTo: confirmNoBtn.trailingAnchor, constant: -8),
            confirmNoLabel.centerYAnchor.constraint(equalTo: confirmNoBtn.centerYAnchor)
        ])

        rootStack.addArrangedSubview(confirmRow)
        confirmRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true

        // Expandable junk breakdown card
        junkListCard.wantsLayer = true
        junkListCard.layer?.cornerRadius = 10
        junkListCard.layer?.borderWidth = 0.75
        junkListCard.isHidden = true
        junkListCard.translatesAutoresizingMaskIntoConstraints = false

        junkListStack.orientation = .vertical
        junkListStack.alignment = .leading
        junkListStack.spacing = 2
        junkListStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        junkListStack.translatesAutoresizingMaskIntoConstraints = false
        junkListCard.addSubview(junkListStack)

        NSLayoutConstraint.activate([
            junkListStack.leadingAnchor.constraint(equalTo: junkListCard.leadingAnchor),
            junkListStack.trailingAnchor.constraint(equalTo: junkListCard.trailingAnchor),
            junkListStack.topAnchor.constraint(equalTo: junkListCard.topAnchor),
            junkListStack.bottomAnchor.constraint(equalTo: junkListCard.bottomAnchor)
        ])

        rootStack.addArrangedSubview(junkListCard)
        junkListCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    private func setupActionPill(
        button: PillButton,
        iconView: NSImageView,
        symbol: String,
        titleLabel: NSTextField,
        subLabel: NSTextField
    ) {
        button.cornerRadius = 8.0
        button.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.translatesAutoresizingMaskIntoConstraints = false

        button.addSubview(iconView)
        button.addSubview(titleLabel)
        button.addSubview(subLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: button.trailingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),

            subLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subLabel.trailingAnchor.constraint(lessThanOrEqualTo: button.trailingAnchor, constant: -8),
            subLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2)
        ])
    }

    private func buildToast() {
        toastCard.wantsLayer = true
        toastCard.layer?.cornerRadius = 8
        toastCard.layer?.borderWidth = 0.75
        toastCard.isHidden = true
        toastCard.translatesAutoresizingMaskIntoConstraints = false

        toastIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
        toastIcon.translatesAutoresizingMaskIntoConstraints = false

        toastLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        toastLabel.lineBreakMode = .byTruncatingTail
        toastLabel.translatesAutoresizingMaskIntoConstraints = false

        toastCard.addSubview(toastIcon)
        toastCard.addSubview(toastLabel)

        NSLayoutConstraint.activate([
            toastCard.heightAnchor.constraint(equalToConstant: 32),
            toastIcon.leadingAnchor.constraint(equalTo: toastCard.leadingAnchor, constant: 10),
            toastIcon.centerYAnchor.constraint(equalTo: toastCard.centerYAnchor),
            toastIcon.widthAnchor.constraint(equalToConstant: 14),
            toastIcon.heightAnchor.constraint(equalToConstant: 14),

            toastLabel.leadingAnchor.constraint(equalTo: toastIcon.trailingAnchor, constant: 8),
            toastLabel.trailingAnchor.constraint(equalTo: toastCard.trailingAnchor, constant: -10),
            toastLabel.centerYAnchor.constraint(equalTo: toastCard.centerYAnchor)
        ])

        rootStack.addArrangedSubview(toastCard)
        toastCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -24).isActive = true
    }

    // MARK: - Public Updates

    func setPurgeAuthorized(_ authorized: Bool) {
        self.purgeAuthorized = authorized
        ramActionBtn.toolTip = authorized
            ? "Purgar caché inactiva de macOS al instante"
            : "Purgar caché inactiva (solicita permiso de administrador una sola vez)"
    }

    func setJunkExpandedForCapture(_ expanded: Bool) {
        self.junkExpanded = expanded
        refreshJunkUI()
    }

    func selectMetric(_ metric: ResourceMetric) {
        selectedMetric = metric
        onMetricChanged?(metric)
        if let snap = latestSnapshot {
            update(snapshot: snap)
        }
    }

    func applyPalette(_ p: MonitorPalette) {
        self.palette = p
        view.appearance = NSAppearance(named: p.isDark ? .darkAqua : .aqua)
        view.window?.appearance = view.appearance
        bgEffect.isHidden = !p.glass
        tintPlate.layer?.backgroundColor = p.canvas.cgColor
        let topHilite = p.isDark ? NSColor(white: 1.0, alpha: 0.06) : .clear

        brandDot.layer?.backgroundColor = MonitorPalette.rgb(0xE8424D).cgColor
        brandTitle.textColor = p.text
        brandMeta.textColor = p.text3

        themeButton.contentTintColor = p.text2
        openAppBtn.fillColor = p.surface
        openAppBtn.hoverColor = p.elevated
        openAppBtn.borderColor = p.border
        openAppBtn.topHighlightColor = topHilite
        openAppLabel.textColor = p.text

        exitBtn.fillColor = p.surface
        exitBtn.hoverColor = p.danger.withAlphaComponent(p.isDark ? 0.20 : 0.14)
        exitBtn.borderColor = p.border
        exitBtn.topHighlightColor = topHilite
        exitGlyph.contentTintColor = p.text2

        heroCard.layer?.backgroundColor = p.surface.cgColor
        heroCard.layer?.borderColor = p.border.cgColor
        heroTitle.textColor = p.text
        heroDetail.textColor = p.text3
        heroGraph.gridColor = p.isDark ? NSColor(white: 1.0, alpha: 0.12) : NSColor(white: 0.0, alpha: 0.09)

        appsHeader.textColor = p.text2
        appsHint.textColor = p.text3
        appsKeycap.layer?.backgroundColor = p.surface.cgColor
        appsKeycap.layer?.borderColor = p.border.cgColor
        appsKeycapLabel.textColor = p.text2
        appsCard.layer?.backgroundColor = p.surface.cgColor
        appsCard.layer?.borderColor = p.border.cgColor

        ramActionBtn.fillColor = p.surface
        ramActionBtn.hoverColor = p.elevated
        ramActionBtn.borderColor = p.border
        ramActionBtn.topHighlightColor = topHilite
        ramActionIcon.contentTintColor = p.ramColor
        ramActionTitle.textColor = p.text
        ramActionSub.textColor = p.text3

        junkActionBtn.fillColor = p.surface
        junkActionBtn.hoverColor = p.elevated
        junkActionBtn.borderColor = p.border
        junkActionBtn.topHighlightColor = topHilite
        junkActionIcon.contentTintColor = p.danger
        junkActionTitle.textColor = p.text
        junkActionSub.textColor = p.text3

        junkExpandBtn.fillColor = junkExpanded ? p.elevated : p.surface
        junkExpandBtn.hoverColor = p.elevated
        junkExpandBtn.borderColor = junkExpanded ? p.accent.withAlphaComponent(0.45) : p.border
        junkExpandBtn.topHighlightColor = topHilite
        junkExpandGlyph.contentTintColor = junkExpanded ? p.accent : p.text2

        confirmRow.layer?.backgroundColor = p.surface.cgColor
        confirmRow.layer?.borderColor = p.danger.withAlphaComponent(0.35).cgColor
        confirmLabel.textColor = p.text
        confirmNoBtn.fillColor = p.elevated
        confirmNoBtn.hoverColor = p.hover
        confirmNoBtn.borderColor = p.border
        confirmNoLabel.textColor = p.text2
        confirmYesBtn.fillColor = p.danger
        confirmYesBtn.hoverColor = p.danger.withAlphaComponent(0.85)
        confirmYesLabel.textColor = .white

        junkListCard.layer?.backgroundColor = p.surface.cgColor
        junkListCard.layer?.borderColor = p.border.cgColor

        toastCard.layer?.backgroundColor = p.elevated.cgColor
        toastCard.layer?.borderColor = p.border.cgColor
        toastLabel.textColor = p.text

        if let snap = latestSnapshot {
            update(snapshot: snap)
        }
        refreshJunkUI()
    }

    func update(snapshot: SystemSnapshot) {
        self.latestSnapshot = snapshot

        let ramGB = Int(round(Double(snapshot.ramTotalBytes) / (1024 * 1024 * 1024)))
        brandMeta.stringValue = "\(snapshot.cpuCores)c  \(ramGB) GB"

        // 3 mini dither cards
        cpuCard.update(
            valueText: formatPercent(snapshot.cpuPercent),
            history: snapshot.cpuHistory,
            selected: selectedMetric == .cpu,
            palette: palette
        )
        ramCard.update(
            valueText: formatPercent(snapshot.ramPercent),
            history: snapshot.ramHistory,
            selected: selectedMetric == .ram,
            palette: palette
        )
        gpuCard.update(
            valueText: formatPercent(snapshot.gpuPercent),
            history: snapshot.gpuHistory,
            selected: selectedMetric == .gpu,
            palette: palette
        )

        // Hero dither graph (avoid repeating the headline % already shown 8px above)
        let activeTint = palette.color(for: selectedMetric)
        heroGraph.tintColor = activeTint
        heroGraph.trackColor = palette.track

        switch selectedMetric {
        case .cpu:
            heroTitle.stringValue = "Actividad de CPU"
            heroDetail.stringValue = "Usuario \(formatPercent(snapshot.cpuUserPercent))   Sistema \(formatPercent(snapshot.cpuSystemPercent))"
            heroGraph.autoScaleFloor = 30.0
            heroGraph.values = snapshot.cpuHistory
        case .ram:
            heroTitle.stringValue = "\(formatBytesBinary(snapshot.ramUsedBytes)) de \(formatBytesBinary(snapshot.ramTotalBytes))"
            heroDetail.stringValue = "Presión \(snapshot.ramPressure.label)   Caché \(formatBytesBinary(snapshot.ramCachedBytes))"
            heroGraph.autoScaleFloor = 100.0
            heroGraph.values = snapshot.ramHistory
        case .gpu:
            heroTitle.stringValue = "Actividad de GPU"
            heroDetail.stringValue = "Render \(formatPercent(snapshot.gpuRendererPercent))   Tiler \(formatPercent(snapshot.gpuTilerPercent))   \(formatBytesBinary(snapshot.gpuMemoryBytes))"
            heroGraph.autoScaleFloor = 25.0
            heroGraph.values = snapshot.gpuHistory
        }

        if !isOptimizingRAM {
            ramActionSub.stringValue = "\(formatBytesBinary(snapshot.ramCachedBytes)) en caché"
        }

        // Top 6 apps
        let top = snapshot.topApps(by: selectedMetric, limit: appRows.count)
        let peakVal: Double = {
            guard let first = top.first else { return 1.0 }
            switch selectedMetric {
            case .cpu: return max(5.0, first.cpuPercent)
            case .ram: return max(Double(64 * 1024 * 1024), Double(first.ramBytes))
            case .gpu: return max(5.0, first.gpuPercent)
            }
        }()

        for i in 0..<appRows.count {
            if i < top.count {
                let entry = top[i]
                let frac: Double
                switch selectedMetric {
                case .cpu: frac = entry.cpuPercent / peakVal
                case .ram: frac = Double(entry.ramBytes) / peakVal
                case .gpu: frac = entry.gpuPercent / peakVal
                }
                appRows[i].isHidden = false
                appRows[i].configure(
                    entry: entry,
                    metric: selectedMetric,
                    fraction: frac,
                    palette: palette,
                    onQuit: { [weak self] target, force in
                        self?.onQuitApp?(target, force)
                    }
                )
            } else {
                appRows[i].isHidden = true
            }
        }
    }

    func updateJunkCategories(_ categories: [JunkCategory]) {
        self.junkCategories = categories
        refreshJunkUI()
    }

    func setOptimizingRAM(_ busy: Bool) {
        self.isOptimizingRAM = busy
        ramActionBtn.isEnabled = !busy
        ramActionTitle.stringValue = busy ? "Optimizando…" : "Optimizar RAM"
        if busy { ramActionSub.stringValue = "Purgando caché" }
    }

    func setCleaningJunk(_ busy: Bool) {
        self.isCleaningJunk = busy
        junkActionBtn.isEnabled = !busy
        junkActionTitle.stringValue = busy ? "Eliminando…" : "Eliminar basura"
        if busy { junkActionSub.stringValue = "Limpiando carpetas" }
        refreshJunkUI()
    }

    func showToast(_ feedback: ActionFeedback) {
        toastTimer?.invalidate()
        toastIcon.image = NSImage(
            systemSymbolName: feedback.isError ? "exclamationmark.triangle" : "checkmark.circle",
            accessibilityDescription: nil
        )
        toastIcon.contentTintColor = feedback.isError ? palette.danger : palette.good
        toastLabel.stringValue = feedback.message
        toastCard.isHidden = false
        relayoutPopoverSize()

        toastTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: false) { [weak self] _ in
            self?.toastCard.isHidden = true
            self?.relayoutPopoverSize()
        }
    }

    private func selectedJunkBytes() -> UInt64 {
        junkCategories.filter { $0.selected && !$0.denied }.reduce(0) { $0 &+ $1.sizeBytes }
    }

    private func refreshJunkUI() {
        let scanning = junkCategories.contains { $0.scanning }
        let selectedBytes = selectedJunkBytes()

        if !isCleaningJunk {
            if scanning {
                junkActionSub.stringValue = "Analizando…"
            } else if selectedBytes > 0 {
                junkActionSub.stringValue = "\(formatBytes(selectedBytes)) listos"
            } else {
                junkActionSub.stringValue = "Sin basura"
            }
        }

        confirmRow.isHidden = !confirmCleanArmed || isCleaningJunk || selectedBytes == 0
        if !confirmRow.isHidden {
            confirmLabel.stringValue = "¿Borrar \(formatBytes(selectedBytes)) de basura?"
        }

        junkExpandBtn.fillColor = junkExpanded ? palette.elevated : palette.surface
        junkExpandBtn.borderColor = junkExpanded ? palette.accent.withAlphaComponent(0.45) : palette.border
        junkExpandGlyph.contentTintColor = junkExpanded ? palette.accent : palette.text2
        junkListCard.isHidden = !junkExpanded
        if junkExpanded {
            rebuildJunkRows()
        }
        relayoutPopoverSize()
    }

    private func rebuildJunkRows() {
        for sub in junkListStack.arrangedSubviews {
            junkListStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        for idx in 0..<junkCategories.count {
            let cat = junkCategories[idx]
            let rowBtn = PillButton()
            rowBtn.cornerRadius = 6.0
            rowBtn.fillColor = .clear
            rowBtn.hoverColor = palette.hover
            rowBtn.isEnabled = !cat.denied && cat.sizeBytes > 0 && !isCleaningJunk
            rowBtn.translatesAutoresizingMaskIntoConstraints = false

            let checkImg = NSImageView()
            let checkSym = cat.denied ? "lock" : (cat.selected ? "checkmark.square.fill" : "square")
            checkImg.image = NSImage(systemSymbolName: checkSym, accessibilityDescription: nil)
            checkImg.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
            checkImg.contentTintColor = cat.denied ? palette.text3 : (cat.selected ? palette.accent : palette.text3)
            checkImg.translatesAutoresizingMaskIntoConstraints = false

            let titleLbl = NSTextField(labelWithString: cat.title)
            titleLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            titleLbl.textColor = palette.text
            titleLbl.translatesAutoresizingMaskIntoConstraints = false

            let sizeText = cat.denied ? "Sin acceso" : (cat.scanning ? "…" : formatBytes(cat.sizeBytes))
            let sizeLbl = NSTextField(labelWithString: sizeText)
            sizeLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)
            sizeLbl.textColor = palette.text2
            sizeLbl.alignment = .right
            sizeLbl.translatesAutoresizingMaskIntoConstraints = false

            rowBtn.addSubview(checkImg)
            rowBtn.addSubview(titleLbl)
            rowBtn.addSubview(sizeLbl)

            NSLayoutConstraint.activate([
                rowBtn.heightAnchor.constraint(equalToConstant: 28),
                checkImg.leadingAnchor.constraint(equalTo: rowBtn.leadingAnchor, constant: 8),
                checkImg.centerYAnchor.constraint(equalTo: rowBtn.centerYAnchor),
                checkImg.widthAnchor.constraint(equalToConstant: 14),
                checkImg.heightAnchor.constraint(equalToConstant: 14),

                titleLbl.leadingAnchor.constraint(equalTo: checkImg.trailingAnchor, constant: 8),
                titleLbl.centerYAnchor.constraint(equalTo: rowBtn.centerYAnchor),

                sizeLbl.trailingAnchor.constraint(equalTo: rowBtn.trailingAnchor, constant: -8),
                sizeLbl.centerYAnchor.constraint(equalTo: rowBtn.centerYAnchor)
            ])

            rowBtn.onClick = { [weak self] _ in
                guard let self = self, idx < self.junkCategories.count else { return }
                self.junkCategories[idx].selected.toggle()
                self.confirmCleanArmed = false
                self.refreshJunkUI()
            }

            junkListStack.addArrangedSubview(rowBtn)
            rowBtn.widthAnchor.constraint(equalTo: junkListStack.widthAnchor, constant: -12).isActive = true
        }
    }

    func relayoutPopoverSize() {
        rootStack.layoutSubtreeIfNeeded()
        let h = ceil(rootStack.fittingSize.height)
        let target = NSSize(width: Self.popoverWidth, height: max(240, h))
        preferredContentSize = target
        onPreferredSizeChanged?(target)
    }
}
