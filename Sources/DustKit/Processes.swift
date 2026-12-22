import Darwin
import Foundation

package struct ProcessEntry: Sendable, Identifiable {
    package let id: pid_t
    package let name: String
    package let memory: Int64
    package let cpu: Double?
    let parent: pid_t
    let bundle: String?
    let start, ticks: UInt64
}

package struct ProcessGroup: Identifiable, Sendable {
    package let id: String
    package let name: String
    package let bundle: String?
    package let entries: [ProcessEntry]
    package let memory: Int64
    package let cpu: Double?
}

struct ProcessSampler {
    private var previous: [pid_t: ProcessEntry] = [:]
    private var lastTime: UInt64 = 0

    mutating func sample() -> [ProcessGroup] {
        let now = mach_absolute_time()
        let capacity = Int(proc_listallpids(nil, 0)) + 128
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        var current: [pid_t: ProcessEntry] = [:]
        for pid in pids.prefix(max(0, Int(count))) where pid > 0 {
            var usage = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard status == 0 else { continue }
            let ticks = usage.ri_user_time &+ usage.ri_system_time
            let start = usage.ri_proc_start_abstime
            let previousEntry = previous[pid].flatMap { $0.start == start ? $0 : nil }
            let cpu: Double? = previousEntry.flatMap {
                guard now > lastTime, ticks >= $0.ticks else { return nil }
                return Double(ticks - $0.ticks) / Double(now - lastTime)
            }
            var bsd = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: bsd))
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { continue }
            let name: String
            let bundle: String?
            if let previousEntry {
                name = previousEntry.name
                bundle = previousEntry.bundle
            } else {
                var buffer = [CChar](repeating: 0, count: 4096)
                let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
                let path = n > 0 ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : ""
                name = path.isEmpty ? withUnsafeBytes(of: bsd.pbi_comm) {
                    String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
                } : (path as NSString).lastPathComponent
                bundle = path.range(of: ".app/").map { String(path[..<path.index(before: $0.upperBound)]) }
            }
            current[pid] = ProcessEntry(id: pid, name: name, memory: Int64(clamping: usage.ri_phys_footprint), cpu: cpu,
                                        parent: pid_t(bsd.pbi_ppid), bundle: bundle, start: start, ticks: ticks)
        }
        lastTime = now
        previous = current
        return Self.group(current)
    }

    static func group(_ processes: [pid_t: ProcessEntry]) -> [ProcessGroup] {
        var groups: [String: [ProcessEntry]] = [:]
        for entry in processes.values where entry.memory > 0 || (entry.cpu ?? 0) > 0 {
            var root = entry
            for _ in 0..<32 {
                guard root.bundle == nil, root.parent > 1, let parent = processes[root.parent] else { break }
                root = parent
            }
            let key = root.bundle ?? "pid:\(entry.id)"
            groups[key, default: []].append(entry)
        }
        return groups.compactMap { key, processes -> ProcessGroup? in
            let sorted = processes.sorted { $0.memory > $1.memory }
            guard let first = sorted.first else { return nil }
            let bundle = key.hasPrefix("/") ? key : nil
            let name = bundle.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? first.name
            let cpus = sorted.compactMap(\.cpu)
            return ProcessGroup(id: key, name: name, bundle: bundle, entries: sorted,
                                memory: sorted.reduce(0) { $0 + $1.memory }, cpu: cpus.isEmpty ? nil : cpus.reduce(0, +))
        }.sorted { $0.memory > $1.memory }
    }
}
