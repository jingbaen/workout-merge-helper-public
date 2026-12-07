import Foundation

public enum BuilderRecoveryPolicy {
    public static func mayRecover(sourceBundle: String?, sampleGroup: String?, marker: String?,
                                  expectedBundle: String, expectedGroup: String, expectedMarker: String) -> Bool {
        guard let sourceBundle else { return false }
        return UUID(uuidString: expectedMarker) != nil && marker == expectedMarker &&
        OwnedCopyPolicy.mayDelete(sourceBundle: sourceBundle, sampleGroup: sampleGroup,
                                 expectedBundle: expectedBundle, expectedGroup: expectedGroup)
    }
}
