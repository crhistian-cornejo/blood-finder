import AppKit
import Darwin

struct JunkCategory {
    let id: String
    let title: String
    let subtitle: String
    let path: String
    let symbol: String
    var sizeBytes: UInt64
    var selected: Bool
    var scanning: Bool
    var denied: Bool
}

struct ActionFeedback {
    let message: String
    let isError: Bool
}

/// Direct actions usable from the menu bar even when Blood Finder's main window is closed:
/// quit apps, optimize RAM (with one-time admin authorization), clean system caches/trash,
/// and reopen Blood Finder.
enum MonitorActions {
    private static var homeDir: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    // MARK: - Quit / Force Quit Apps

    static func quitApp(_ entry: AppUsageEntry, force: Bool, completion: @escaping (ActionFeedback) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard entry.canQuit else {
                DispatchQueue.main.async {
                    completion(ActionFeedback(message: "\(entry.name) es un proceso protegido de macOS", isError: true))
                }
                return
            }

            var signaled = false
            // Prefer AppKit clean termination for GUI apps so they can save open documents.
            if let bid = entry.bundleID {
                let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
                for app in matches {
                    let ok = force ? app.forceTerminate() : app.terminate()
                    if ok { signaled = true }
                }
            }
            if !signaled, let app = NSRunningApplication(processIdentifier: entry.mainPID) {
                signaled = force ? app.forceTerminate() : app.terminate()
            }
            if !signaled {
                let sig: Int32 = force ? SIGKILL : SIGTERM
                for pid in entry.pids where pid > 1 && pid != getpid() {
                    if kill(pid, sig) == 0 { signaled = true }
                }
            }

            guard signaled else {
                DispatchQueue.main.async {
                    completion(ActionFeedback(message: "No se pudo cerrar \(entry.name)", isError: true))
                }
                return
            }

            // Wait briefly for process exit to confirm clean shutdown
            let deadline = Date().addingTimeInterval(force ? 1.0 : 2.2)
            var stillAlive = true
            while Date() < deadline {
                let alive = entry.pids.contains { pid in
                    kill(pid, 0) == 0
                }
                if !alive {
                    stillAlive = false
                    break
                }
                Thread.sleep(forTimeInterval: 0.12)
            }

            let ramNote = entry.ramBytes >= 5_000_000 ? " (~\(formatBytesBinary(entry.ramBytes)) liberados)" : ""
            DispatchQueue.main.async {
                if stillAlive {
                    completion(ActionFeedback(
                        message: "\(entry.name) sigue abierta; usa ⌥ + clic para forzar",
                        isError: false
                    ))
                } else {
                    completion(ActionFeedback(
                        message: "\(entry.name) cerrada\(ramNote)",
                        isError: false
                    ))
                }
            }
        }
    }

    // MARK: - RAM Optimization (One-Time Scoped Authorization)

    /// Returns true if `/usr/bin/sudo -n /usr/sbin/purge` is already authorized without a password.
    static func isPurgeAuthorizedWithoutPassword() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", "-l", "/usr/sbin/purge"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Runs `/usr/sbin/purge` immediately if already authorized, or requests a one-time native
    /// macOS password prompt to install a strictly scoped `/etc/sudoers.d/blood-finder-purge`
    /// rule (validated with `visudo -cf`) so future optimizations never ask again.
    static func optimizeRAM(
        telemetry: TelemetryEngine,
        beforePrompt: @escaping () -> Void,
        completion: @escaping (ActionFeedback) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let before = telemetry.sample()
            let beforeUsed = before.ramUsedBytes
            let beforeCached = before.ramCachedBytes

            // Fast path: already authorized via one-time sudoers rule — zero prompts!
            if runPasswordlessPurge() {
                finishRAMOptimization(telemetry: telemetry, beforeUsed: beforeUsed, beforeCached: beforeCached, firstTime: false, completion: completion)
                return
            }

            // One-time setup: show a clean native macOS dialog (no scary unverified AppleScript warning).
            DispatchQueue.main.async {
                beforePrompt()
                promptAndInstallOneTimePurge { result in
                    switch result {
                    case .success:
                        DispatchQueue.global(qos: .userInitiated).async {
                            finishRAMOptimization(telemetry: telemetry, beforeUsed: beforeUsed, beforeCached: beforeCached, firstTime: true, completion: completion)
                        }
                    case .cancelled:
                        completion(ActionFeedback(message: "Optimización cancelada", isError: false))
                    case .failed(let reason):
                        completion(ActionFeedback(message: reason, isError: true))
                    }
                }
            }
        }
    }

    private enum OneTimeAuthResult {
        case success
        case cancelled
        case failed(String)
    }

    private static func runPasswordlessPurge() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", "/usr/sbin/purge"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func finishRAMOptimization(
        telemetry: TelemetryEngine,
        beforeUsed: UInt64,
        beforeCached: UInt64,
        firstTime: Bool,
        completion: @escaping (ActionFeedback) -> Void
    ) {
        Thread.sleep(forTimeInterval: 0.45)
        let after = telemetry.sample()
        let freedUsed = beforeUsed > after.ramUsedBytes ? (beforeUsed - after.ramUsedBytes) : 0
        let freedCache = beforeCached > after.ramCachedBytes ? (beforeCached - after.ramCachedBytes) : 0
        let totalReclaimed = max(freedUsed, freedCache)

        let suffix = firstTime ? " (permiso guardado)" : ""
        let msg: String
        if totalReclaimed >= 10 * 1024 * 1024 {
            msg = "RAM optimizada: \(formatBytesBinary(totalReclaimed)) liberados\(suffix)"
        } else {
            msg = "RAM optimizada: caché inactiva purgada\(suffix)"
        }
        DispatchQueue.main.async {
            completion(ActionFeedback(message: msg, isError: false))
        }
    }

    /// Presents a native macOS password sheet once to install `/etc/sudoers.d/blood-finder-purge`
    /// allowing ONLY `/usr/sbin/purge` for the current user, then discards the password immediately.
    private static func promptAndInstallOneTimePurge(completion: @escaping (OneTimeAuthResult) -> Void) {
        let user = NSUserName()
        let allowedChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !user.isEmpty, user.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else {
            completion(.failed("Usuario no válido para configurar permisos"))
            return
        }

        let appIcon = loadAppIcon()
        var errorNote: String? = nil

        // Allow up to 3 attempts on typo without closing the flow
        for _ in 0..<3 {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.icon = appIcon
            alert.messageText = "Autorizar optimización de RAM"
            if let note = errorNote {
                alert.informativeText = "\(note)\n\nSolo se pide una vez: Blood Finder habilitará /usr/sbin/purge para tu usuario y no volverá a pedir contraseña."
            } else {
                alert.informativeText = "Solo se pide una vez: Blood Finder habilitará /usr/sbin/purge para tu usuario (\(user)) para optimizar RAM al instante sin volver a pedir contraseña."
            }
            alert.addButton(withTitle: "Autorizar")
            alert.addButton(withTitle: "Cancelar")

            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.placeholderString = "Contraseña de administrador"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.window.level = .floating

            NSApp.activate(ignoringOtherApps: true)
            let resp = alert.runModal()
            if resp != .alertFirstButtonReturn {
                completion(.cancelled)
                return
            }

            var password = field.stringValue
            field.stringValue = ""
            if password.isEmpty {
                errorNote = "Ingresa tu contraseña de macOS."
                continue
            }

            let installResult = installScopedPurgeRuleAndRun(user: user, password: password)
            password = "" // Immediately clear from memory

            switch installResult {
            case .success:
                completion(.success)
                return
            case .wrongPassword:
                errorNote = "Contraseña incorrecta. Intenta de nuevo."
                continue
            case .failed(let msg):
                completion(.failed(msg))
                return
            }
        }
        completion(.failed("Demasiados intentos incorrectos"))
    }

    private enum SudoInstallResult {
        case success
        case wrongPassword
        case failed(String)
    }

    private static func installScopedPurgeRuleAndRun(user: String, password: String) -> SudoInstallResult {
        // Strictly scoped rule: ONLY `/usr/sbin/purge` for this user, validated with `visudo -cf`
        // before being installed atomically with 0440 root:wheel permissions.
        let installScript = """
        set -e
        u="$1"
        tmp=$(/usr/bin/mktemp /tmp/blood-finder-purge.XXXXXX)
        trap '/bin/rm -f "$tmp"' EXIT
        printf '# Blood Finder: non-interactive RAM cache purge only\\n%s ALL=(root) NOPASSWD: /usr/sbin/purge\\n' "$u" > "$tmp"
        /bin/chmod 0440 "$tmp"
        /usr/sbin/chown root:wheel "$tmp"
        /usr/sbin/visudo -cf "$tmp" >/dev/null 2>&1
        /bin/mkdir -p /etc/sudoers.d
        /bin/mv -f "$tmp" /etc/sudoers.d/blood-finder-purge
        /usr/sbin/purge
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-S", "-k", "-p", "", "/bin/sh", "-c", installScript, "_", user]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            if let data = (password + "\n").data(using: .utf8) {
                inPipe.fileHandleForWriting.write(data)
            }
            inPipe.fileHandleForWriting.closeFile()
            proc.waitUntilExit()

            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.lowercased() ?? ""

            if proc.terminationStatus == 0 {
                return .success
            }
            if errText.contains("sorry") || errText.contains("incorrect") || errText.contains("try again") || errText.contains("authentication") {
                return .wrongPassword
            }
            return .failed("No se pudo configurar el permiso de administrador")
        } catch {
            return .failed("Error al ejecutar autorización")
        }
    }

    private static func loadAppIcon() -> NSImage? {
        let candidates = [
            "/Applications/Blood Finder.app/Contents/Resources/AppIcon.icns",
            Bundle.main.resourcePath.map { $0 + "/AppIcon.icns" }
        ].compactMap { $0 }
        for p in candidates where FileManager.default.fileExists(atPath: p) {
            if let img = NSImage(contentsOfFile: p) { return img }
        }
        return NSApp.applicationIconImage
    }

    // MARK: - Junk & Trash Cleaner (Native FileManager + Strict Allowlist)

    static func defaultJunkCategories() -> [JunkCategory] {
        let home = homeDir
        return [
            JunkCategory(id: "caches", title: "Cachés de apps", subtitle: "~/Library/Caches", path: "\(home)/Library/Caches", symbol: "app.dashed", sizeBytes: 0, selected: true, scanning: true, denied: false),
            JunkCategory(id: "logs", title: "Registros", subtitle: "~/Library/Logs", path: "\(home)/Library/Logs", symbol: "doc.text", sizeBytes: 0, selected: true, scanning: true, denied: false),
            JunkCategory(id: "xcode", title: "Xcode DerivedData", subtitle: "~/Library/Developer/Xcode/DerivedData", path: "\(home)/Library/Developer/Xcode/DerivedData", symbol: "hammer", sizeBytes: 0, selected: true, scanning: true, denied: false),
            JunkCategory(id: "devcache", title: "Caché ~/.cache", subtitle: "~/.cache", path: "\(home)/.cache", symbol: "shippingbox", sizeBytes: 0, selected: false, scanning: true, denied: false),
            JunkCategory(id: "trash", title: "Papelera", subtitle: "~/.Trash", path: "\(home)/.Trash", symbol: "trash", sizeBytes: 0, selected: true, scanning: true, denied: false)
        ]
    }

    /// Strict allowlist identical to `may_empty` in Blood Finder's `main.blood`.
    static func mayEmpty(_ path: String) -> Bool {
        let home = homeDir
        guard home.count >= 2, path.hasPrefix("\(home)/"), !path.contains("/../") else { return false }
        let rest = String(path.dropFirst(home.count))
        return rest == "/Library/Caches"
            || rest == "/Library/Logs"
            || rest == "/Library/Developer/Xcode/DerivedData"
            || rest == "/.cache"
            || rest == "/.Trash"
    }

    static func scanJunkCategoriesSync(_ categories: [JunkCategory]) -> [JunkCategory] {
        var updated = categories
        let lock = NSLock()
        let group = DispatchGroup()
        for i in 0..<categories.count {
            let p = categories[i].path
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let (bytes, denied) = measureFolderNative(p)
                lock.lock()
                updated[i].sizeBytes = bytes
                updated[i].denied = denied
                updated[i].scanning = false
                if bytes == 0 || denied {
                    updated[i].selected = false
                }
                lock.unlock()
                group.leave()
            }
        }
        group.wait()
        return updated
    }

    static func scanJunkCategories(_ categories: [JunkCategory], completion: @escaping ([JunkCategory]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let updated = scanJunkCategoriesSync(categories)
            DispatchQueue.main.async {
                completion(updated)
            }
        }
    }

    static func cleanSelectedJunk(_ categories: [JunkCategory], completion: @escaping ([JunkCategory], ActionFeedback) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var updated = categories
            var totalFreed: UInt64 = 0
            var failedCount = 0

            for i in 0..<updated.count {
                guard updated[i].selected, updated[i].sizeBytes > 0, !updated[i].denied else { continue }
                let path = updated[i].path
                guard mayEmpty(path) else { continue }

                let before = updated[i].sizeBytes
                // Empties the folder contents directly via native FileManager so it inherits
                // Blood Finder.app's Full Disk Access grant without spawning shell subprocesses.
                let dirURL = URL(fileURLWithPath: path)
                if let items = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: []) {
                    for item in items {
                        try? fm.removeItem(at: item)
                    }
                }

                let (after, denied) = measureFolderNative(path)
                updated[i].sizeBytes = after
                updated[i].denied = denied
                updated[i].selected = false
                if before > after {
                    totalFreed &+= (before - after)
                } else if after > 0 {
                    failedCount += 1
                }
            }

            let msg: String
            if totalFreed > 0 {
                msg = "Basura eliminada: \(formatBytes(totalFreed)) liberados"
            } else if failedCount > 0 {
                msg = "Algunos archivos están en uso o requieren Acceso total al disco"
            } else {
                msg = "Todo limpio"
            }

            DispatchQueue.main.async {
                completion(updated, ActionFeedback(message: msg, isError: totalFreed == 0 && failedCount > 0))
            }
        }
    }

    /// Native FileManager folder size calculation (inherits Blood Finder's Full Disk Access cleanly).
    private static func measureFolderNative(_ path: String) -> (bytes: UInt64, denied: Bool) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return (0, false)
        }
        let rootURL = URL(fileURLWithPath: path)
        do {
            _ = try fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil, options: [])
        } catch let err as NSError {
            if err.domain == NSCocoaErrorDomain && (err.code == NSFileReadNoPermissionError || err.code == 257) {
                return (0, true)
            }
            if err.domain == NSPOSIXErrorDomain && (err.code == Int(EPERM) || err.code == Int(EACCES)) {
                return (0, true)
            }
            return (0, false)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return (0, false)
        }

        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            if let alloc = vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize, alloc > 0 {
                total &+= UInt64(alloc)
            }
        }
        return (total, false)
    }

    // MARK: - Open Main Blood Finder Window

    static func openMainApp() {
        // 1. If we're inside Blood Finder.app/Contents/MacOS/BloodFinderMonitor, open the enclosing .app bundle
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        if let range = exe.range(of: ".app/") {
            let appBundle = String(exe[..<range.lowerBound]) + ".app"
            if FileManager.default.fileExists(atPath: appBundle) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appBundle), configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
        // 2. Fallback to /Applications/Blood Finder.app or local dev bundle
        let installed = "/Applications/Blood Finder.app"
        if FileManager.default.fileExists(atPath: installed) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: installed), configuration: NSWorkspace.OpenConfiguration())
            return
        }
        let cwdApp = FileManager.default.currentDirectoryPath + "/Blood Finder.app"
        if FileManager.default.fileExists(atPath: cwdApp) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: cwdApp), configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
