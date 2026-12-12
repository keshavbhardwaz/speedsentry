import Foundation

/// A symptom estimate only. Endpoint load, VPNs, Wi-Fi and other traffic can
/// produce the same observations; the app never attributes cause to the ISP.
public enum CongestionAssessment: String, Sendable {
    case insufficientData
    case normal
    case elevatedLatency
    case possibleCongestion

    public static func evaluate(connections: [ConnectionSample], downloads: [Measurement],
                                thresholdMbps: Double, now: Date = Date(), checkInterval: TimeInterval) -> Self {
        let recent = connections.filter { $0.timestamp <= now && now.timeIntervalSince($0.timestamp) <= 3600 }
        guard let latest = recent.last, latest.reachable, let latestLatency = latest.latencyMilliseconds else { return .insufficientData }
        let baseline = Array(recent.dropLast(2).filter { sameNetwork($0.networkContext, latest.networkContext)
            && $0.endpointHost == latest.endpointHost }.suffix(20))
            .compactMap { $0.reachable ? $0.latencyMilliseconds : nil }
        let median = baseline.sorted()
        let reference = median.isEmpty ? 500 : max(250, median[median.count / 2] * 2.5)
        guard let previous = recent.dropLast().last, previous.reachable,
              latest.timestamp.timeIntervalSince(previous.timestamp) <= checkInterval * 1.5 + 30,
              let previousLatency = previous.latencyMilliseconds else { return .insufficientData }
        guard sameNetwork(previous.networkContext, latest.networkContext),
              previous.endpointHost == latest.endpointHost else { return .insufficientData }
        if latestLatency < reference || previousLatency < reference { return .normal }
        guard let download = downloads.last(where: { $0.timestamp <= now && now.timeIntervalSince($0.timestamp) <= max(1800, checkInterval * 2)
            && sameNetwork($0.networkContext, latest.networkContext) }),
              let speed = download.megabitsPerSecond else { return .elevatedLatency }
        return speed < thresholdMbps ? .possibleCongestion : .elevatedLatency
    }
    private static func sameNetwork(_ lhs: NetworkContext?, _ rhs: NetworkContext?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (older?, newer?): return older.hasSameIdentity(as: newer)
        default: return false
        }
    }
}
