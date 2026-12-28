import AppKit
import Darwin
import IOKit

enum ResourceMetric: Int, CaseIterable {
    case cpu = 0
    case ram = 1
    case gpu = 2

    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .ram: return "RAM"
        case .gpu: return "GPU"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .ram: return "memorychip"
        case .gpu: return "gpu"
        }
    }
}

enum MemoryPressureLevel: Int {
    case normal = 1
    case warning = 2
    case critical = 4

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Alta"
        case .critical: return "Crítica"
        }
    }
}

struct AppUsageEntry {
    let key: String
    let name: String
    let bundleID: String?
    let bundlePath: String?
    let pids: [pid_t]
    let mainPID: pid_t
    let cpuPercent: Double
    let ramBytes: UInt64
    let gpuPercent: Double
    let icon: NSImage
    let canQuit: Bool
    let isGUIApp: Bool
}

struct SystemSnapshot {
    let timestamp: CFAbsoluteTime
    let cpuPercent: Double
    let cpuUserPercent: Double
    let cpuSystemPercent: Double
    let cpuCores: Int

    let ramUsedBytes: UInt64
    let ramTotalBytes: UInt64
    let ramActiveBytes: UInt64
    let ramWiredBytes: UInt64
    let ramCompressedBytes: UInt64
    let ramCachedBytes: UInt64
    let ramFreeBytes: UInt64
    let ramPressure: MemoryPressureLevel

    let gpuPercent: Double
    let gpuRendererPercent: Double
    let gpuTilerPercent: Double
    let gpuMemoryBytes: UInt64

    let apps: [AppUsageEntry]
    let cpuHistory: [Double]
    let ramHistory: [Double]
    let gpuHistory: [Double]

    var ramPercent: Double {
        guard ramTotalBytes > 0 else { return 0 }
        return min(100.0, max(0.0, (Double(ramUsedBytes) / Double(ramTotalBytes)) * 100.0))
    }

    func topApps(by metric: ResourceMetric, limit: Int = 7) -> [AppUsageEntry] {
        let sorted = apps.sorted { a, b in
            switch metric {
            case .cpu:
                if abs(a.cpuPercent - b.cpuPercent) > 0.05 { return a.cpuPercent > b.cpuPercent }
                return a.ramBytes > b.ramBytes
            case .ram:
                if a.ramBytes != b.ramBytes { return a.ramBytes > b.ramBytes }
                return a.cpuPercent > b.cpuPercent
            case .gpu:
                if abs(a.gpuPercent - b.gpuPercent) > 0.05 { return a.gpuPercent > b.gpuPercent }
                if abs(a.cpuPercent - b.cpuPercent) > 0.05 { return a.cpuPercent > b.cpuPercent }
                return a.ramBytes > b.ramBytes
            }
        }
        return Array(sorted.prefix(limit))
    }
}

/// Real macOS CPU, RAM, and Apple Silicon GPU telemetry sampler using Mach, libproc, and IOKit.
final class TelemetryEngine {
    private static let historyCapacity = 44

    private var prevSystemCPUTicks: [UInt32] = []
    private var prevProcCPUNs: [pid_t: UInt64] = [:]
    private var gpuWindow: [(timeNs: UInt64, data: [pid_t: UInt64])] = []
    private var prevSampleTime: UInt64 = 0

    private var cpuHistory: [Double] = Array(repeating: 0, count: historyCapacity)
    private var ramHistory: [Double] = Array(repeating: 0, count: historyCapacity)
    private var gpuHistory: [Double] = Array(repeating: 0, count: historyCapacity)
    private var sampleCount: Int = 0

    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    private let totalRAMBytes: UInt64
    private let coreCount: Int
    private let myPID: pid_t = getpid()

    private var iconCache: [String: NSImage] = [:]
    private let fallbackIcon: NSImage
    private let genericIconFingerprints: Set<Data>

    private static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "Finder",
        "Dock", "SystemUIServer", "ControlCenter", "BloodFinderMonitor", "blood-finder-monitor",
        "VeloMonitor", "velo-monitor",
        "mds", "mds_stores", "coreaudiod", "bluetoothd", "airportd", "hidd",
        "distnoted", "cfprefsd", "UserEventAgent", "opendirectoryd", "runningboardd",
        "powerd", "thermald", "logd", "trustd", "securityd", "syspolicyd",
        "tccd", "notifyd", "diskarbitrationd", "fseventsd", "configd"
    ]

    init() {
        var tb = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&tb)
        self.timebaseNumer = UInt64(tb.numer)
        self.timebaseDenom = max(1, UInt64(tb.denom))

        var mem: UInt64 = 0
        var memSize = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &mem, &memSize, nil, 0)
        self.totalRAMBytes = mem > 0 ? mem : (16 * 1024 * 1024 * 1024)

        var ncpu: Int32 = 8
        var ncpuSize = MemoryLayout<Int32>.size
        sysctlbyname("hw.ncpu", &ncpu, &ncpuSize, nil, 0)
        self.coreCount = max(1, Int(ncpu))

        let img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            ?? NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        img.size = NSSize(width: 20, height: 20)
        self.fallbackIcon = img

        var generics = Set<Data>()
        let probeIcons: [NSImage] = [
            NSWorkspace.shared.icon(forFile: "/__bloodfinder_nonexistent_doc__"),
            NSWorkspace.shared.icon(forFile: "/__bloodfinder_nonexistent__.app"),
            NSWorkspace.shared.icon(forFileType: "public.data"),
            NSWorkspace.shared.icon(forFileType: "com.apple.application-bundle")
        ]
        for pi in probeIcons {
            if let fp = Self.iconFingerprint(pi) {
                generics.insert(fp)
            }
        }
        self.genericIconFingerprints = generics
    }

    private static func iconFingerprint(_ image: NSImage) -> Data? {
        let size = NSSize(width: 16, height: 16)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 16,
            pixelsHigh: 16,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private func isGenericPlaceholderIcon(_ image: NSImage) -> Bool {
        guard let fp = Self.iconFingerprint(image) else { return false }
        return genericIconFingerprints.contains(fp)
    }

    private func machTicksToNs(_ ticks: UInt64) -> UInt64 {
        let (q, r) = ticks.quotientAndRemainder(dividingBy: timebaseDenom)
        return q &* timebaseNumer &+ (r &* timebaseNumer) / timebaseDenom
    }

    private func nowNs() -> UInt64 {
        machTicksToNs(mach_absolute_time())
    }

    func sample() -> SystemSnapshot {
        let now = nowNs()
        let dtNs = prevSampleTime > 0 && now > prevSampleTime ? (now - prevSampleTime) : 0
        prevSampleTime = now

        let (sysCPU, sysUser, sysSys) = sampleSystemCPU()
        let mem = sampleSystemRAM()
        let gpuSys = sampleSystemGPU()
        let perPidGPUNs = samplePerPIDGPUTime()

        let apps = sampleApps(nowNs: now, dtNs: dtNs, perPidGPUNs: perPidGPUNs)

        let ramPct = totalRAMBytes > 0 ? min(100.0, (Double(mem.used) / Double(totalRAMBytes)) * 100.0) : 0
        sampleCount += 1
        if sampleCount <= 2 {
            // Seed history on the second sample (once CPU delta is real) so graphs never show an artificial 0% cliff
            cpuHistory = Array(repeating: sysCPU, count: Self.historyCapacity)
            ramHistory = Array(repeating: ramPct, count: Self.historyCapacity)
            gpuHistory = Array(repeating: gpuSys.device, count: Self.historyCapacity)
        } else {
            cpuHistory.removeFirst()
            cpuHistory.append(sysCPU)
            ramHistory.removeFirst()
            ramHistory.append(ramPct)
            gpuHistory.removeFirst()
            gpuHistory.append(gpuSys.device)
        }

        return SystemSnapshot(
            timestamp: CFAbsoluteTimeGetCurrent(),
            cpuPercent: sysCPU,
            cpuUserPercent: sysUser,
            cpuSystemPercent: sysSys,
            cpuCores: coreCount,
            ramUsedBytes: mem.used,
            ramTotalBytes: totalRAMBytes,
            ramActiveBytes: mem.active,
            ramWiredBytes: mem.wired,
            ramCompressedBytes: mem.compressed,
            ramCachedBytes: mem.cached,
            ramFreeBytes: mem.free,
            ramPressure: mem.pressure,
            gpuPercent: gpuSys.device,
            gpuRendererPercent: gpuSys.renderer,
            gpuTilerPercent: gpuSys.tiler,
            gpuMemoryBytes: gpuSys.memBytes,
            apps: apps,
            cpuHistory: cpuHistory,
            ramHistory: ramHistory,
            gpuHistory: gpuHistory
        )
    }

    // MARK: - System CPU

    private func sampleSystemCPU() -> (total: Double, user: Double, sys: Double) {
        var cpuCount: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &infoArray, &infoCount)
        guard kr == KERN_SUCCESS, let info = infoArray else {
            return (0, 0, 0)
        }
        defer {
            let byteCount = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteCount)
        }

        let count = Int(infoCount)
        var current = [UInt32](repeating: 0, count: count)
        for i in 0..<count {
            current[i] = UInt32(bitPattern: info[i])
        }

        defer { prevSystemCPUTicks = current }

        guard prevSystemCPUTicks.count == count else {
            return (0, 0, 0)
        }

        var userDelta: UInt64 = 0
        var sysDelta: UInt64 = 0
        var idleDelta: UInt64 = 0
        var niceDelta: UInt64 = 0

        let stride = Int(CPU_STATE_MAX)
        for c in 0..<Int(cpuCount) {
            let base = c * stride
            guard base + Int(CPU_STATE_NICE) < count else { break }
            userDelta += UInt64(current[base + Int(CPU_STATE_USER)] &- prevSystemCPUTicks[base + Int(CPU_STATE_USER)])
            sysDelta += UInt64(current[base + Int(CPU_STATE_SYSTEM)] &- prevSystemCPUTicks[base + Int(CPU_STATE_SYSTEM)])
            idleDelta += UInt64(current[base + Int(CPU_STATE_IDLE)] &- prevSystemCPUTicks[base + Int(CPU_STATE_IDLE)])
            niceDelta += UInt64(current[base + Int(CPU_STATE_NICE)] &- prevSystemCPUTicks[base + Int(CPU_STATE_NICE)])
        }

        let total = userDelta + sysDelta + idleDelta + niceDelta
        guard total > 0 else { return (0, 0, 0) }
        let userPct = (Double(userDelta + niceDelta) / Double(total)) * 100.0
        let sysPct = (Double(sysDelta) / Double(total)) * 100.0
        return (min(100.0, userPct + sysPct), userPct, sysPct)
    }

    // MARK: - System RAM

    private func sampleSystemRAM() -> (used: UInt64, active: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, free: UInt64, pressure: MemoryPressureLevel) {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (0, 0, 0, 0, 0, totalRAMBytes, .normal)
        }

        let pageSize = UInt64(vm_kernel_page_size)
        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appMemory = (internalPages > purgeablePages ? (internalPages - purgeablePages) : 0) * pageSize
        let wired = UInt64(vmStats.wire_count) * pageSize
        let compressed = UInt64(vmStats.compressor_page_count) * pageSize
        let cachedFiles = (UInt64(vmStats.external_page_count) + purgeablePages) * pageSize
        let used = min(totalRAMBytes, appMemory + wired + compressed)
        let free = totalRAMBytes > used ? (totalRAMBytes - used) : 0

        var pressureRaw: Int32 = 1
        var pSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &pSize, nil, 0)
        let pressure = MemoryPressureLevel(rawValue: Int(pressureRaw)) ?? .normal

        return (used, appMemory, wired, compressed, cachedFiles, free, pressure)
    }

    // MARK: - System GPU (IOAccelerator PerformanceStatistics)

    private func sampleSystemGPU() -> (device: Double, renderer: Double, tiler: Double, memBytes: UInt64) {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else {
            return (0, 0, 0, 0)
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else { return (0, 0, 0, 0) }
        defer { IOObjectRelease(iterator) }

        var maxDevice: Double = 0
        var maxRenderer: Double = 0
        var maxTiler: Double = 0
        var memBytes: UInt64 = 0

        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any],
               let stats = props["PerformanceStatistics"] as? [String: Any] {
                if let d = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                    maxDevice = max(maxDevice, d)
                }
                if let r = (stats["Renderer Utilization %"] as? NSNumber)?.doubleValue {
                    maxRenderer = max(maxRenderer, r)
                }
                if let t = (stats["Tiler Utilization %"] as? NSNumber)?.doubleValue {
                    maxTiler = max(maxTiler, t)
                }
                if let m = (stats["In use system memory"] as? NSNumber)?.uint64Value {
                    memBytes = max(memBytes, m)
                }
            }
        }
        return (min(100.0, maxDevice), min(100.0, maxRenderer), min(100.0, maxTiler), memBytes)
    }

    // MARK: - Per-PID Apple Silicon GPU Time (AGXDeviceUserClient children of IOAccelerator)

    private func samplePerPIDGPUTime() -> [pid_t: (ns: UInt64, name: String)] {
        var result: [pid_t: (ns: UInt64, name: String)] = [:]
        var accelIter: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else { return result }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &accelIter)
        guard kr == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(accelIter) }

        // AGXDeviceUserClient nodes are direct unregistered children of IOAccelerator in kIOServicePlane.
        while true {
            let accel = IOIteratorNext(accelIter)
            if accel == 0 { break }
            defer { IOObjectRelease(accel) }
            var childIter: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accel, kIOServicePlane, &childIter) == KERN_SUCCESS {
                defer { IOObjectRelease(childIter) }
                while true {
                    let child = IOIteratorNext(childIter)
                    if child == 0 { break }
                    defer { IOObjectRelease(child) }
                    var propsRef: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(child, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let props = propsRef?.takeRetainedValue() as? [String: Any],
                       let creator = props["IOUserClientCreator"] as? String,
                       let usageList = props["AppUsage"] as? [[String: Any]],
                       !usageList.isEmpty,
                       let (pid, cname) = Self.parseCreator(creator) {
                        var sumNs: UInt64 = 0
                        for item in usageList {
                            if let acc = (item["accumulatedGPUTime"] as? NSNumber)?.uint64Value {
                                sumNs &+= acc
                            }
                        }
                        if sumNs > 0 {
                            let prev = result[pid]?.ns ?? 0
                            result[pid] = (prev &+ sumNs, cname)
                        }
                    }
                }
            }
        }
        return result
    }

    private static func parseCreator(_ creator: String) -> (pid_t, String)? {
        guard creator.hasPrefix("pid ") else { return nil }
        let rest = creator.dropFirst(4)
        let digits = rest.prefix { $0.isNumber }
        guard !digits.isEmpty, let v = Int32(digits) else { return nil }
        var name = ""
        if let commaIdx = rest.firstIndex(of: ",") {
            name = rest[rest.index(after: commaIdx)...].trimmingCharacters(in: .whitespaces)
        }
        return (pid_t(v), name)
    }

    // MARK: - Per-App CPU / RAM / GPU Aggregation

    private struct RawProc {
        let pid: pid_t
        let ppid: pid_t
        let name: String
        let path: String
        let cpuNs: UInt64
        let ramBytes: UInt64
    }

    private func sampleApps(nowNs: UInt64, dtNs: UInt64, perPidGPUNs: [pid_t: (ns: UInt64, name: String)]) -> [AppUsageEntry] {
        // Sliding ~1.5s window for AGX accumulatedGPUTime so per-app GPU % stays smooth and never flickers to 0% between Metal flushes
        let gpuBase = gpuWindow.first
        let gpuDtNs: UInt64 = (gpuBase != nil && nowNs > gpuBase!.timeNs) ? (nowNs - gpuBase!.timeNs) : 0
        let baseGPUMap = gpuBase?.data ?? [:]
        // Map running GUI applications from NSWorkspace (gives clean localized names, icons, bundle paths)
        let runningApps = NSWorkspace.shared.runningApplications
        var runningByPID: [pid_t: NSRunningApplication] = [:]
        var runningByBundlePath: [String: NSRunningApplication] = [:]
        for app in runningApps {
            runningByPID[app.processIdentifier] = app
            if let bp = app.bundleURL?.path {
                runningByBundlePath[bp] = app
            }
        }

        // Enumerate all PIDs
        let estCount = proc_listallpids(nil, 0)
        guard estCount > 0 else { return [] }
        let capacity = Int(estCount) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let actualCount = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        let count = min(capacity, max(0, Int(actualCount)))

        var rawProcs: [pid_t: RawProc] = [:]
        rawProcs.reserveCapacity(count)

        var newCPUNs: [pid_t: UInt64] = [:]
        newCPUNs.reserveCapacity(count)

        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }

            var taskInfo = proc_taskallinfo()
            let taskSize = Int32(MemoryLayout<proc_taskallinfo>.stride)
            let ret = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskSize)
            if ret <= 0 { continue }

            let ppid = pid_t(taskInfo.pbsd.pbi_ppid)
            let commName = withUnsafeBytes(of: taskInfo.pbsd.pbi_name) { raw -> String in
                let ptr = raw.bindMemory(to: CChar.self).baseAddress!
                return String(cString: ptr)
            }
            let fallbackName = withUnsafeBytes(of: taskInfo.pbsd.pbi_comm) { raw -> String in
                let ptr = raw.bindMemory(to: CChar.self).baseAddress!
                return String(cString: ptr)
            }
            let name = commName.isEmpty ? fallbackName : commName

            let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let execPath = pathLen > 0 ? String(cString: pathBuf) : ""
            let cleanName = !name.isEmpty ? name : (execPath.isEmpty ? "" : (execPath as NSString).lastPathComponent)
            if cleanName.isEmpty { continue }

            let cpuTicks = taskInfo.ptinfo.pti_total_user &+ taskInfo.ptinfo.pti_total_system
            let cpuNs = machTicksToNs(cpuTicks)
            newCPUNs[pid] = cpuNs

            // Prefer ri_phys_footprint (matches Activity Monitor's Memory column exactly).
            // NOTE: proc_pid_rusage expects the struct address directly rebound to `rusage_info_t?`.
            var ramBytes = taskInfo.ptinfo.pti_resident_size
            var rusage = rusage_info_v4()
            let rRet = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            if rRet == 0 && rusage.ri_phys_footprint > 0 && rusage.ri_phys_footprint <= totalRAMBytes {
                ramBytes = rusage.ri_phys_footprint
            } else if ramBytes > totalRAMBytes {
                ramBytes = 0
            }

            rawProcs[pid] = RawProc(
                pid: pid,
                ppid: ppid,
                name: cleanName,
                path: execPath,
                cpuNs: cpuNs,
                ramBytes: ramBytes
            )
        }

        // Aggregate processes by owning .app bundle or parent GUI app so helper processes
        // (Chrome Renderer, Electron Helper, Safari WebContent, etc.) roll up cleanly!
        struct GroupAcc {
            let key: String
            var name: String
            var bundleID: String?
            var bundlePath: String?
            var pids: [pid_t] = []
            var mainPID: pid_t
            var cpuPercent: Double = 0
            var ramBytes: UInt64 = 0
            var gpuPercent: Double = 0
            var isGUIApp: Bool
            var runningApp: NSRunningApplication?
        }

        var groups: [String: GroupAcc] = [:]

        for (pid, proc) in rawProcs {
            // Compute CPU delta %
            var cpuPct = 0.0
            if dtNs > 0, let prev = prevProcCPUNs[pid], proc.cpuNs >= prev {
                let dCpu = proc.cpuNs - prev
                // Express as % of total system capacity (0..100%) or classic single-core?
                // Activity Monitor shows % of 1 core (up to cores*100%), which can be confusing in a 0-100% bar.
                // Let's compute Activity Monitor-aligned single-core % for exact familiarity, clamped cleanly for bars,
                // OR normalized to system %? Actually Activity Monitor style (e.g. 24.5%) is what macOS users expect,
                // while normalizing by coreCount keeps total <= 100% matching the header CPU %.
                // Wait: normalized to total CPU capacity (divided by coreCount) means if header says 35% CPU,
                // the top apps sum to ~35% — super intuitive! Let's normalize by coreCount so bar & header agree 100%!
                cpuPct = (Double(dCpu) / Double(dtNs)) * 100.0 / Double(coreCount)
            }

            // Compute GPU delta % over sliding window
            var gpuPct = 0.0
            if gpuDtNs > 0, let curGPU = perPidGPUNs[pid]?.ns, let prevGPU = baseGPUMap[pid], curGPU >= prevGPU {
                let dGPU = curGPU - prevGPU
                gpuPct = min(100.0, (Double(dGPU) / Double(gpuDtNs)) * 100.0)
            }

            // Determine owning app group
            let owner = resolveOwner(
                pid: pid,
                proc: proc,
                rawProcs: rawProcs,
                runningByPID: runningByPID,
                runningByBundlePath: runningByBundlePath
            )

            if var acc = groups[owner.key] {
                acc.pids.append(pid)
                acc.cpuPercent += cpuPct
                acc.ramBytes &+= proc.ramBytes
                acc.gpuPercent = min(100.0, acc.gpuPercent + gpuPct)
                if owner.isGUIApp && !acc.isGUIApp {
                    acc.isGUIApp = true
                    acc.runningApp = owner.runningApp
                    acc.mainPID = owner.mainPID
                    acc.name = owner.name
                }
                groups[owner.key] = acc
            } else {
                groups[owner.key] = GroupAcc(
                    key: owner.key,
                    name: owner.name,
                    bundleID: owner.bundleID,
                    bundlePath: owner.bundlePath,
                    pids: [pid],
                    mainPID: owner.mainPID,
                    cpuPercent: cpuPct,
                    ramBytes: proc.ramBytes,
                    gpuPercent: gpuPct,
                    isGUIApp: owner.isGUIApp,
                    runningApp: owner.runningApp
                )
            }
        }

        // Also include system GPU clients not readable via proc_pidinfo (e.g. WindowServer owned by _windowserver)
        if gpuDtNs > 0 {
            for (pid, gpuInfo) in perPidGPUNs where rawProcs[pid] == nil {
                guard let prevGPU = baseGPUMap[pid], gpuInfo.ns >= prevGPU else { continue }
                let dGPU = gpuInfo.ns - prevGPU
                let gpuPct = min(100.0, (Double(dGPU) / Double(gpuDtNs)) * 100.0)
                guard gpuPct >= 0.05, !gpuInfo.name.isEmpty else { continue }
                let key = "gpu:\(gpuInfo.name)"
                if var acc = groups[key] {
                    acc.gpuPercent = min(100.0, acc.gpuPercent + gpuPct)
                    groups[key] = acc
                } else {
                    groups[key] = GroupAcc(
                        key: key,
                        name: gpuInfo.name,
                        bundleID: nil,
                        bundlePath: nil,
                        pids: [pid],
                        mainPID: pid,
                        cpuPercent: 0,
                        ramBytes: 0,
                        gpuPercent: gpuPct,
                        isGUIApp: false,
                        runningApp: nil
                    )
                }
            }
        }

        prevProcCPUNs = newCPUNs
        var nextGPUNs: [pid_t: UInt64] = [:]
        nextGPUNs.reserveCapacity(perPidGPUNs.count)
        for (pid, info) in perPidGPUNs { nextGPUNs[pid] = info.ns }
        gpuWindow.append((timeNs: nowNs, data: nextGPUNs))
        // Keep ~1.8s of history in the sliding window
        let cutoff = nowNs > 1_800_000_000 ? (nowNs - 1_800_000_000) : 0
        while gpuWindow.count > 2 && gpuWindow[1].timeNs < cutoff {
            gpuWindow.removeFirst()
        }

        // Build final AppUsageEntry array
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/"
        var entries: [AppUsageEntry] = []
        entries.reserveCapacity(groups.count)
        for (_, g) in groups {
            // Hide ourselves from the consumer list
            if g.pids.contains(myPID) { continue }
            let trimmedName = g.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedName.isEmpty { continue }
            // Skip tiny zero-impact background daemons to keep list crisp
            if g.ramBytes < 4_000_000 && g.cpuPercent < 0.05 && g.gpuPercent < 0.05 { continue }

            let icon = resolveIcon(key: g.key, name: trimmedName, bundleID: g.bundleID, runningApp: g.runningApp, bundlePath: g.bundlePath, isGUIApp: g.isGUIApp)
            let isProtected = Self.protectedNames.contains(trimmedName)
                || (g.bundleID?.hasPrefix("com.apple.") == true && g.runningApp?.activationPolicy != .regular)
                || (g.bundleID == "com.apple.finder")
                || (g.bundleID == "com.apple.dock")
                || (g.bundleID == "com.apple.SystemUIServer")
                || (g.bundleID == "com.apple.controlcenter")
                || (g.bundleID == "com.apple.loginwindow")
                || (g.bundlePath?.hasPrefix("/System/Library/") == true && g.runningApp?.activationPolicy != .regular)

            let isUserAppBundle = (g.bundlePath?.hasPrefix("/Applications/") == true)
                || (g.bundlePath?.hasPrefix(homeApps) == true)
                || (g.runningApp?.activationPolicy == .regular)
            let canQuit = !isProtected && isUserAppBundle

            entries.append(AppUsageEntry(
                key: g.key,
                name: trimmedName,
                bundleID: g.bundleID,
                bundlePath: g.bundlePath,
                pids: g.pids,
                mainPID: g.mainPID,
                cpuPercent: min(100.0, g.cpuPercent),
                ramBytes: g.ramBytes,
                gpuPercent: min(100.0, g.gpuPercent),
                icon: icon,
                canQuit: canQuit,
                isGUIApp: g.isGUIApp
            ))
        }

        return entries
    }

    private struct ResolvedOwner {
        let key: String
        let name: String
        let bundleID: String?
        let bundlePath: String?
        let mainPID: pid_t
        let isGUIApp: Bool
        let runningApp: NSRunningApplication?
    }

    private func resolveOwner(
        pid: pid_t,
        proc: RawProc,
        rawProcs: [pid_t: RawProc],
        runningByPID: [pid_t: NSRunningApplication],
        runningByBundlePath: [String: NSRunningApplication]
    ) -> ResolvedOwner {
        // 1. Always normalize to outermost .app bundle first so nested helper apps
        // (e.g. `Google Chrome.app/.../Google Chrome Helper.app` or Electron helpers)
        // roll up into the real parent .app and keep its real icon instead of a blank helper icon.
        if let outerAppPath = Self.outerAppBundlePath(from: proc.path) {
            if let app = runningByBundlePath[outerAppPath] {
                let name = app.localizedName ?? Self.appName(from: outerAppPath)
                return ResolvedOwner(key: outerAppPath, name: name, bundleID: app.bundleIdentifier, bundlePath: outerAppPath, mainPID: app.processIdentifier, isGUIApp: true, runningApp: app)
            }
            let directApp = runningByPID[pid]
            let isOuterSelf = directApp?.bundleURL?.path == outerAppPath
            let name = (isOuterSelf ? directApp?.localizedName : nil) ?? Self.appName(from: outerAppPath)
            let bid = isOuterSelf ? directApp?.bundleIdentifier : nil
            return ResolvedOwner(key: outerAppPath, name: name, bundleID: bid, bundlePath: outerAppPath, mainPID: isOuterSelf ? (directApp?.processIdentifier ?? pid) : pid, isGUIApp: isOuterSelf && (directApp?.activationPolicy == .regular), runningApp: isOuterSelf ? directApp : nil)
        }

        // 2. Direct match on an NSRunningApplication (non-.app GUI binary, e.g. debug builds)
        if let app = runningByPID[pid] {
            let bp = app.bundleURL?.path
            if let bp = bp, let outer = Self.outerAppBundlePath(from: bp + "/Contents") {
                if let parentApp = runningByBundlePath[outer] {
                    let name = parentApp.localizedName ?? Self.appName(from: outer)
                    return ResolvedOwner(key: outer, name: name, bundleID: parentApp.bundleIdentifier, bundlePath: outer, mainPID: parentApp.processIdentifier, isGUIApp: true, runningApp: parentApp)
                }
            }
            let key = bp ?? app.bundleIdentifier ?? "pid:\(pid)"
            let name = app.localizedName ?? proc.name
            return ResolvedOwner(key: key, name: name, bundleID: app.bundleIdentifier, bundlePath: bp, mainPID: app.processIdentifier, isGUIApp: app.activationPolicy == .regular, runningApp: app)
        }

        // 3. Walk parent chain up to 4 hops to find a running GUI app parent (e.g. XPC / WebContent / helper subprocess)
        var cursor = proc.ppid
        for _ in 0..<4 {
            if cursor <= 1 { break }
            if let app = runningByPID[cursor] {
                let bp = app.bundleURL?.path
                let normalizedBP = bp.flatMap { Self.outerAppBundlePath(from: $0 + "/Contents") } ?? bp
                if let nbp = normalizedBP, let parentApp = runningByBundlePath[nbp] {
                    let name = parentApp.localizedName ?? Self.appName(from: nbp)
                    return ResolvedOwner(key: nbp, name: name, bundleID: parentApp.bundleIdentifier, bundlePath: nbp, mainPID: parentApp.processIdentifier, isGUIApp: true, runningApp: parentApp)
                }
                let key = normalizedBP ?? app.bundleIdentifier ?? "pid:\(cursor)"
                let name = app.localizedName ?? proc.name
                return ResolvedOwner(key: key, name: name, bundleID: app.bundleIdentifier, bundlePath: normalizedBP, mainPID: app.processIdentifier, isGUIApp: app.activationPolicy == .regular, runningApp: app)
            }
            if let parent = rawProcs[cursor] {
                if let outerAppPath = Self.outerAppBundlePath(from: parent.path), let app = runningByBundlePath[outerAppPath] {
                    let name = app.localizedName ?? Self.appName(from: outerAppPath)
                    return ResolvedOwner(key: outerAppPath, name: name, bundleID: app.bundleIdentifier, bundlePath: outerAppPath, mainPID: app.processIdentifier, isGUIApp: true, runningApp: app)
                }
                cursor = parent.ppid
            } else {
                break
            }
        }

        // 4. Standalone process grouped by name (e.g. WindowServer, node, clang, python3)
        return ResolvedOwner(key: "proc:\(proc.name)", name: proc.name, bundleID: nil, bundlePath: nil, mainPID: pid, isGUIApp: false, runningApp: nil)
    }

    private static func outerAppBundlePath(from execPath: String) -> String? {
        guard !execPath.isEmpty else { return nil }
        // First `.app/` segment is the outermost application bundle (so `Foo.app/Contents/Frameworks/Foo Helper.app/...` maps to `Foo.app`)
        guard let range = execPath.range(of: ".app/") else { return nil }
        let bundlePath = String(execPath[..<range.lowerBound]) + ".app"
        return bundlePath
    }

    private static func appName(from bundlePath: String) -> String {
        let last = (bundlePath as NSString).lastPathComponent
        if last.hasSuffix(".app") {
            return String(last.dropLast(4))
        }
        return last
    }

    private static let knownBundleIDs: [String: String] = [
        "Google Chrome": "com.google.Chrome",
        "Google Chrome Canary": "com.google.Chrome.canary",
        "Safari": "com.apple.Safari",
        "Arc": "company.thebrowser.Browser",
        "Firefox": "org.mozilla.firefox",
        "Brave Browser": "com.brave.Browser",
        "Visual Studio Code": "com.microsoft.VSCode",
        "Cursor": "com.todesktop.230313mzl4w4u92",
        "Claude": "com.anthropic.claudefordesktop",
        "Slack": "com.tinyspeck.slackmacgap",
        "Spotify": "com.spotify.client",
        "Discord": "com.hnc.Discord",
        "Figma": "com.figma.Desktop",
        "Xcode": "com.apple.dt.Xcode",
        "Terminal": "com.apple.Terminal",
        "Ghostty": "com.mitchellh.ghostty"
    ]

    private func resolveIcon(key: String, name: String, bundleID: String?, runningApp: NSRunningApplication?, bundlePath: String?, isGUIApp: Bool) -> NSImage {
        if let cached = iconCache[key] { return cached }
        let fm = FileManager.default
        var img: NSImage?

        func accept(_ candidate: NSImage?) -> NSImage? {
            guard let c = candidate, !isGenericPlaceholderIcon(c) else { return nil }
            return c
        }

        // 1. Existing .app bundle on disk gives the crispest real macOS app icon.
        if let bp = bundlePath, bp.hasSuffix(".app"), fm.fileExists(atPath: bp) {
            img = accept(NSWorkspace.shared.icon(forFile: bp))
        }
        // 2. Regular GUI running application icon (only if not macOS's generic blank sheet/grid)
        if img == nil, let app = runningApp, app.activationPolicy == .regular {
            img = accept(app.icon)
        }
        // 3. Bundle ID lookup (recovers icon even if headless/relocated app path vanished)
        if img == nil, let bid = bundleID ?? Self.knownBundleIDs[name],
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid),
           fm.fileExists(atPath: url.path) {
            img = accept(NSWorkspace.shared.icon(forFile: url.path))
        }
        // 4. Match another running regular app with the exact same localized name
        if img == nil, let matched = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName == name }) {
            img = accept(matched.icon)
        }
        // 5. Standard Applications directories (only for bundle-backed or capitalized GUI names so CLI tools like `claude` don't mismatch)
        if img == nil, (bundlePath != nil || isGUIApp) {
            let sysApp = "/Applications/\(name).app"
            let userApp = fm.homeDirectoryForCurrentUser.path + "/Applications/\(name).app"
            let sysUtil = "/System/Applications/Utilities/\(name).app"
            let sysCore = "/System/Applications/\(name).app"
            for candidate in [sysApp, userApp, sysCore, sysUtil] where fm.fileExists(atPath: candidate) {
                if let accepted = accept(NSWorkspace.shared.icon(forFile: candidate)) {
                    img = accepted
                    break
                }
            }
        }
        // 6. Clean monochrome SF Symbol fallback by process class (never macOS's generic white blank document icon)
        if img == nil {
            let lower = name.lowercased()
            let symName: String
            if name == "WindowServer" {
                symName = "display"
            } else if lower.contains("chrome") || lower.contains("safari") || lower.contains("firefox") || lower.contains("browser") {
                symName = "globe"
            } else if isGUIApp {
                symName = "app"
            } else if name.hasSuffix("d") || name.hasPrefix("com.apple.") || name.contains("Agent") || name.contains("Service") || lower.contains("spotlight") {
                symName = "gearshape"
            } else {
                symName = "terminal"
            }
            if let sym = NSImage(systemSymbolName: symName, accessibilityDescription: nil) {
                sym.isTemplate = true
                img = sym
            }
        }

        let finalImg = img ?? fallbackIcon
        finalImg.size = NSSize(width: 20, height: 20)
        iconCache[key] = finalImg
        return finalImg
    }
}

// MARK: - Formatting helpers

func formatBytes(_ bytes: UInt64) -> String {
    let kb: Double = 1_000
    let mb: Double = 1_000_000
    let gb: Double = 1_000_000_000
    let tb: Double = 1_000_000_000_000
    let d = Double(bytes)
    if d >= tb { return String(format: "%.1f TB", d / tb) }
    if d >= gb { return String(format: "%.1f GB", d / gb) }
    if d >= mb { return String(format: "%.0f MB", d / mb) }
    if d >= kb { return String(format: "%.0f KB", d / kb) }
    return "\(bytes) B"
}

func formatBytesBinary(_ bytes: UInt64) -> String {
    let gb: Double = 1024 * 1024 * 1024
    let mb: Double = 1024 * 1024
    let d = Double(bytes)
    if d >= gb { return String(format: "%.1f GB", d / gb) }
    if d >= mb { return String(format: "%.0f MB", d / mb) }
    return String(format: "%.0f KB", d / 1024.0)
}

func formatPercent(_ pct: Double) -> String {
    if pct >= 10.0 { return String(format: "%.0f%%", pct) }
    if pct >= 0.1 { return String(format: "%.1f%%", pct) }
    return "0%"
}
