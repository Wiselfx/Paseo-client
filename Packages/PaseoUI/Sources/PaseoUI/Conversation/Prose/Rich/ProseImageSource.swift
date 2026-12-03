import PaseoStore

/// What an inline prose image source asks the app to do before any daemon read:
///
/// - `.remote`: the viewer loads it itself (`http(s)`, `data:`, `blob:`);
/// - `.local(path)`: a validated path the image pipeline may read through the daemon;
/// - `.rejected`: a UNC host, a Win32 device namespace or a remote `file:` URI, which must never
///   reach the daemon (f4a6d7841c).
///
/// The classification is a value, so a test can assert the rejected shapes without a workspace
/// descriptor or a controller.
enum ProseImageSource: Equatable {
    case remote
    case local(path: String)
    case rejected

    static func classify(_ source: String) -> ProseImageSource {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = trimmed.lowercased()
        for scheme in ["http://", "https://", "data:", "blob:"]
        where lowercased.hasPrefix(scheme) {
            return .remote
        }
        guard let path = RichLocalSource.validate(source) else { return .rejected }
        return .local(path: path)
    }
}
