import Foundation
import Combine
import IOKit
import IOKit.ps
import Darwin

// MARK: - Snapshot

struct Snapshot {
    var cpu: Double = 0
    var cores: [Double] = []
    var gpu: Double? = nil
    var memUsed: UInt64 = 0
    var memTotal: UInt64 = 0
    var swapUsed: UInt64 = 0
    var pressure: Int = 1          // 1 normal, 2 warning, 4 critical
    var netIn: Double = 0          // bytes/s
    var netOut: Double = 0
    var diskRead: Double = 0       // bytes/s
    var diskWrite: Double = 0
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var battery: Int? = nil
    var charging = false
    var onAC = false
    var load: Double = 0

    var cpuHist: [Double] = []
    var gpuHist: [Double] = []
    var memHist: [Double] = []
    var netInHist: [Double] = []
    var netOutHist: [Double] = []
    var diskRHist: [Double] = []
    var diskWHist: [Double] = []

    static func push(_ a: inout [Double], _ v: Double) {
        a.append(v)
        let cap = SystemMonitor.historyLength
        if a.count > cap { a.removeFirst(a.count - cap) }
    }
}

// MARK: - Monitor (collects system metrics)

final class SystemMonitor: ObservableObject {
    static let historyLength = 60

    @Published private(set) var snapshot = Snapshot()

    private struct CPUTicks { var user, system, idle, nice: UInt32 }

    private let host = mach_host_self()
    private var pageSize: UInt64 = 16384
    private var prevTicks: [CPUTicks] = []
    private var prevNet: [String: (rx: UInt32, tx: UInt32)] = [:]
    private var prevDisk: (r: UInt64, w: UInt64)?
    private var lastTime = ProcessInfo.processInfo.systemUptime
    private var tickCount = 0
    private var timer: Timer?
    /// The free-space lookup asks a system service and can block, so it never runs on the main thread
    private let volumeQueue = DispatchQueue(label: "hud.volume", qos: .utility)
    private var volumeBusy = false

    init() {
        var ps: vm_size_t = 0
        if host_page_size(host, &ps) == KERN_SUCCESS, ps > 0 { pageSize = UInt64(ps) }
        snapshot.memTotal = ProcessInfo.processInfo.physicalMemory
    }

    func start(interval: TimeInterval) {
        timer?.invalidate()
        tick()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common) // keep updating while a menu is open
        timer = t
    }

    var isRunning: Bool { timer != nil }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(now - lastTime, 0.05)
        lastTime = now

        var s = snapshot

        if Demo.isOn {
            snapshot = Demo.snapshot(previous: s, tick: tickCount)
            tickCount += 1
            return
        }
        if let c = sampleCPU() {
            s.cpu = c.total
            s.cores = c.cores
            Snapshot.push(&s.cpuHist, c.total)
        }
        if let g = sampleGPU() {
            s.gpu = g
            Snapshot.push(&s.gpuHist, g)
        }

        sampleMemory(&s)
        let memFrac = s.memTotal > 0 ? Double(s.memUsed) / Double(s.memTotal) : 0
        Snapshot.push(&s.memHist, memFrac)

        let net = sampleNetwork(dt: dt)
        s.netIn = net.rx
        s.netOut = net.tx
        Snapshot.push(&s.netInHist, net.rx)
        Snapshot.push(&s.netOutHist, net.tx)

        let disk = sampleDiskIO(dt: dt)
        s.diskRead = disk.r
        s.diskWrite = disk.w
        Snapshot.push(&s.diskRHist, disk.r)
        Snapshot.push(&s.diskWHist, disk.w)

        var la = [Double](repeating: 0, count: 3)
        if getloadavg(&la, 3) > 0 { s.load = la[0] }

        if tickCount % 10 == 0 {
            sampleVolume()
            sampleBattery(&s)
        }
        tickCount += 1

        snapshot = s
    }

    // CPU: usage from per-core tick deltas
    private func sampleCPU() -> (total: Double, cores: [Double])? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let n = Int(count)
        let stride = Int(CPU_STATE_MAX)
        var ticks: [CPUTicks] = []
        ticks.reserveCapacity(n)
        for i in 0..<n {
            let b = i * stride
            ticks.append(CPUTicks(
                user: UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])))
        }

        let prev = prevTicks
        prevTicks = ticks
        guard prev.count == n else { return nil }

        var cores: [Double] = []
        var busySum: UInt64 = 0, totalSum: UInt64 = 0
        for i in 0..<n {
            let c = ticks[i], p = prev[i]
            let busy = UInt64(c.user &- p.user) + UInt64(c.system &- p.system) + UInt64(c.nice &- p.nice)
            let total = busy + UInt64(c.idle &- p.idle)
            cores.append(total > 0 ? Double(busy) / Double(total) : 0)
            busySum += busy
            totalSum += total
        }
        return (totalSum > 0 ? Double(busySum) / Double(totalSum) : 0, cores)
    }

    // GPU: IOAccelerator PerformanceStatistics (no sudo needed)
    private func sampleGPU() -> Double? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(it) }

        var best: Double?
        var entry = IOIteratorNext(it)
        while entry != 0 {
            if let props = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString,
                                                           kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let u = (props["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, u)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(it)
        }
        return best.map { min(max($0 / 100, 0), 1) }
    }

    // Memory: same as "Memory Used" in Activity Monitor (app memory + wired + compressed)
    private func sampleMemory(_ s: inout Snapshot) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            let app = internalPages > purgeable ? internalPages - purgeable : 0
            s.memUsed = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * pageSize
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            s.swapUsed = swap.xsu_used
        }

        var level: Int32 = 0
        var levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 {
            s.pressure = Int(level)
        }
    }

    // Network: byte-counter deltas of physical interfaces (en*, pdp_ip*), handling 32-bit wraparound.
    private func sampleNetwork(dt: Double) -> (rx: Double, tx: Double) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (0, 0) }
        defer { freeifaddrs(head) }

        var current: [String: (rx: UInt32, tx: UInt32)] = [:]
        var rx: UInt64 = 0, tx: UInt64 = 0
        var cursor = head
        while let p = cursor {
            defer { cursor = p.pointee.ifa_next }
            guard let addr = p.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let raw = p.pointee.ifa_data else { continue }
            let name = String(cString: p.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }

            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            current[name] = (data.ifi_ibytes, data.ifi_obytes)
            if let prev = prevNet[name] {
                rx += UInt64(data.ifi_ibytes &- prev.rx)
                tx += UInt64(data.ifi_obytes &- prev.tx)
            }
        }
        prevNet = current
        return (Double(rx) / dt, Double(tx) / dt)
    }

    // Disk I/O: IOBlockStorageDriver statistics
    private func sampleDiskIO(dt: Double) -> (r: Double, w: Double) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it) == KERN_SUCCESS
        else { return (0, 0) }
        defer { IOObjectRelease(it) }

        var r: UInt64 = 0, w: UInt64 = 0
        var entry = IOIteratorNext(it)
        while entry != 0 {
            if let stats = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString,
                                                           kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                r += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                w += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(it)
        }

        defer { prevDisk = (r, w) }
        guard let p = prevDisk, r >= p.r, w >= p.w else { return (0, 0) }
        return (Double(r - p.r) / dt, Double(w - p.w) / dt)
    }

    private func sampleVolume() {
        guard !volumeBusy else { return }
        volumeBusy = true
        volumeQueue.async { [weak self] in
            let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
            let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
            DispatchQueue.main.async {
                guard let self else { return }
                self.volumeBusy = false
                guard let values else { return }
                self.snapshot.diskTotal = Int64(values.volumeTotalCapacity ?? 0)
                self.snapshot.diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
            }
        }
    }

    private func sampleBattery(_ s: inout Snapshot) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { s.battery = nil; return }

        for src in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = desc[kIOPSCurrentCapacityKey] as? Int,
                  let mx = desc[kIOPSMaxCapacityKey] as? Int, mx > 0 else { continue }
            s.battery = Int((Double(cur) / Double(mx) * 100).rounded())
            s.charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            s.onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return
        }
        s.battery = nil
    }
}
