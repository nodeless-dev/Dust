import Testing
import Foundation
@testable import DustKit

@Test func tickWrappingAndColdStart() {
    let first = Ticks(busy: UInt32.max - 1, idle: 42)
    #expect(first.load(since: first) == nil)
    #expect(Ticks(busy: 1, idle: 45).load(since: first) == 0.5)
}

@Test func groupByBundleAndParent() throws {
    let app = "/Applications/Example.app"
    let entries: [pid_t: ProcessEntry] = [
        2: .init(id: 2, name: "Example", memory: 10, cpu: 0.2, parent: 1, bundle: app, start: 0, ticks: 0),
        3: .init(id: 3, name: "Helper", memory: 15, cpu: 0.3, parent: 2, bundle: nil, start: 0, ticks: 0),
        4: .init(id: 4, name: "Other", memory: 2, cpu: nil, parent: 1, bundle: nil, start: 0, ticks: 0)
    ]
    let groups = ProcessSampler.group(entries)
    #expect(groups.count == 2)
    let group = try #require(groups.first)
    #expect(group.name == "Example" && group.memory == 25 && group.cpu == 0.5)
}

@Test func liveSampling() async throws {
    let sampler = Sampler()
    let initial = await sampler.sample(detail: false)
    #expect(initial.processes.isEmpty && initial.cpu == nil)
    try await Task.sleep(for: .milliseconds(300))
    let reading = await sampler.sample(detail: true)
    let memory = try #require(reading.memory)
    #expect(memory.total == memory.used + memory.cache + memory.free)
    #expect((0...1).contains(try #require(reading.cpu)))
    #expect(!reading.processes.isEmpty)
    #expect(reading.volume != nil)
    if let power = reading.power { #expect((0...100).contains(power.percent)) }
}
