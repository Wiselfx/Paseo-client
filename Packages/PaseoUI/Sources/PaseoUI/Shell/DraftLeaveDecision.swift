#if canImport(UIKit)

/// Whether leaving or replacing the New Agent draft must ask before discarding it
/// (upstream dc66f296da: a New Agent tab with content confirms, an empty one just closes).
public enum DraftLeaveDecision: Equatable {
    case proceed
    case prompt

    /// `hasContent` is the draft's stored input (text or attachments); `isSent` means its
    /// prompt already became an agent, so there is nothing left to keep.
    public init(hasContent: Bool, isSent: Bool) {
        self = hasContent && !isSent ? .prompt : .proceed
    }
}
#endif
