import Foundation

@main
enum SecurityCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("speedsentry-security-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let historyURL = root.appendingPathComponent("history.json")
        let insightsURL = root.appendingPathComponent("insights.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(HistorySnapshot()).write(to: historyURL)
        try encoder.encode(InsightsSnapshot()).write(to: insightsURL)
        for url in [historyURL, insightsURL] {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        }

        let now = Date()
        let history = try HistoryStore(directoryURL: root, now: { now })
        let insights = try InsightsStore(directoryURL: root, now: { now })
        try expect(mode(root) == 0o700, "existing history directory is private")
        try expect(mode(historyURL) == 0o600, "existing history file is private")
        try expect(mode(insightsURL) == 0o600, "existing insights file is private")

        let suspicious = " \t=HYPERLINK(\"https://example.invalid\",\"click\")"
        try history.record(Measurement(timestamp: now, megabitsPerSecond: nil, bytesReceived: 0,
                                       errorDescription: suspicious), thresholdMbps: 20)
        try history.record(Measurement(timestamp: now.addingTimeInterval(1), megabitsPerSecond: nil, bytesReceived: 0,
                                       errorDescription: "\u{FEFF}\u{200B}@SUM(1,2)"), thresholdMbps: 20)
        try insights.record(ConnectionSample(timestamp: now, latencyMilliseconds: 15, reachable: true))
        try expect(mode(historyURL) == 0o600, "rewritten history file stays private")
        try expect(mode(insightsURL) == 0o600, "rewritten insights file stays private")

        let exportURL = root.appendingPathComponent("history.csv")
        try Data("old".utf8).write(to: exportURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: exportURL.path)
        try history.exportCSV(to: exportURL)
        let csv = try String(contentsOf: exportURL, encoding: .utf8)
        try expect(mode(exportURL) == 0o600, "replaced CSV export is private")
        try expect(csv.contains("\"' \t=HYPERLINK("), "leading whitespace cannot bypass CSV formula protection")
        try expect(csv.contains("\"'\u{FEFF}\u{200B}@SUM(1,2)\""), "format characters cannot bypass CSV formula protection")

        let publicDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("speedsentry-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: publicDirectory) }
        try FileManager.default.createDirectory(at: publicDirectory, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: publicDirectory.path)
        let sharedExport = publicDirectory.appendingPathComponent("history.csv")
        try history.exportCSV(to: sharedExport)
        try expect(mode(sharedExport) == 0o600, "new CSV export stays private in a shared directory")
        let reportURL = publicDirectory.appendingPathComponent("daily-report.txt")
        try PrivateFileStorage.write(Data("private report".utf8), to: reportURL)
        try expect(mode(reportURL) == 0o600, "daily report export stays private in a shared directory")

        let link = FileManager.default.temporaryDirectory
            .appendingPathComponent("speedsentry-link-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: link) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        let acceptedLink = (try? HistoryStore(directoryURL: link, now: { now })) != nil
        try expect(!acceptedLink, "symbolic-link storage directory is rejected")

        let context = NetworkContext(kind: .wifi, interfaceName: "en0\rInjected", ssid: "Home\nFake report line",
                                     profileName: "Default\u{2028}Forged", thresholdMbps: 20)
        let summary = context.publicSummary
        try expect(!summary.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
                   "network names cannot forge report lines")
        print("All 12 security checks passed.")
    }

    private static func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    private static func expect(_ condition: Bool, _ name: String) throws {
        guard condition else { throw NSError(domain: "SpeedSentrySecurityCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: name]) }
        print("PASS \(name)")
    }
}
