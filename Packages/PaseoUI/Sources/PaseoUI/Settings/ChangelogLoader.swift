import Foundation
import Observation

/// The What's new release list, fetched from the repository's CHANGELOG.md.
///
/// The daemon is not involved: the changelog describes the app, a phone reaching a relay already
/// has internet, and routing the notes through a host would make them depend on which host
/// happens to be connected. The document is fetched rather than bundled because the app has to
/// describe a release that shipped after it was built.
@MainActor @Observable
final class ChangelogLoader {
    enum State: Equatable {
        case loading
        case ready([ChangelogRelease])
        case failed
    }

    private(set) var state: State

    private static let url = URL(
        string: "https://raw.githubusercontent.com/getpaseo/paseo/main/CHANGELOG.md")!

    /// Survives close and reopen so the second look paints without a spinner. The raw text is kept
    /// beside the releases so an unchanged revalidation can be dropped: handing back an equal but
    /// new array would re-render every release.
    private static var cachedMarkdown: String?
    private static var cachedReleases: [ChangelogRelease]?

    init() {
        state = Self.cachedReleases.map { State.ready($0) } ?? .loading
    }

    /// Every open refetches, because the whole point of opening it is a release that shipped after
    /// this app started. A previous result stays on screen while that happens, and survives a
    /// failed revalidation.
    func load() async {
        if let cached = Self.cachedReleases { state = .ready(cached) }

        do {
            var request = URLRequest(url: Self.url)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()

            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                let markdown = String(data: data, encoding: .utf8)
            else { throw URLError(.badServerResponse) }

            if Self.cachedMarkdown == markdown {
                if let cached = Self.cachedReleases { state = .ready(cached) }
                return
            }

            let releases = ChangelogParser.parse(markdown)
            guard !releases.isEmpty else { throw URLError(.cannotParseResponse) }
            Self.cachedMarkdown = markdown
            Self.cachedReleases = releases
            state = .ready(releases)
        } catch {
            if Task.isCancelled { return }
            if let cached = Self.cachedReleases {
                state = .ready(cached)
            } else {
                state = .failed
            }
        }
    }

    /// Retry clears the cache so a failed fetch or parse is not served again.
    func retry() async {
        Self.cachedMarkdown = nil
        Self.cachedReleases = nil
        state = .loading
        await load()
    }
}
