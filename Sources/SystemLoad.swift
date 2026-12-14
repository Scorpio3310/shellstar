import Foundation
import IOKit

/// How hard macOS is pressed for memory: the level the kernel gives as `kern.memorystatus_vm_pressure_level`,
/// which Activity Monitor colours its Memory Pressure graph by.
enum MemoryPressure: Int, Equatable, Sendable {
    case normal = 1, warning = 2, critical = 4

    /// A number the kernel does not use counts as normal.
    init(level: Int) { self = MemoryPressure(rawValue: level) ?? .normal }
}

/// One reading of the Mac's own counters. Every one of them is public API that any process may read,
/// with no privileges and no private framework.
struct LoadSample: Equatable, Sendable {
    /// Each processor's ticks since it started, by state in the kernel's order: user, system, idle, nice.
    var processors: [[UInt32]] = []
    /// How busy the graphics processor says it is, 0 to 100. Nil when no driver says so.
    var gpu: Int? = nil
    /// Memory in use, in bytes. Nil when macOS does not say.
    var used: UInt64? = nil
    /// All the memory the Mac has.
    var total: UInt64 = 0
    var pressure = MemoryPressure.normal

    /// Memory in use as oMLX's menu bar counts it: active, wired and compressed pages. That is close to
    /// Activity Monitor's Memory Used. Pages that only cache files and could be dropped at once are not counted.
    static func used(active: UInt64, wired: UInt64, compressed: UInt64, page: UInt64) -> UInt64 {
        (active + wired + compressed) * page
    }
}

/// The Mac's load as the status bar shows it: whole percents and whole gigabytes. Two values that are
/// equal read the same, so a reading that would not change the text is not handed on.
struct SystemLoad: Equatable, Sendable {
    /// All processors together, 0 to 100. Nil until two readings are a moment apart.
    var cpu: Int? = nil
    var gpu: Int? = nil
    /// Gigabytes in use and in all, in the binary units that oMLX reports memory in.
    var used: Int? = nil
    var total: Int? = nil
    var pressure = MemoryPressure.normal

    /// What the bar shows after `later`. The processors' share is what they did since `earlier`.
    static func reading(_ later: LoadSample, after earlier: LoadSample?) -> SystemLoad {
        var load = SystemLoad(gpu: later.gpu.map { min(100, max(0, $0)) }, pressure: later.pressure)
        if let earlier, let share = busy(from: earlier.processors, to: later.processors) { load.cpu = percent(share) }
        if let used = later.used, later.total > 0 {
            load.used = gigabytes(min(used, later.total))
            load.total = gigabytes(later.total)
        }
        return load
    }
    /// The share of the time that all processors were at work between two readings, 0 to 1. Nil when
    /// there is nothing to compare, as when the number of processors changed.
    static func busy(from earlier: [[UInt32]], to later: [[UInt32]]) -> Double? {
        guard !earlier.isEmpty, earlier.count == later.count else { return nil }
        var working: UInt64 = 0, all: UInt64 = 0
        for (before, after) in zip(earlier, later) where before.count == Int(CPU_STATE_MAX) && after.count == before.count {
            // The kernel's counters are 32 bits wide and wrap after some weeks. A difference taken in
            // the same width is right across one wrap.
            func ticks(_ state: Int32) -> UInt64 { UInt64(after[Int(state)] &- before[Int(state)]) }
            let busy = ticks(CPU_STATE_USER) + ticks(CPU_STATE_SYSTEM) + ticks(CPU_STATE_NICE)
            working += busy
            all += busy + ticks(CPU_STATE_IDLE)
        }
        return all > 0 ? Double(working) / Double(all) : nil
    }
    static func percent(_ share: Double) -> Int { min(100, max(0, Int((share * 100).rounded()))) }
    static func gigabytes(_ bytes: UInt64) -> Int { Int((Double(bytes) / 1073741824).rounded()) }
}

/// Reads the counters of the Mac this runs on. Each reading takes well under a millisecond.
enum LoadReader {
    /// One send right for the whole run: each call of `mach_host_self` adds a reference to it.
    private static let host = mach_host_self()

    static func sample() -> LoadSample {
        LoadSample(processors: processors(), gpu: gpu(), used: used(), total: ProcessInfo.processInfo.physicalMemory,
                   pressure: pressure())
    }
    /// Each processor's ticks by state, from `host_processor_info`. Empty when the kernel does not say.
    static func processors() -> [[UInt32]] {
        var count: natural_t = 0, size: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return [] }
        // The kernel hands over memory of its own, and it is ours to give back.
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(size) * MemoryLayout<integer_t>.stride)) }
        let states = Int(CPU_STATE_MAX)
        guard Int(size) >= Int(count) * states else { return [] }
        return (0 ..< Int(count)).map { cpu in (0 ..< states).map { UInt32(bitPattern: info[cpu * states + $0]) } }
    }
    /// How busy the graphics processor is, from the statistics its driver publishes in the I/O Registry
    /// under `PerformanceStatistics`, as "Device Utilization %". oMLX reads the same. Apple silicon has one
    /// such device; with several the busiest counts. Nil when none says, as in some virtual machines.
    static func gpu() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var busiest: Int?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let statistics = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, nil, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let value = (statistics["Device Utilization %"] as? NSNumber)?.intValue else { continue }
            busiest = max(busiest ?? 0, value)
        }
        return busiest
    }
    /// Memory in use, from `host_statistics64`. See `LoadSample.used`.
    static func used() -> UInt64? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        var page: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS, page > 0 else { return nil }
        return LoadSample.used(active: UInt64(statistics.active_count), wired: UInt64(statistics.wire_count),
                               compressed: UInt64(statistics.compressor_page_count), page: UInt64(page))
    }
    static func pressure() -> MemoryPressure {
        var level: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(level: Int(level))
    }
}

/// Reads the Mac's load once a second for the status bar, while a bar that shows some of it is on
/// screen. There is one for the whole app: every chat's bar shows the same Mac.
@MainActor @Observable
final class LoadMonitor {
    /// What the bar shows. It is replaced only when it would read differently, so that a reading
    /// that changes nothing to the eye does not draw the bar again.
    private(set) var load = SystemLoad()
    /// Whether it reads every second at the moment.
    var running: Bool { timer != nil }
    /// How many readings it has taken, for the checks.
    @ObservationIgnored private(set) var readings = 0
    @ObservationIgnored private let sample: @Sendable () -> LoadSample
    @ObservationIgnored private var last: LoadSample?
    @ObservationIgnored private var timer: Timer?

    static let interval: TimeInterval = 1
    /// A fifth of a second either way, so that macOS can wake the app together with others.
    static let tolerance: TimeInterval = 0.2

    init(sample: @escaping @Sendable () -> LoadSample = { LoadReader.sample() }) {
        self.sample = sample
    }

    /// Starts or stops the readings.
    func run(_ wanted: Bool) {
        if wanted, timer == nil {
            // Memory and the graphics processor are known at once. The processors' share needs a second reading.
            tick()
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = Self.tolerance
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !wanted {
            timer?.invalidate()
            timer = nil
            // A share measured across the pause would be an average over all of it.
            last = nil
        }
    }
    func tick() { take(sample()) }
    /// Takes one reading. Until there are two, the processors' figure of before stands, so that the
    /// bar keeps its shape while it comes back.
    func take(_ reading: LoadSample) {
        readings += 1
        var next = SystemLoad.reading(reading, after: last)
        if last == nil, next.cpu == nil { next.cpu = load.cpu }
        last = reading
        if next != load { load = next }
    }
}
