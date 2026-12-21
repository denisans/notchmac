//
//  SystemStatsManager.swift
//  boringNotch
//
//  Live system statistics (battery details, CPU, GPU, memory, storage)
//  shown in the notch "Stats" tab.
//
//  Sampling only runs while the Stats tab is visible (see `start()` / `stop()`),
//  so it costs nothing when the notch is closed or another tab is open.
//

import Combine
import Darwin
import Foundation
import IOKit
import IOKit.ps

// MARK: - Snapshot models

struct BatteryDetails: Equatable {
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    /// Power flowing into the battery right now, in watts (nil when not charging).
    var chargingWatts: Double?
    /// Rated power of the connected charger, in watts (nil when unplugged).
    var chargerWatts: Int?
    /// Battery health: current full-charge capacity vs. design capacity, 0...100.
    var maxCapacityPercent: Int?
    var cycleCount: Int?
}

enum ThermalLabel: String {
    case cool = "Cool"
    case warm = "Warm"
    case hot = "Hot"
    case critical = "Critical"
}

struct StorageUsage: Equatable {
    var totalBytes: UInt64 = 0
    var freeBytes: UInt64 = 0

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return 1 - Double(freeBytes) / Double(totalBytes)
    }
}

// MARK: - Manager

@MainActor
final class SystemStatsManager: ObservableObject {
    static let shared = SystemStatsManager()

    /// How many samples the sparklines keep (1 sample / second).
    static let historyLength = 60

    // CPU / GPU (0...1)
    @Published private(set) var cpuUsage: Double = 0
    @Published private(set) var gpuUsage: Double = 0
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var gpuAvailable: Bool = true

    // Memory
    @Published private(set) var memoryUsedBytes: UInt64 = 0
    @Published private(set) var memoryTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory

    // Storage
    @Published private(set) var storage = StorageUsage()

    // Battery + thermal
    @Published private(set) var battery = BatteryDetails()
    @Published private(set) var thermal: ThermalLabel = .cool
    /// Average of the chip's die sensors, °C (nil if the Mac doesn't expose them).
    @Published private(set) var chipTemperature: Double?
    /// Battery pack temperature, °C.
    @Published private(set) var batteryTemperature: Double?

    // Network (bytes per second, Wi-Fi / Ethernet / cellular interfaces)
    @Published private(set) var downloadRate: Double = 0
    @Published private(set) var uploadRate: Double = 0
    /// Download rates (bytes/s), newest last; the view scales them to the largest value.
    @Published private(set) var downloadHistory: [Double] = []

    // Static hardware info
    let chipName: String
    let gpuCoreCount: Int?

    private var timer: Timer?
    private var consumers = 0
    private var previousCPUTicks: [[UInt32]] = []
    private var tick = 0
    private var previousNetwork: (bytesIn: UInt64, bytesOut: UInt64, time: Date)?

    private init() {
        chipName = Self.readChipName()
        gpuCoreCount = Self.readGPUCoreCount()
        refresh(includeSlowStats: true)
    }

    // MARK: Lifecycle

    /// Call when a stats view appears. Reference-counted so overlapping views are safe.
    func start() {
        consumers += 1
        guard timer == nil else { return }
        refresh(includeSlowStats: true)
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(includeSlowStats: false) }
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Call when a stats view disappears.
    func stop() {
        consumers = max(0, consumers - 1)
        guard consumers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    // MARK: Sampling

    private func refresh(includeSlowStats: Bool) {
        tick += 1

        if let cpu = Self.readCPU(previous: &previousCPUTicks) {
            cpuUsage = cpu
            cpuHistory = Self.appended(cpuHistory, cpu)
        }

        if let gpu = Self.readGPUUtilization() {
            gpuAvailable = true
            gpuUsage = gpu
            gpuHistory = Self.appended(gpuHistory, gpu)
        } else {
            gpuAvailable = false
        }

        if let used = Self.readMemoryUsed() {
            memoryUsedBytes = used
        }

        let net = Self.readNetworkBytes()
        let now = Date()
        if let prev = previousNetwork, now.timeIntervalSince(prev.time) > 0.2,
            net.bytesIn >= prev.bytesIn, net.bytesOut >= prev.bytesOut  // 32-bit counters can wrap: skip that sample
        {
            let dt = now.timeIntervalSince(prev.time)
            downloadRate = Double(net.bytesIn - prev.bytesIn) / dt
            uploadRate = Double(net.bytesOut - prev.bytesOut) / dt
            var history = downloadHistory
            history.append(downloadRate)
            if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
            downloadHistory = history
        }
        previousNetwork = (net.bytesIn, net.bytesOut, now)

        // Slow-changing values: refresh every 5 s (and on start).
        if includeSlowStats || tick % 5 == 0 {
            storage = Self.readStorage()
            battery = Self.readBattery()
            let temps = TemperatureSensors.read()
            chipTemperature = temps.chip
            batteryTemperature = temps.battery
            thermal = Self.thermalLabel(os: Self.readThermal(), chip: temps.chip, battery: temps.battery)
        }
    }

    /// Total bytes in / out on physical interfaces (en*, pdp_ip*). Loopback and VPN tunnels are
    /// skipped so traffic isn't counted twice.
    private static func readNetworkBytes() -> (bytesIn: UInt64, bytesOut: UInt64) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
        defer { freeifaddrs(head) }
        var bytesIn: UInt64 = 0, bytesOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                let data = ifa.pointee.ifa_data?.assumingMemoryBound(to: if_data.self)
            else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            bytesIn += UInt64(data.pointee.ifi_ibytes)
            bytesOut += UInt64(data.pointee.ifi_obytes)
        }
        return (bytesIn, bytesOut)
    }

    private static func appended(_ history: [Double], _ value: Double) -> [Double] {
        var next = history
        next.append(min(max(value, 0), 1))
        if next.count > historyLength { next.removeFirst(next.count - historyLength) }
        return next
    }

    // MARK: CPU

    private static func readCPU(previous: inout [[UInt32]]) -> Double? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }

        let states = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        current.reserveCapacity(Int(cpuCount))
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * states
            current.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]),
            ])
        }
        defer { previous = current }

        guard previous.count == current.count else { return nil }

        var busy: UInt64 = 0
        var total: UInt64 = 0
        for (now, before) in zip(current, previous) {
            let user = UInt64(now[0] &- before[0])
            let system = UInt64(now[1] &- before[1])
            let idle = UInt64(now[2] &- before[2])
            let nice = UInt64(now[3] &- before[3])
            busy += user + system + nice
            total += user + system + nice + idle
        }
        guard total > 0 else { return nil }
        return Double(busy) / Double(total)
    }

    // MARK: Memory

    /// Approximates Activity Monitor's "Memory Used": app memory + wired + compressed.
    private static func readMemoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let pageSize = UInt64(sysconf(_SC_PAGESIZE))
        let appPages = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
        let pages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * pageSize
    }

    // MARK: Storage

    private static func readStorage() -> StorageUsage {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
            let total = values.volumeTotalCapacity
        else { return StorageUsage() }

        // "Important usage" matches what Finder reports as available (includes purgeable space).
        let free = values.volumeAvailableCapacityForImportantUsage ?? 0
        return StorageUsage(totalBytes: UInt64(total), freeBytes: UInt64(max(free, 0)))
    }

    // MARK: GPU

    /// Reads "Device Utilization %" from the GPU accelerator's IORegistry statistics.
    private static func readGPUUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var best: Double?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            if let stats = IORegistryEntryCreateCFProperty(
                entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                let util = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
            {
                best = max(best ?? 0, util / 100.0)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return best
    }

    private static func readGPUCoreCount() -> Int? {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var cores: Int?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            if let n = IORegistryEntryCreateCFProperty(
                entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            {
                cores = n.intValue
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return cores
    }

    // MARK: Battery

    private static func readBattery() -> BatteryDetails {
        var details = BatteryDetails()

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return details }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard
            IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0)
                == KERN_SUCCESS,
            let props = unmanaged?.takeRetainedValue() as? [String: Any]
        else { return details }

        func int(_ key: String) -> Int? { (props[key] as? NSNumber)?.intValue }
        func bool(_ key: String) -> Bool { (props[key] as? NSNumber)?.boolValue ?? false }

        details.isCharging = bool("IsCharging")
        details.isPluggedIn = bool("ExternalConnected")
        details.cycleCount = int("CycleCount")

        // Power into the battery: voltage (mV) * current (mA). Amperage is signed (negative = draining).
        if details.isCharging, let mV = int("Voltage"), let mA = int("Amperage"), mA > 0 {
            details.chargingWatts = Double(mV) * Double(mA) / 1_000_000.0
        }

        if details.isPluggedIn,
            let adapter = props["AdapterDetails"] as? [String: Any],
            let watts = (adapter["Watts"] as? NSNumber)?.intValue
        {
            details.chargerWatts = watts
        }

        // Health = nominal full-charge capacity / design capacity.
        // Apple Silicon reports these inside the nested "BatteryData" dictionary; older Macs at top level.
        let batteryData = props["BatteryData"] as? [String: Any] ?? [:]
        func capacity(_ key: String) -> Int? {
            (batteryData[key] as? NSNumber)?.intValue ?? int(key)
        }
        if let design = capacity("DesignCapacity"), design > 0,
            let full = capacity("NominalChargeCapacity") ?? capacity("AppleRawMaxCapacity")
        {
            details.maxCapacityPercent = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        }

        return details
    }

    // MARK: Thermal / hardware

    /// How hot the Mac is: by the chip's temperature, raised to what macOS itself reports
    /// when it is throttling (its thermal state).
    private static func thermalLabel(os: ThermalLabel, chip: Double?, battery: Double?) -> ThermalLabel {
        let order: [ThermalLabel] = [.cool, .warm, .hot, .critical]
        var byTemp = ThermalLabel.cool
        if let chip {
            byTemp = chip >= 95 ? .critical : chip >= 80 ? .hot : chip >= 60 ? .warm : .cool
        }
        // A battery pack above 40 °C is already warm, above 45 °C hot.
        var byPack = ThermalLabel.cool
        if let battery { byPack = battery >= 45 ? .hot : battery >= 40 ? .warm : .cool }
        let rank = [os, byTemp, byPack].map { order.firstIndex(of: $0) ?? 0 }.max() ?? 0
        return order[rank]
    }

    private static func readThermal() -> ThermalLabel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .cool
        case .fair: return .warm
        case .serious: return .hot
        case .critical: return .critical
        @unknown default: return .cool
        }
    }

    private static func readChipName() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "CPU" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        let name = String(cString: buffer)
        // "Apple M5" -> "M5"; Intel brand strings are too long, so shorten them.
        if name.hasPrefix("Apple ") { return String(name.dropFirst(6)) }
        if name.contains("Intel") { return "Intel" }
        return name
    }
}

// MARK: - Speed test

/// Runs macOS's built-in `networkQuality` (Apple's speed test servers) on demand.
/// Takes up to ~20 s and transfers a few hundred MB, so it only runs when the user taps it.
@MainActor
final class SpeedTestRunner: ObservableObject {
    static let shared = SpeedTestRunner()

    struct Result: Codable, Equatable {
        var downloadBitsPerSecond: Double
        var uploadBitsPerSecond: Double
        var latencyMs: Double?
        var date: Date
    }

    enum State: Equatable {
        case idle
        case running(since: Date)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var last: Result?

    nonisolated static let maxSeconds = 20
    private static let storageKey = "speedTestLast"
    private var process: Process?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
            let saved = try? JSONDecoder().decode(Result.self, from: data)
        {
            last = saved
        }
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func run() {
        guard !isRunning else { return }
        let tool = URL(fileURLWithPath: "/usr/bin/networkQuality")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else {
            state = .failed("networkQuality not found")
            return
        }
        state = .running(since: Date())
        let process = Process()
        process.executableURL = tool
        process.arguments = ["-c", "-M", String(Self.maxSeconds)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        self.process = process

        Task.detached(priority: .utility) {
            var result: Result?
            var failure = "Speed test failed"
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let down = (json["dl_throughput"] as? NSNumber)?.doubleValue,
                    let up = (json["ul_throughput"] as? NSNumber)?.doubleValue
                {
                    result = Result(
                        downloadBitsPerSecond: down, uploadBitsPerSecond: up,
                        latencyMs: (json["base_rtt"] as? NSNumber)?.doubleValue, date: Date())
                } else if process.terminationStatus != 0 {
                    failure = "No connection?"
                }
            } catch {
                failure = "Couldn't start the test"
            }
            await MainActor.run {
                self.process = nil
                if let result {
                    self.last = result
                    self.state = .idle
                    if let data = try? JSONEncoder().encode(result) {
                        UserDefaults.standard.set(data, forKey: Self.storageKey)
                    }
                } else {
                    self.state = .failed(failure)
                }
            }
        }
    }

    /// 127_285_784 -> "127 Mbps", 950_000 -> "0.9 Mbps", 1_200_000_000 -> "1.2 Gbps"
    nonisolated static func format(_ bitsPerSecond: Double) -> String {
        let mbps = bitsPerSecond / 1_000_000
        if mbps >= 1000 { return String(format: "%.1f Gbps", mbps / 1000) }
        if mbps >= 10 { return "\(Int(mbps.rounded())) Mbps" }
        return String(format: "%.1f Mbps", mbps)
    }
}


// MARK: - Temperature sensors (notchmac)

/// Reads the Mac's temperature sensors through the HID event system (what Apple Silicon
/// exposes without admin rights). The functions are looked up at run time; if any is missing,
/// there's just no temperature.
enum TemperatureSensors {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloat = @convention(c) (AnyObject, Int32) -> Double

    private struct API {
        let create: Create, setMatching: SetMatching, copyServices: CopyServices
        let copyProperty: CopyProperty, copyEvent: CopyEvent, getFloat: GetFloat
    }

    private static let api: API? = {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: type)
        }
        guard let a = sym("IOHIDEventSystemClientCreate", Create.self),
              let b = sym("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let c = sym("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let d = sym("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let e = sym("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let f = sym("IOHIDEventGetFloatValue", GetFloat.self) else { return nil }
        return API(create: a, setMatching: b, copyServices: c, copyProperty: d, copyEvent: e, getFloat: f)
    }()

    private static let temperatureEvent: Int64 = 15

    static func read() -> (chip: Double?, battery: Double?) {
        guard let api, let client = api.create(kCFAllocatorDefault)?.takeRetainedValue() else { return (nil, nil) }
        // Apple vendor page, temperature sensor usage.
        _ = api.setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = api.copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return (nil, nil) }
        var die: [Double] = [], pack: [Double] = []
        for service in services {
            guard let name = api.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = api.copyEvent(service, temperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let value = api.getFloat(event, Int32(temperatureEvent << 16))
            guard value > 0, value < 150 else { continue }
            let lower = name.lowercased()
            if lower.contains("tdie") { die.append(value) }
            else if lower.contains("battery") { pack.append(value) }
        }
        func avg(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        return (avg(die), avg(pack))
    }
}
