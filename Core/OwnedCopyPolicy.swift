import Foundation

public enum OwnedCopyPolicy {
    public static func mayDelete(sourceBundle: String, sampleGroup: String?, expectedBundle: String, expectedGroup: String) -> Bool {
        UUID(uuidString: expectedGroup) != nil && !expectedBundle.isEmpty &&
            sourceBundle == expectedBundle && sampleGroup == expectedGroup
    }
}
