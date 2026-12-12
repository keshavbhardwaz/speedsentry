import XCTest
@testable import SpeedSentryCore

final class LiveMonitoringTests: XCTestCase {
    func testCongestionSchedulingAndReportPrivacy() throws { try LiveMonitoringScenarios.run() }
}
