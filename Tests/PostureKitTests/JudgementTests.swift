import XCTest
@testable import PostureKit

final class JudgementTests: XCTestCase {
    private let baseline = Reading(faceY: 0.6, faceHeight: 0.3, neck: 0.8)
    private let start = Date(timeIntervalSince1970: 0)

    private func issue(_ reading: Reading) -> Issue? { Deviation(reading, from: baseline).issue }

    func testTheBaselineAndSmallMovesAreFine() {
        XCTAssertNil(issue(baseline))
        XCTAssertNil(issue(Reading(faceY: 0.55, faceHeight: 0.33, neck: 0.72)))
    }

    func testLeaningBackIsFine() {
        XCTAssertNil(issue(Reading(faceY: 0.58, faceHeight: 0.22, neck: 0.8)))
    }

    func testEachIssueIsNamed() {
        XCTAssertEqual(issue(Reading(faceY: 0.6, faceHeight: 0.4, neck: 0.8)), .tooClose)
        XCTAssertEqual(issue(Reading(faceY: 0.45, faceHeight: 0.3, neck: 0.8)), .headLow)
        XCTAssertEqual(issue(Reading(faceY: 0.6, faceHeight: 0.3, neck: 0.5)), .neckShort)
    }

    func testMissingShouldersDoNotCount() {
        XCTAssertNil(issue(Reading(faceY: 0.6, faceHeight: 0.3, neck: nil)))
    }

    func testTheMedianIgnoresOneBadFrame() {
        let bad = Reading(faceY: 0.1, faceHeight: 0.9, neck: nil)
        XCTAssertEqual(Reading.median([baseline, bad, baseline]), baseline)
        XCTAssertNil(Reading.median([]))
    }

    func testShouldersSeenOnFewFramesAreDropped() {
        let hidden = Reading(faceY: 0.6, faceHeight: 0.3, neck: nil)
        XCTAssertNil(Reading.median([baseline, hidden, hidden])?.neck)
    }

    func testAnAlertNeedsThreeBadReadingsInARow() {
        var watch = SlouchWatch()
        XCTAssertFalse(watch.record(.headLow, at: start))
        XCTAssertEqual(watch.nextDelay, SlouchWatch.confirmDelay)
        XCTAssertFalse(watch.record(nil, at: start))
        XCTAssertEqual(watch.nextDelay, SlouchWatch.normalDelay)
        XCTAssertFalse(watch.record(.headLow, at: start))
        XCTAssertFalse(watch.record(.headLow, at: start))
        XCTAssertFalse(watch.slouching)
        XCTAssertTrue(watch.record(.headLow, at: start))
        XCTAssertTrue(watch.slouching)
        XCTAssertEqual(watch.nextDelay, SlouchWatch.normalDelay)
    }

    func testTheChosenDelayAppliesExceptWhileSlouching() {
        var watch = SlouchWatch()
        watch.delay = 300
        XCTAssertEqual(watch.nextDelay, 300)
        _ = watch.record(.headLow, at: start)
        XCTAssertEqual(watch.nextDelay, SlouchWatch.confirmDelay)
        for _ in 0..<2 { _ = watch.record(.headLow, at: start) }
        XCTAssertEqual(watch.nextDelay, SlouchWatch.normalDelay)
        _ = watch.record(nil, at: start)
        XCTAssertEqual(watch.nextDelay, 300)
    }

    func testAnAlertIsRepeatedOnlyAfterItsDelay() {
        var watch = SlouchWatch()
        for _ in 0..<3 { _ = watch.record(.headLow, at: start) }
        XCTAssertFalse(watch.record(.headLow, at: start + 299))
        XCTAssertTrue(watch.record(.headLow, at: start + 300))
    }

    func testARelapseAlertsSoonerButNotAtOnce() {
        var watch = SlouchWatch()
        for _ in 0..<3 { _ = watch.record(.headLow, at: start) }
        _ = watch.record(nil, at: start + 10)
        for _ in 0..<2 { _ = watch.record(.headLow, at: start + 20) }
        XCTAssertFalse(watch.record(.headLow, at: start + 30))
        XCTAssertTrue(watch.record(.headLow, at: start + 70))
    }
}
