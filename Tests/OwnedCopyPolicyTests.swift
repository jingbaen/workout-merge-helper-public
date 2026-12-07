import XCTest
@testable import WorkoutMergeCore

final class OwnedCopyPolicyTests: XCTestCase {
    func testOnlyOwnTaggedGroupCanBeDeleted() {
        let group = UUID().uuidString
        let inputs: [(String, String?)] = [("helper", group), ("apple.watch", nil), ("apple.watch", group),
                                          ("helper", nil), ("helper", UUID().uuidString)]
        let selected = inputs.enumerated().filter {
            OwnedCopyPolicy.mayDelete(sourceBundle: $0.element.0, sampleGroup: $0.element.1, expectedBundle: "helper", expectedGroup: group)
        }.map(\.offset)
        XCTAssertEqual(selected, [0])
    }
    func testInvalidOrEmptyOwnershipIsRejected() {
        XCTAssertFalse(OwnedCopyPolicy.mayDelete(sourceBundle: "helper", sampleGroup: "invalid", expectedBundle: "helper", expectedGroup: "invalid"))
        let group = UUID().uuidString
        XCTAssertFalse(OwnedCopyPolicy.mayDelete(sourceBundle: "", sampleGroup: group, expectedBundle: "", expectedGroup: group))
    }
}
