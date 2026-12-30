import XCTest
@testable import PostureKit

final class JudgementTests: XCTestCase {
    private let baseline = Reading(faceY: 0.6, faceHeight: 0.3, neck: 0.8)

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

    func testAHeadTiltedDownIsNamed() {
        let straight = HeadTilt(pitch: -5)
        XCTAssertNil(HeadTilt(pitch: -15).issue(from: straight))
        XCTAssertNil(HeadTilt(pitch: 25).issue(from: straight))
        XCTAssertEqual(HeadTilt(pitch: -25).issue(from: straight), .headDown)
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

    func testPluggingTheStudioDisplayTurnsTheWatchOnAndUnpluggingTurnsItOff() {
        XCTAssertEqual(DisplayRule.change(connected: true, known: false), true)
        XCTAssertEqual(DisplayRule.change(connected: false, known: true), false)
        XCTAssertEqual(DisplayRule.change(connected: false, known: nil), false)
    }

    func testAManualChoiceHoldsWhileTheDisplayStaysAsItIs() {
        XCTAssertNil(DisplayRule.change(connected: true, known: true))
        XCTAssertNil(DisplayRule.change(connected: false, known: false))
    }

    func testOnlyTheStudioDisplayCounts() {
        XCTAssertTrue(DisplayRule.isStudioDisplay("Studio Display (2)"))
        XCTAssertFalse(DisplayRule.isStudioDisplay("Built-in Retina Display"))
        XCTAssertFalse(DisplayRule.isStudioDisplay("DELL U2720Q"))
    }
}
