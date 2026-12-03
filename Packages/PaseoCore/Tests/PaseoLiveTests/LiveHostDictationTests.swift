import Foundation
import PaseoProtocol
import PaseoStore
import Testing

/// Dictation round trip through the production sender: PCM fixture → `dictation_stream_*` →
/// final transcript from the daemon's local speech model.
///
/// The workflow enables this test only after the local model has finished downloading
/// (`PASEO_LIVE_TEST_DICTATION=1`). If the model is unavailable the workflow fails the job,
/// unless a manual dispatch sets `allow_missing_dictation=true`.
@MainActor
extension LiveHostSuite {
    @Test(
        "dictation round trip through the local speech model",
        .enabled(if: LiveHost.dictationEnabled))
    func dictationRoundTrip() async throws {
        // Readiness is carried in the handshake's `server_info`; a daemon that finishes
        // reconciling after we connect keeps the stale snapshot. Retry the handshake instead of
        // waiting on a value that will not change.
        var readyHost: LiveHostConnection?
        for _ in 0..<6 {
            let candidate = try await LiveHostConnection.open()
            try await liveHostWait(for: "the session to connect", timeout: .seconds(15)) {
                candidate.session.serverInfo != nil
            }
            if candidate.session.canStartDictation {
                readyHost = candidate
                break
            }
            candidate.close()
            try await Task.sleep(for: .seconds(5))
        }
        let host = try #require(readyHost, "the daemon never reported dictation ready")
        defer { host.close() }

        let fixtureURL = try #require(
            Bundle.module.url(
                forResource: "dictation", withExtension: "pcm", subdirectory: "Fixtures"),
            "dictation fixture is missing from the test bundle")
        let audio = try Data(contentsOf: fixtureURL)
        #expect(audio.count > 0)
        #expect(audio.count % 2 == 0, "fixture is not 16-bit aligned")

        let sender = host.session.makeDictationStreamSender()
        // 2048 frames at 16 kHz = 4096 bytes, the buffer size the app's input tap installs.
        let chunkBytes = 4096
        let chunks = stride(from: 0, to: audio.count, by: chunkBytes).map { offset in
            audio.subdata(in: offset..<min(offset + chunkBytes, audio.count))
        }
        for (index, chunk) in chunks.enumerated() {
            sender.enqueueSegment(chunk.base64EncodedString())
            if index < chunks.count - 1 {
                try await Task.sleep(for: .milliseconds(120))
            }
        }
        #expect(sender.getFinalSeq() == chunks.count - 1)

        let transcript = try await sender.finish()
        let normalized = transcript.lowercased()
        #expect(normalized.contains("quick brown fox"), "transcript: \(transcript)")
        #expect(normalized.contains("lazy dog"), "transcript: \(transcript)")
    }
}
