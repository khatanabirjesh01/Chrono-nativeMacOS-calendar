import XCTest
@testable import ChronoCore

/// Standard XCTest suite for Xcode (mirrors ChronoTestRunner for Command Line Tools environments).
final class ChronoTests: XCTestCase {
    func testLayoutEngineProportionalHeightAndColumns() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 22
        let day = Calendar.current.date(from: comps)!

        let e1 = ChronoEvent(eventIdentifier: "1", calendarId: "c", calendarTitle: "Work", accountName: "Google", calendarColor: .defaultBlue, title: "Machine Learning Study", startDate: day.addingTimeInterval(9 * 3600), endDate: day.addingTimeInterval(11 * 3600))
        let e2 = ChronoEvent(eventIdentifier: "2", calendarId: "c", calendarTitle: "Work", accountName: "Google", calendarColor: .defaultGreen, title: "Sync", startDate: day.addingTimeInterval(10 * 3600), endDate: day.addingTimeInterval(11 * 3600))

        let blocks = CalendarLayoutEngine.layoutEvents([e1, e2], for: day, hourHeight: 60)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks.first(where: { $0.event.eventIdentifier == "1" })?.height, 120)
        XCTAssertEqual(blocks.first(where: { $0.event.eventIdentifier == "2" })?.totalColumns, 2)
    }

    func testSnappingIntervals() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 22; comps.hour = 9; comps.minute = 7
        let raw = Calendar.current.date(from: comps)!
        let snapped5 = CalendarLayoutEngine.snap(date: raw, interval: .fiveMinutes)
        XCTAssertEqual(Calendar.current.component(.minute, from: snapped5), 5)
        let snapped15 = CalendarLayoutEngine.snap(date: raw, interval: .fifteenMinutes)
        XCTAssertEqual(Calendar.current.component(.minute, from: snapped15), 0)
    }

    func testGoogleTasksDateOnlyFormatting() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 22; comps.hour = 14; comps.minute = 30
        let date = Calendar.current.date(from: comps)!
        XCTAssertEqual(GoogleTasksProvider.formatGoogleTasksDueDate(date), "2026-12-22T00:00:00.000Z")
    }

    func testPKCEChallengeBase64URL() {
        let verifier = GoogleOAuthClient.generateCodeVerifier()
        let challenge = GoogleOAuthClient.codeChallenge(for: verifier)
        XCTAssertGreaterThanOrEqual(verifier.count, 43)
        XCTAssertFalse(challenge.contains("="))
    }
}
