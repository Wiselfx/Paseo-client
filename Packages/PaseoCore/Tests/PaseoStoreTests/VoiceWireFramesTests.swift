import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Byte-exact proof that our production encoders put the speech fixture on the wire in the
/// shape the daemon accepts. The recorded outbound frames are written to `VOICE_WIRE_OUT` in
/// the rig's frames format; CI validates them with the daemon's own zod schemas and replays the
/// dictation frames against the real host.
@Suite @MainActor
struct VoiceWireFramesTests {
    private static let dictationID = "voice-rescue-dictation"
    private static let segmentBytes = 4096

    private func serverInfo() throws -> ServerInfo {
        try JSONDecoder().decode(ServerInfo.self, from: Data(#"""
            {"serverId":"s","capabilities":{"voice":{
              "dictation":{"enabled":true,"reason":""},
              "voice":{"enabled":true,"reason":""}}}}
            """#.utf8))
    }

    private func encode<M: PaseoOutboundMessage>(_ message: M) throws -> String {
        let data = try JSONEncoder().encode(SessionOutboundEnvelope(message))
        return String(decoding: data, as: UTF8.self)
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        timeout: TimeInterval = 5
    ) async {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func slices(of fixture: Data) -> [Data] {
        stride(from: 0, to: fixture.count, by: Self.segmentBytes).map { start in
            fixture.subdata(in: start..<min(start + Self.segmentBytes, fixture.count))
        }
    }

    @Test func dictationFramesMatchTheDaemonWireFormat() async throws {
        let fixture = try Fixture.voicePCM()
        let parts = slices(of: fixture)
        #expect(parts.count == 31)

        let client = FakeDaemonClient()
        let sender = DictationStreamSender(
            client: client,
            isConnected: { true },
            createDictationId: { Self.dictationID })
        let starting = Task { try await sender.restartStream(reason: "test") }
        await waitUntil {
            client.messages.contains { $0 is DictationStreamStart }
        }
        sender.receive(.ack(dictationId: Self.dictationID, ackSeq: -1))
        try await starting.value

        for part in parts {
            sender.enqueueSegment(part.base64EncodedString())
        }
        await waitUntil {
            client.messages.filter { $0 is DictationStreamChunk }.count == parts.count
        }
        for seq in parts.indices {
            sender.receive(.ack(dictationId: Self.dictationID, ackSeq: seq))
        }

        let finishing = Task { try await sender.finish() }
        await waitUntil {
            client.messages.contains { $0 is DictationStreamFinish }
        }
        sender.receive(.finishAccepted(dictationId: Self.dictationID, timeoutMs: 1_000))
        sender.receive(.final(dictationId: Self.dictationID, text: "fixture final"))
        _ = try await finishing.value

        let messages = client.messages
        let start = try #require(messages.first { $0 is DictationStreamStart } as? DictationStreamStart)
        let chunks = messages.compactMap { $0 as? DictationStreamChunk }
        let finish = try #require(messages.first { $0 is DictationStreamFinish } as? DictationStreamFinish)

        #expect(start.dictationId == Self.dictationID)
        #expect(start.format == DictationWire.pcmFormat)
        #expect(chunks.count == parts.count)
        #expect(finish.finalSeq == parts.count - 1)

        var outbound: [String] = []
        let startData = try JSONSerialization.jsonObject(with: Data(encode(start).utf8))
        let startJSON = try #require(startData as? [String: Any])
        #expect(startJSON["type"] as? String == "session")
        let startMessage = try #require(startJSON["message"] as? [String: Any])
        #expect(startMessage["type"] as? String == "dictation_stream_start")
        #expect(startMessage["dictationId"] as? String == Self.dictationID)
        #expect(startMessage["format"] as? String == "audio/pcm;rate=16000;bits=16")
        #expect(Set(startMessage.keys) == ["type", "dictationId", "format"])
        outbound.append(try encode(start))

        for (index, chunk) in chunks.enumerated() {
            let text = try encode(chunk)
            let rootObject = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let root = try #require(rootObject as? [String: Any])
            #expect(root["type"] as? String == "session")
            let message = try #require(root["message"] as? [String: Any])
            #expect(message["type"] as? String == "dictation_stream_chunk")
            #expect(message["dictationId"] as? String == Self.dictationID)
            #expect(message["seq"] as? Int == index)
            #expect(message["format"] as? String == "audio/pcm;rate=16000;bits=16")
            #expect(Set(message.keys) == ["type", "dictationId", "seq", "audio", "format"])
            let base64 = try #require(message["audio"] as? String)
            #expect(Data(base64Encoded: base64) == parts[index])
            outbound.append(text)
        }

        let finishText = try encode(finish)
        let finishObject = try JSONSerialization.jsonObject(with: Data(finishText.utf8))
        let finishRoot = try #require(finishObject as? [String: Any])
        let finishMessage = try #require(finishRoot["message"] as? [String: Any])
        #expect(finishMessage["type"] as? String == "dictation_stream_finish")
        #expect(finishMessage["dictationId"] as? String == Self.dictationID)
        #expect(finishMessage["finalSeq"] as? Int == parts.count - 1)
        #expect(Set(finishMessage.keys) == ["type", "dictationId", "finalSeq"])
        outbound.append(finishText)

        try writeFrames(outbound, name: "dictation-frames.json")
    }

    @Test func voiceChunksAreOrderedAndMatchTheWireFormat() async throws {
        let fixture = try Fixture.voicePCM()
        let parts = slices(of: fixture)
        let client = FakeDaemonClient()
        client.onSend(SetVoiceModeRequest.self) { _ in
            return try! JSONDecoder().decode(
                SetVoiceModeRequest.Response.self,
                from: Data(#"""
                    {"requestId":"r","enabled":true,"agentId":"agent-1","accepted":true,
                     "error":null}
                    """#.utf8))
        }
        let session = VoiceModeSession(client: client)
        session.serverInfoChanged(try serverInfo())
        #expect(await session.start(agentId: "agent-1"))

        for part in parts {
            session.handleCapturePCM(part)
        }
        await waitUntil {
            client.messages.filter { $0 is VoiceAudioChunk }.count == parts.count
        }

        let chunks = client.messages.compactMap { $0 as? VoiceAudioChunk }
        #expect(chunks.count == parts.count)
        var outbound: [String] = []
        for (index, chunk) in chunks.enumerated() {
            #expect(chunk.format == VoiceWire.pcmMimeType)
            #expect(chunk.isLast == false)
            #expect(Data(base64Encoded: chunk.audio) == parts[index])
            let text = try encode(chunk)
            let rootObject = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let root = try #require(rootObject as? [String: Any])
            #expect(root["type"] as? String == "session")
            let message = try #require(root["message"] as? [String: Any])
            #expect(message["type"] as? String == "voice_audio_chunk")
            #expect(message["format"] as? String == "audio/pcm;rate=16000;bits=16")
            #expect(message["isLast"] as? Bool == false)
            #expect(message["dictationId"] == nil)
            #expect(message["seq"] == nil)
            #expect(Set(message.keys) == ["type", "audio", "format", "isLast"])
            outbound.append(text)
        }
        try writeFrames(outbound, name: "voice-frames.json")
    }

    // MARK: Frames file

    private func writeFrames(_ texts: [String], name: String) throws {
        let directory = ProcessInfo.processInfo.environment["VOICE_WIRE_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("voice-wire")
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        let meta: [String: Any] = [
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "target": "0.0.0.0:6767",
            "url": "ws://127.0.0.1:6767/ws",
            "clientId": "voice-wire-tests",
            "appVersion": "0.1.45",
            "format": "audio/pcm;rate=16000;bits=16",
        ]
        let frames: [[String: Any]] = texts.enumerated().map { index, text in
            [
                "seq": index,
                "direction": "out",
                "at": index * 128,
                "kind": "text",
                "text": text,
            ]
        }
        let root: [String: Any] = ["meta": meta, "frames": frames]
        let data = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(
            to: URL(fileURLWithPath: (directory as NSString).appendingPathComponent(name)))
    }
}
