import AppKit
import SwiftUI
import Charts
import SpeedSentryCore

@MainActor
final class DashboardModel: ObservableObject {
    @Published var history = HistorySnapshot()
    @Published var insights = InsightsSnapshot()
    @Published var threshold = 20.0
    @Published var wifi = WiFiSignalReading(state: .unavailable)
    @Published var wifiEpisode: WiFiWeakEpisode?
    @Published var signalUnlocked = false
    @Published var healthInterval: TimeInterval = 300
    @Published var monitoringPaused = false
    @Published var isCheckingDownload = false
    @Published var isCheckingUpload = false
    @Published var latestConnection: ConnectionSample?
    @Published var networkName = "Detecting network"
    @Published var congestion: CongestionAssessment = .insufficientData
    @Published var days = 7
    @Published var day = Date()
}

@MainActor
struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    let export: (DailyReport) -> Void
    let check: () -> Void
    let unlockSignal: () -> Void
    private var report: DailyReport { DailyReport(day: model.day, history: model.history, insights: model.insights) }
    var body: some View {
        let end = Date()
        let start = end.addingTimeInterval(-Double(model.days) * 86400)
        let samples = Array(model.history.measurements.filter { $0.timestamp >= start && $0.timestamp <= end }.suffix(1000))
        let uploads = Array(model.insights.uploads.filter { $0.timestamp >= start && $0.timestamp <= end }.suffix(1000))
        let connections = Array(model.insights.connections.filter { $0.timestamp >= start && $0.timestamp <= end }.suffix(1000))
        let ticks = (0...4).map { start.addingTimeInterval(end.timeIntervalSince(start) * Double($0) / 4) }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Your connection, over time").font(.largeTitle.bold())
                        Text("Download history • all times IST").foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("History", selection: $model.days) {
                        Text("24 hours").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                    }.frame(width: 160)
                }
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    HStack(spacing: 8) {
                        Circle().fill(model.monitoringPaused ? Color.gray : Color.green)
                            .frame(width: 9, height: 9)
                            .opacity(model.monitoringPaused ? 0.5 : (Calendar.current.component(.second, from: timeline.date) % 2 == 0 ? 1 : 0.35))
                        Text(model.monitoringPaused ? "Monitoring paused" : "Live monitoring")
                        Text("· \(model.networkName)").foregroundColor(.secondary)
                        Spacer()
                        Text("Health every \(Int(model.healthInterval / 60)) min · updated \(Self.axisClock(timeline.date)) IST")
                            .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        Button("Check now") { check() }.disabled(model.monitoringPaused || model.isCheckingDownload || model.isCheckingUpload)
                    }.padding(12).background(Color.secondary.opacity(0.08)).cornerRadius(10)
                }
                HStack(spacing: 12) {
                    liveMetric("Connection", model.latestConnection.map { $0.reachable ? "Reachable" : "Unreachable" } ?? "Waiting",
                               model.latestConnection?.latencyMilliseconds.map { String(format: "%.0f ms HTTPS", $0) } ?? "Bounded HTTPS check",
                               icon: "network", tint: model.latestConnection.map { $0.reachable ? .green : .red } ?? .secondary)
                    liveMetric("Download", model.isCheckingDownload ? "Checking…" : model.history.measurements.last?.megabitsPerSecond.map { String(format: "%.1f Mbps", $0) } ?? "—",
                               model.history.measurements.last.map { "Checked \(Self.shortIST($0.timestamp))" } ?? "No sample", icon: "arrow.down", tint: .blue)
                    liveMetric("Upload", model.isCheckingUpload ? "Checking…" : model.insights.uploads.last?.megabitsPerSecond.map { String(format: "%.1f Mbps", $0) } ?? "—",
                               model.insights.uploads.last.map { "Checked \(Self.shortIST($0.timestamp))" } ?? "No sample", icon: "arrow.up", tint: .purple)
                    liveMetric("Congestion", congestionTitle(model.congestion), congestionDetail(model.congestion),
                               icon: "waveform.path", tint: model.congestion == .possibleCongestion ? .orange : .secondary)
                }
                if model.signalUnlocked {
                    WiFiSignalCard(reading: model.wifi, warning: model.wifiEpisode != nil && model.wifi.rssiDBm != nil)
                } else {
                    HStack {
                        Image(systemName: "lock.shield").foregroundColor(.secondary)
                        Text("Signal details are locked").foregroundColor(.secondary)
                        Spacer()
                        Button("Administrator unlock…") { unlockSignal() }
                    }.padding(16).background(Color.secondary.opacity(0.08)).cornerRadius(12)
                }
                Text("Congestion is an estimate from two elevated HTTPS response times and a recent low download. It cannot identify whether Wi-Fi, VPN, endpoint, other traffic or ISP caused the change.")
                    .font(.caption).foregroundColor(.secondary)
                if samples.isEmpty { Text("No download samples in this period. Run Check Now to get started.").padding() }
                else {
                    Chart {
                        ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                            if let speed = sample.megabitsPerSecond {
                                LineMark(x: .value("Time (IST)", sample.timestamp), y: .value("Mbps", speed), series: .value("Direction", "Download"))
                                    .foregroundStyle(Color.blue).interpolationMethod(.linear)
                                PointMark(x: .value("Time (IST)", sample.timestamp), y: .value("Download Mbps", speed))
                                    .foregroundStyle(speed < model.threshold ? Color.orange : Color.blue)
                            }
                        }
                        ForEach(Array(uploads.enumerated()), id: \.offset) { _, sample in
                            if let speed = sample.megabitsPerSecond {
                                PointMark(x: .value("Time (IST)", sample.timestamp), y: .value("Upload Mbps", speed))
                                    .foregroundStyle(Color.purple).symbolSize(40)
                            }
                        }
                        RuleMark(y: .value("Current alert threshold", model.threshold)).foregroundStyle(.orange.opacity(0.5))
                            .annotation(position: .top, alignment: .leading) { Text("Current threshold \(model.threshold, specifier: "%.0f") Mbps").font(.caption) }
                    }
                    // Auto-ranging a single timestamp produces a zero-width time
                    // domain and can omit every tick. Keep the selected history
                    // window visible even before a second sample arrives.
                    .chartXScale(domain: start...end)
                    .chartXAxis {
                        AxisMarks(values: ticks) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let date = value.as(Date.self) {
                                    Text(Self.axisTime(date))
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                    }
                    .chartYAxisLabel("Mbps").chartXAxisLabel("Date and time (IST)")
                    .environment(\.timeZone, TimeZone(identifier: "Asia/Kolkata")!)
                    .frame(height: 250)
                    if let latest = samples.last(where: { $0.megabitsPerSecond != nil }) {
                        Text("Latest plotted sample: \(ISTDate.string(latest.timestamp))")
                            .font(.callout.monospacedDigit())
                            .textSelection(.enabled)
                    }
                    Text("Blue: download · Purple: upload · Orange: below current threshold. Lines connect samples; they do not show continuous speed. Unavailable tests have no speed value.").font(.caption).foregroundColor(.secondary)
                }
                Text("Connection response time").font(.title2.bold())
                Chart {
                    ForEach(Array(connections.enumerated()), id: \.offset) { _, sample in
                        if let latency = sample.latencyMilliseconds {
                            LineMark(x: .value("Time (IST)", sample.timestamp), y: .value("HTTPS ms", latency))
                                .foregroundStyle(Color.teal)
                            PointMark(x: .value("Time (IST)", sample.timestamp), y: .value("HTTPS ms", latency))
                                .foregroundStyle(latency >= 500 ? Color.orange : Color.teal)
                        }
                    }
                }.chartXScale(domain: start...end)
                    .chartXAxis {
                        AxisMarks(values: ticks) { value in
                            AxisGridLine(); AxisTick()
                            AxisValueLabel { if let date = value.as(Date.self) { Text(Self.axisTime(date)).multilineTextAlignment(.center) } }
                        }
                    }
                    .chartYAxisLabel("Milliseconds").chartXAxisLabel("Date and time (IST)")
                    .environment(\.timeZone, TimeZone(identifier: "Asia/Kolkata")!)
                    .frame(height: 170)
                Text("This measures an HTTPS request, including DNS, TLS and server response. It is not an ICMP ping or a direct Wi-Fi access point test.")
                    .font(.caption).foregroundColor(.secondary)
                Divider()
                HStack {
                    Text("Daily ISP report").font(.title2.bold())
                    Spacer()
                    DatePicker("Day (IST)", selection: $model.day, in: ...Date(), displayedComponents: .date)
                        .environment(\.timeZone, TimeZone(identifier: "Asia/Kolkata")!)
                        .frame(width: 230)
                    Button("Export report…") { export(report) }
                }
                HStack(spacing: 28) {
                    metric("Minimum Mbps", report.speeds.min())
                    metric("Median Mbps", report.median)
                    metric("Maximum Mbps", report.speeds.max())
                    VStack(alignment: .leading) {
                        Text("Connection checks").foregroundColor(.secondary)
                        Text("\(report.reachableChecks)/\(report.connectionChecks) reachable").font(.title3.monospacedDigit())
                    }
                }
                Text(report.text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Divider()
                Text("Recent speed incidents · network context").font(.title2.bold())
                if model.history.incidents.isEmpty { Text("No speed incidents recorded.").foregroundColor(.secondary) }
                ForEach(Array(model.history.incidents.suffix(30).reversed())) { incident in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(ISTDate.string(incident.startedAt)) · \(incident.kind == .slow ? "Slow download" : "Download unavailable")").font(.headline)
                        Text("At start: \(incident.startNetworkContext?.publicSummary ?? "Network context not recorded")")
                        Text(incident.endedAt.map { "Recovered: \(ISTDate.string($0))" } ?? "Ongoing")
                        if incident.endedAt != nil { Text("At recovery: \(incident.endNetworkContext?.publicSummary ?? "Network context not recorded")") }
                        incidentChanges(start: incident.startedAt, end: incident.endedAt)
                    }.font(.callout).textSelection(.enabled).padding(.vertical, 5)
                }
                Text("Recent connection outages").font(.title2.bold())
                if model.insights.outages.isEmpty { Text("No confirmed connection outages recorded.").foregroundColor(.secondary) }
                ForEach(Array(model.insights.outages.suffix(30).reversed())) { outage in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ISTDate.string(outage.startedAt)).font(.headline)
                        Text(outage.endedAt.map { "\(outage.interrupted ? "Observation ended" : "Recovered"): \(ISTDate.string($0))" } ?? "Ongoing")
                            .foregroundColor(.secondary)
                        Text("At start: \(outage.startNetworkContext?.publicSummary ?? "Network context not recorded")")
                        if outage.endedAt != nil { Text("At end: \(outage.endNetworkContext?.publicSummary ?? "Network context not recorded")") }
                        incidentChanges(start: outage.startedAt, end: outage.endedAt)
                    }.padding(.vertical, 3)
                }
                Text("Network/profile timeline (IST)").font(.title2.bold())
                if let reconnect = model.insights.networkChanges.last(where: { change in
                    change.current.kind == .wifi && change.current.pathAvailable &&
                    change.previous.map { $0.kind != .wifi || !$0.pathAvailable } == true
                }) {
                    Text("Last observed Wi-Fi path return: \(ISTDate.string(reconnect.timestamp))")
                        .font(.callout.monospacedDigit())
                } else {
                    Text("No Wi-Fi path return observed while monitoring.").font(.callout).foregroundColor(.secondary)
                }
                Text("A path return is not proof that the router restarted. Router uptime requires a supported router management API or SNMP.")
                    .font(.caption).foregroundColor(.secondary)
                Text("Observed path and Wi-Fi names help correlate changes; they do not prove the cause. Hidden SSIDs cannot reliably distinguish two Wi-Fi networks. Exports include observed network names.")
                    .font(.caption).foregroundColor(.secondary)
                ForEach(Array(model.insights.networkChanges.filter { $0.timestamp >= start && $0.timestamp <= end }.suffix(100).reversed())) { change in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ISTDate.string(change.timestamp)).font(.headline)
                        Text(change.publicSummary).font(.callout)
                    }.textSelection(.enabled).padding(.vertical, 3)
                }
                Text("Recent uploads").font(.title2.bold())
                ForEach(Array(model.insights.uploads.suffix(10).reversed().enumerated()), id: \.offset) { _, upload in
                    Text("\(ISTDate.string(upload.timestamp)) · \(upload.megabitsPerSecond.map { String(format: "%.2f Mbps", $0) } ?? upload.errorDescription ?? "Unavailable")")
                }
            }.padding(28)
        }.frame(minWidth: 780, minHeight: 580)
    }
    @ViewBuilder private func incidentChanges(start: Date, end: Date?) -> some View {
        let changes = model.insights.networkChanges.filter { $0.timestamp >= start && $0.timestamp <= (end ?? Date()) }
        ForEach(Array(changes.suffix(20))) { change in
            Text("\(ISTDate.string(change.timestamp)) · \(change.publicSummary)").foregroundColor(.secondary)
        }
        if changes.count > 20 { Text("Showing the most recent 20 context events; see the daily report for more.").font(.caption) }
    }
    private static func axisTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        formatter.dateFormat = "dd MMM\nHH:mm"
        return formatter.string(from: date)
    }
    private static func axisClock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
    private static func shortIST(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        formatter.dateFormat = "dd MMM HH:mm 'IST'"
        return formatter.string(from: date)
    }
    private func congestionTitle(_ assessment: CongestionAssessment) -> String {
        switch assessment {
        case .insufficientData: return "Gathering data"
        case .normal: return "No sign detected"
        case .elevatedLatency: return "Latency elevated"
        case .possibleCongestion: return "Possible congestion"
        }
    }
    private func congestionDetail(_ assessment: CongestionAssessment) -> String {
        switch assessment {
        case .insufficientData: return "Needs adjacent checks"
        case .normal: return "Recent response times"
        case .elevatedLatency: return "Check local traffic or endpoint"
        case .possibleCongestion: return "Latency high · download low"
        }
    }
    private func liveMetric(_ title: String, _ value: String, _ detail: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.caption.bold()).foregroundColor(tint)
            Text(value).font(.title3.monospacedDigit().bold()).lineLimit(1).minimumScaleFactor(0.75)
            Text(detail).font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Color.secondary.opacity(0.08)).cornerRadius(12)
    }
    private func metric(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading) {
            Text(title).foregroundColor(.secondary)
            Text(value.map { String(format: "%.1f", $0) } ?? "—").font(.title.monospacedDigit())
        }
    }
}
