import Foundation
import Darwin
import IOKit.ps

package struct Memory: Sendable {
    package let total, apps, wired, compressed, cache, free: Int64
    package let pressure: Int32?
    package let swap: Int64?
    package var used: Int64 { apps + wired + compressed }
}

package struct Power: Sendable {
    package let percent: Int
    package let charging, plugged: Bool
    package let minutes, cycles, health: Int?
}

package struct Volume: Sendable {
    package var total, available: Int64
    package var used: Int64 { total - available }

    static func sample() -> Volume? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, total > 0, let free = values.volumeAvailableCapacity else { return nil }
        return Volume(total: Int64(total), available: Int64(min(free, total)))
    }
}

package struct Reading: Sendable {
    package var cpu, gpu: Double?
    package var memory: Memory?
    package var power: Power?
    package var volume: Volume?
    package var thermal = ProcessInfo.ThermalState.nominal
    package var processes: [ProcessGroup] = []
    package var chip = ""
    package var cores = ""
    package var date = Date()
    package init() {}
}

struct Ticks {
    var busy, idle: UInt32

    func load(since last: Ticks) -> Double? {
        let work = Double(busy &- last.busy)
        let total = work + Double(idle &- last.idle)
        return total > 0 ? work / total : nil
    }
}

private func integer(_ key: String) -> Int32? {
    var value: Int32 = 0
    var count = MemoryLayout.size(ofValue: value)
    return sysctlbyname(key, &value, &count, nil, 0) == 0 ? value : nil
}

private func string(_ key: String) -> String? {
    var data = [CChar](repeating: 0, count: 256)
    var count = data.count
    guard sysctlbyname(key, &data, &count, nil, 0) == 0 else { return nil }
    return data.withUnsafeBufferPointer { String(validatingCString: $0.baseAddress!) }
}

private func property(_ service: io_service_t, _ name: String) -> Any? {
    IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

package actor Sampler {
    private var lastTicks: Ticks?
    private var last = Reading()
    private var lastSlow = Date.distantPast
    private var processes = ProcessSampler()
    private let chip = string("machdep.cpu.brand_string") ?? "Mac"
    private let cores: String = {
        if let p = integer("hw.perflevel0.physicalcpu"), let e = integer("hw.perflevel1.physicalcpu"),
           string("hw.perflevel0.name") == "Performance", string("hw.perflevel1.name") == "Efficiency" {
            return "\(p) cœurs performance · \(e) efficacité"
        }
        return "\(ProcessInfo.processInfo.activeProcessorCount) cœurs logiques"
    }()

    package init() {}

    package func sample(detail: Bool, refresh: Bool = false) -> Reading {
        var next = Reading()
        next.chip = chip
        next.cores = cores
        next.thermal = ProcessInfo.processInfo.thermalState
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ticks = Self.cpu(host)
        if let ticks, let lastTicks, next.date.timeIntervalSince(last.date) < 32 {
            next.cpu = ticks.load(since: lastTicks)
        }
        lastTicks = ticks
        next.memory = Self.memory(host)
        if detail {
            next.gpu = Self.gpu()
            next.processes = processes.sample()
        } else {
            processes = ProcessSampler()
        }
        if refresh || next.date.timeIntervalSince(lastSlow) >= 30 {
            next.power = Self.power()
            next.volume = Volume.sample()
            lastSlow = next.date
        } else {
            next.volume = last.volume
            next.power = last.power
        }
        last = next
        return next
    }

    private static func cpu(_ host: host_t) -> Ticks? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &load) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = load.cpu_ticks
        return Ticks(busy: t.0 &+ t.1 &+ t.3, idle: t.2)
    }

    private static func memory(_ host: host_t) -> Memory? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Int64(getpagesize())
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        let wired = min(total, Int64(info.wire_count) * page)
        let compressed = min(total - wired, Int64(info.compressor_page_count) * page)
        let internalBytes = max(0, Int64(info.internal_page_count) - Int64(info.purgeable_count)) * page
        let apps = min(total - wired - compressed, internalBytes)
        let remainder = total - wired - compressed - apps
        let free = min(remainder, max(0, Int64(info.free_count) - Int64(info.speculative_count)) * page)
        var swap = xsw_usage()
        var length = MemoryLayout.size(ofValue: swap)
        let ok = sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0
        return Memory(total: total, apps: apps, wired: wired, compressed: compressed,
                      cache: remainder - free, free: free, pressure: integer("kern.memorystatus_vm_pressure_level"),
                      swap: ok ? Int64(swap.xsu_used) : nil)
    }

    private static func gpu() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let stats = property(service, "PerformanceStatistics") as? [String: Any],
              let usage = stats["Device Utilization %"] as? NSNumber, (0...100).contains(usage.doubleValue) else { return nil }
        return usage.doubleValue / 100
    }

    private static func power() -> Power? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = details[kIOPSCurrentCapacityKey] as? Int,
                  let max = details[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = details[kIOPSIsChargingKey] as? Bool == true
            let plugged = details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let time = details[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            var cycles: Int?
            var health: Int?
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                cycles = property(service, "CycleCount") as? Int
                let data = property(service, "BatteryData") as? [String: Any]
                let design = property(service, "DesignCapacity") as? Int ?? data?["DesignCapacity"] as? Int
                let nominal = property(service, "NominalChargeCapacity") as? Int ?? data?["NominalChargeCapacity"] as? Int
                if let design, design > 0, let nominal, nominal > 0 {
                    health = min(100, Int((100 * Double(nominal) / Double(design)).rounded()))
                }
            }
            return Power(percent: min(100, level * 100 / max), charging: charging, plugged: plugged,
                         minutes: time.flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }, cycles: cycles, health: health)
        }
        return nil
    }
}
