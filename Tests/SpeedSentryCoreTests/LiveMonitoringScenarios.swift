import Foundation
#if canImport(SpeedSentryCore)
@testable import SpeedSentryCore
#endif

enum LiveMonitoringScenarios {
    struct Failure: Error, CustomStringConvertible { let description: String }
    static func run() throws {
        var count = 0
        func expect(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else { throw Failure(description: label) }
            count += 1; print("PASS \(label)")
        }
        let now = ISO8601DateFormatter().date(from: "2026-12-12T07:00:00Z")!
        let wifi = NetworkContext(kind: .wifi, interfaceName: "en0", ssid: "Test Network", rssiDBm: -81)
        let other = NetworkContext(kind: .wifi, interfaceName: "en0", ssid: "Other Network", rssiDBm: -48)
        func check(_ offset: Double, _ latency: Double, _ context: NetworkContext = wifi,
                   _ host: String? = nil) -> ConnectionSample {
            ConnectionSample(timestamp: now.addingTimeInterval(offset), latencyMilliseconds: latency,
                             reachable: true, networkContext: context, endpointHost: host)
        }
        let slow = Measurement(timestamp: now.addingTimeInterval(-60), megabitsPerSecond: 12,
                               bytesReceived: 8_388_608, errorDescription: nil, networkContext: wifi)
        let fast = Measurement(timestamp: now.addingTimeInterval(-60), megabitsPerSecond: 90,
                               bytesReceived: 8_388_608, errorDescription: nil, networkContext: wifi)
        let healthy = [check(-900, 50), check(-600, 55), check(-300, 60), check(0, 65)]
        try expect(CongestionAssessment.evaluate(connections: healthy, downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .normal, "normal latency does not claim congestion")
        let high = [check(-900, 50), check(-600, 55), check(-300, 600), check(0, 650)]
        try expect(CongestionAssessment.evaluate(connections: high, downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .possibleCongestion, "two high checks plus low speed yield possible congestion")
        try expect(CongestionAssessment.evaluate(connections: high, downloads: [fast], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .elevatedLatency, "fast speed prevents congestion label")
        let otherSpeed = Measurement(timestamp: slow.timestamp, megabitsPerSecond: 12,
                                     bytesReceived: slow.bytesReceived, errorDescription: nil, networkContext: other)
        try expect(CongestionAssessment.evaluate(connections: high, downloads: [otherSpeed], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .elevatedLatency, "slow speed on another network cannot imply congestion here")
        try expect(CongestionAssessment.evaluate(connections: high, downloads: [], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .elevatedLatency, "missing speed reports latency only")
        let switched = [check(-900, 50), check(-600, 55), check(-300, 600), check(0, 650, other)]
        try expect(CongestionAssessment.evaluate(connections: switched, downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .insufficientData, "network switch prevents combining checks")
        let fallback = [check(-900, 50), check(-600, 55), check(-300, 600, wifi, "speed.cloudflare.com"),
                        check(0, 650, wifi, "www.apple.com")]
        try expect(CongestionAssessment.evaluate(connections: fallback, downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .insufficientData, "different HTTP endpoints are not compared")
        try expect(CongestionAssessment.evaluate(connections: [check(-300, 600), check(0, 650)], downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .possibleCongestion, "absolute fallback handles no baseline")
        try expect(CongestionAssessment.evaluate(connections: [check(-900, 600), check(0, 650)], downloads: [slow], thresholdMbps: 20,
                   now: now, checkInterval: 300) == .insufficientData, "distant checks are not adjacent")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let insights = try InsightsStore(directoryURL: root.appendingPathComponent("five-minute"), now: { now })
        insights.maximumAdjacentCheckGap = 480
        _ = try insights.record(ConnectionSample(timestamp: now.addingTimeInterval(-300), latencyMilliseconds: nil,
                                                  reachable: false, networkContext: wifi))
        _ = try insights.record(ConnectionSample(timestamp: now, latencyMilliseconds: nil,
                                                  reachable: false, networkContext: wifi))
        try expect(insights.snapshot.outages.count == 1, "five-minute adjacent failures open an outage")
        let late = try InsightsStore(directoryURL: root.appendingPathComponent("gap"), now: { now })
        late.maximumAdjacentCheckGap = 480
        _ = try late.record(ConnectionSample(timestamp: now.addingTimeInterval(-600), latencyMilliseconds: nil,
                                              reachable: false, networkContext: wifi))
        _ = try late.record(ConnectionSample(timestamp: now, latencyMilliseconds: nil,
                                              reachable: false, networkContext: wifi))
        try expect(late.snapshot.outages.isEmpty, "missing checks do not create an outage")

        let history = try HistoryStore(directoryURL: root.appendingPathComponent("export"), now: { now })
        _ = try history.record(slow, thresholdMbps: 20)
        let csvURL = root.appendingPathComponent("history.csv")
        try history.exportCSV(to: csvURL, networkChanges: [NetworkChange(timestamp: now,
                               previous: wifi, current: other)])
        let csv = try String(contentsOf: csvURL, encoding: .utf8)
        let report = DailyReport(day: now, history: history.history, insights: InsightsSnapshot(), now: now).text
        try expect(!csv.contains("-81 dBm") && !csv.contains("-48 dBm") && !csv.contains("dBm"), "CSV never exports signal strength")
        try expect(!report.contains("-81 dBm") && !report.contains("dBm"), "daily report never includes signal strength")
        try expect(wifi.publicSummary.contains("Test Network") && !wifi.publicSummary.contains("dBm") && !wifi.summary.contains("dBm"),
                   "network summaries keep context without signal")
        print("All \(count) live monitoring checks passed.")
    }
}
