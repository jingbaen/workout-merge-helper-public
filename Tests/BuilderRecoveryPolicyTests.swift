import XCTest
@testable import WorkoutMergeCore

final class BuilderRecoveryPolicyTests: XCTestCase {
    private let group = UUID().uuidString
    private let token = UUID().uuidString
    private let bundle = "test.workout.merge"
    func testExactOwnedGroupAndRecoveryTokenMatch() {
        XCTAssertTrue(BuilderRecoveryPolicy.mayRecover(sourceBundle: bundle, sampleGroup: group, marker: token,
            expectedBundle: bundle, expectedGroup: group, expectedMarker: token))
    }
    func testOriginalOrForeignSourceCannotBeRecoveredForDeletion() {
        XCTAssertFalse(BuilderRecoveryPolicy.mayRecover(sourceBundle: "other.source", sampleGroup: group, marker: token,
            expectedBundle: bundle, expectedGroup: group, expectedMarker: token))
    }
    func testDifferentTokenCannotMatchEvenWithSameGroup() {
        XCTAssertFalse(BuilderRecoveryPolicy.mayRecover(sourceBundle: bundle, sampleGroup: group, marker: UUID().uuidString,
            expectedBundle: bundle, expectedGroup: group, expectedMarker: token))
    }
    func testMissingGroupAndMalformedRecoveryTokenAreRejected() {
        XCTAssertFalse(BuilderRecoveryPolicy.mayRecover(sourceBundle: bundle, sampleGroup: nil, marker: token,
            expectedBundle: bundle, expectedGroup: group, expectedMarker: token))
        XCTAssertFalse(BuilderRecoveryPolicy.mayRecover(sourceBundle: bundle, sampleGroup: group, marker: "bad",
            expectedBundle: bundle, expectedGroup: group, expectedMarker: "bad"))
    }
}
