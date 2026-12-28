import AppKit

/// Palette synced 1:1 with Blood Finder's `theme.blood` and saved preferences.
enum MonitorThemeKind: String, CaseIterable {
    case claro = "Claro"
    case papel = "Papel"
    case oscuro = "Obsidiana"
    case medianoche = "Medianoche"
    case grafito = "Grafito"
    case bosque = "Bosque"

    var isDark: Bool {
        switch self {
        case .claro, .papel: return false
        case .oscuro, .medianoche, .grafito, .bosque: return true
        }
    }

    static func from(pref: String) -> MonitorThemeKind {
        let lower = pref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "claro", "light": return .claro
        case "papel": return .papel
        case "obsidiana", "oscuro", "dark": return .oscuro
        case "medianoche": return .medianoche
        case "grafito": return .grafito
        case "bosque": return .bosque
        default:
            let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?.lowercased() == "dark"
            return dark ? .oscuro : .claro
        }
    }
}

struct MonitorPalette {
    let kind: MonitorThemeKind
    let glass: Bool

    var isDark: Bool { kind.isDark }

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    private func tone(claro: UInt32, papel: UInt32, oscuro: UInt32, medianoche: UInt32, grafito: UInt32, bosque: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let hex: UInt32
        switch kind {
        case .claro: hex = claro
        case .papel: hex = papel
        case .oscuro: hex = oscuro
        case .medianoche: hex = medianoche
        case .grafito: hex = grafito
        case .bosque: hex = bosque
        }
        return Self.rgb(hex, alpha: alpha)
    }

    var canvas: NSColor {
        tone(claro: 0xFFFFFF, papel: 0xF7F4ED, oscuro: 0x161616, medianoche: 0x10141C, grafito: 0x232325, bosque: 0x121815, alpha: glass ? (isDark ? 0.52 : 0.60) : 1.0)
    }

    var surface: NSColor {
        tone(claro: 0xF2F2F5, papel: 0xEDE8DE, oscuro: 0x202022, medianoche: 0x181F2B, grafito: 0x2D2D30, bosque: 0x1A221E, alpha: glass ? (isDark ? 0.62 : 0.68) : 1.0)
    }

    var elevated: NSColor {
        tone(claro: 0xFFFFFF, papel: 0xFFFDF8, oscuro: 0x2A2A2D, medianoche: 0x222A38, grafito: 0x38383C, bosque: 0x232D28, alpha: glass ? (isDark ? 0.85 : 0.90) : 1.0)
    }

    var border: NSColor {
        isDark ? NSColor(white: 1.0, alpha: 0.10) : NSColor(white: 0.0, alpha: 0.10)
    }

    var divider: NSColor {
        isDark ? NSColor(white: 1.0, alpha: 0.07) : NSColor(white: 0.0, alpha: 0.08)
    }

    var hover: NSColor {
        isDark ? NSColor(white: 1.0, alpha: 0.07) : NSColor(white: 0.0, alpha: 0.055)
    }

    var pressed: NSColor {
        isDark ? NSColor(white: 1.0, alpha: 0.13) : NSColor(white: 0.0, alpha: 0.11)
    }

    var track: NSColor {
        isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.07)
    }

    var text: NSColor {
        isDark ? Self.rgb(0xF3F3F5) : Self.rgb(0x1D1D1F)
    }

    var text2: NSColor {
        isDark ? Self.rgb(0xB5B5BC) : Self.rgb(0x525258)
    }

    var text3: NSColor {
        isDark ? Self.rgb(0xA2A2AA) : Self.rgb(0x64646B)
    }

    var accent: NSColor {
        tone(claro: 0x0070C9, papel: 0xA34E07, oscuro: 0x4DB5FF, medianoche: 0x7AA7FF, grafito: 0xD4D4D8, bosque: 0x3CCB93)
    }

    var onAccent: NSColor {
        isDark ? Self.rgb(0x0B0B0C) : Self.rgb(0xFFFFFF)
    }

    var good: NSColor {
        isDark ? Self.rgb(0x3DD68C) : Self.rgb(0x14804A)
    }

    var warn: NSColor {
        isDark ? Self.rgb(0xF5B041) : Self.rgb(0xC77700)
    }

    var danger: NSColor {
        isDark ? Self.rgb(0xFF6961) : Self.rgb(0xC9252D)
    }

    // Distinct metric signatures for CPU, RAM, GPU dither graphs
    var cpuColor: NSColor {
        isDark ? Self.rgb(0x4DB5FF) : Self.rgb(0x0070C9)
    }

    var ramColor: NSColor {
        isDark ? Self.rgb(0x3DD68C) : Self.rgb(0x14804A)
    }

    var gpuColor: NSColor {
        isDark ? Self.rgb(0xFF7A59) : Self.rgb(0xD44B27)
    }

    func color(for metric: ResourceMetric) -> NSColor {
        switch metric {
        case .cpu: return cpuColor
        case .ram: return ramColor
        case .gpu: return gpuColor
        }
    }

    static let themeKey = "monitorTheme"
    static let glassKey = "monitorGlass"

    static func current() -> MonitorPalette {
        let defaults = UserDefaults.standard
        let base = loadFromBloodFinderPrefs()
        let kind = defaults.string(forKey: themeKey).map { MonitorThemeKind.from(pref: $0) } ?? base.kind
        let glass = defaults.object(forKey: glassKey) as? Bool ?? base.glass
        return MonitorPalette(kind: kind, glass: glass)
    }

    static func loadFromBloodFinderPrefs(overrideTheme: String? = nil) -> MonitorPalette {
        if let ov = overrideTheme, !ov.isEmpty {
            return MonitorPalette(kind: MonitorThemeKind.from(pref: ov), glass: true)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let prefsPath = "\(home)/Library/Application Support/Blood Finder/prefs"
        var themeStr = "auto"
        var glass = true
        if let content = try? String(contentsOfFile: prefsPath, encoding: .utf8) {
            for line in content.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    let k = String(parts[0])
                    let v = String(parts[1])
                    if k == "theme" { themeStr = v }
                    if k == "glass" { glass = (v == "1") }
                }
            }
        }
        return MonitorPalette(kind: MonitorThemeKind.from(pref: themeStr), glass: glass)
    }
}
