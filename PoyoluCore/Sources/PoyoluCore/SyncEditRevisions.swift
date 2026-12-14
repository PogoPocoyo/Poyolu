import Foundation

public enum SyncEditRevisions {
    /// An acknowledged ID is only settled if its most recent edit is the one sent.
    /// A missing revision represents a pending edit restored from disk.
    public static func remaining(_ pending: Set<String>, sent: Set<String>,
                                 current: [String: UUID], captured: [String: UUID]) -> Set<String> {
        pending.filter { !sent.contains($0) || current[$0] != captured[$0] }
    }
}
