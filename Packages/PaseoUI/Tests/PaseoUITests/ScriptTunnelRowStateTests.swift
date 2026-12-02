import Foundation
import PaseoProtocol
import XCTest

@testable import PaseoUI

/// The tunnel row's state mapping, copied from upstream's `ServiceTunnelRows`: when the row
/// appears, and which short line and actions each tunnel state gets. Also checks the link row:
/// a gated daemon's link is only the Direct `localhost:<port>` target even though its legacy
/// proxy fields carry the ready tunnel URL, while 0.17.4 keeps its proxy routes.
///
/// This is a report, not a pass/fail harness: it writes `report.md` / `report.json` to
/// `HARNESS_OUT` so the simulator workflow keeps its numbers, and fails only when the mapping
/// itself is wrong.
final class ScriptTunnelRowStateTests: XCTestCase {
    private struct Row: Encodable {
        let state: String
        let kind: String
        let label: String
        let showsStop: Bool
        let ephemeral: Bool
        let url: String?
    }

    func testTunnelRowStates() throws {
        var rows: [Row] = []

        // Hidden without the gate, for a plain script, a stopped service, or a service with no
        // port to expose.
        XCTAssertNil(state(script: script(), supports: false))
        XCTAssertNil(state(script: script(type: .script)))
        XCTAssertNil(state(script: script(lifecycle: .stopped)))
        XCTAssertNil(state(script: script(port: nil)))

        // No tunnel: the "Tunnel ›" offer row, no stop action.
        let offer = try XCTUnwrap(state(script: script()))
        XCTAssertEqual(offer.kind, .offer)
        XCTAssertEqual(offer.label, "Tunnel")
        XCTAssertFalse(offer.showsStop)
        XCTAssertFalse(offer.isEphemeral)
        rows.append(record("none", offer))

        // An open request in flight: connecting, but nothing to stop yet.
        let opening = try XCTUnwrap(state(script: script(), isOpening: true))
        XCTAssertEqual(opening.kind, .connecting)
        XCTAssertEqual(opening.label, "Connecting...")
        XCTAssertFalse(opening.showsStop)
        rows.append(record("opening", opening))

        // Every tunnel state on the wire.
        let connecting = try XCTUnwrap(state(tunnel: tunnel(state: .connecting)))
        XCTAssertEqual(connecting.kind, .connecting)
        XCTAssertEqual(connecting.label, "Connecting...")
        XCTAssertTrue(connecting.showsStop)
        rows.append(record("connecting", connecting))

        let reconnecting = try XCTUnwrap(state(tunnel: tunnel(state: .reconnecting)))
        XCTAssertEqual(reconnecting.kind, .reconnecting)
        XCTAssertEqual(reconnecting.label, "Reconnecting...")
        XCTAssertTrue(reconnecting.showsStop)
        rows.append(record("reconnecting", reconnecting))

        let ready = try XCTUnwrap(state(tunnel: tunnel(state: .ready)))
        XCTAssertEqual(ready.kind, .ready)
        XCTAssertEqual(ready.label, "demo.trycloudflare.com")
        XCTAssertEqual(ready.url, "https://demo.trycloudflare.com")
        XCTAssertTrue(ready.isEphemeral)
        XCTAssertTrue(ready.showsStop)
        rows.append(record("ready-ephemeral", ready))

        let stable = try XCTUnwrap(
            state(tunnel: tunnel(state: .ready, stability: .stable)))
        XCTAssertEqual(stable.kind, .ready)
        XCTAssertFalse(stable.isEphemeral)
        rows.append(record("ready-stable", stable))

        let failed = try XCTUnwrap(
            state(tunnel: tunnel(state: .error, url: nil, error: "Provider refused the connection")))
        XCTAssertEqual(failed.kind, .failed)
        XCTAssertEqual(failed.label, "Provider refused the connection")
        XCTAssertTrue(failed.isFailure)
        XCTAssertTrue(failed.showsStop)
        rows.append(record("error", failed))

        let bareFailure = try XCTUnwrap(state(tunnel: tunnel(state: .error, url: nil)))
        XCTAssertEqual(bareFailure.label, "Tunnel failed.")
        rows.append(record("error-no-detail", bareFailure))

        // A ready state with no URL cannot be opened yet; it stays the status row.
        let noURL = try XCTUnwrap(state(tunnel: tunnel(state: .ready, url: nil)))
        XCTAssertEqual(noURL.kind, .connecting)
        XCTAssertTrue(noURL.showsStop)
        rows.append(record("ready-no-url", noURL))

        let closed = try XCTUnwrap(state(tunnel: tunnel(state: .closed)))
        XCTAssertEqual(closed.kind, .connecting)
        rows.append(record("closed", closed))

        // The link row: no proxy URLs means only the Direct address.
        let direct = ScriptURLTarget.targets(for: script(port: 3000), supportsTunnels: true)
        XCTAssertEqual(direct.map(\.kind), ["direct"])
        XCTAssertEqual(direct.first?.url, "http://localhost:3000")
        XCTAssertEqual(direct.first?.hostLabel, "localhost:3000")
        XCTAssertEqual(
            ScriptURLTarget.local(for: script(port: 3000), supportsTunnels: true)?.url,
            "http://localhost:3000")

        // A gated daemon fills the legacy proxy fields with the ready tunnel URL for old
        // clients; they must not become link targets or the service's own address.
        let tunnelURL = "https://demo.trycloudflare.com"
        let gated = WorkspaceScript(
            scriptName: "web", type: .service, hostname: "web", port: 3000,
            localProxyUrl: tunnelURL, publicProxyUrl: tunnelURL, proxyUrl: tunnelURL,
            tunnel: tunnel(state: .ready), lifecycle: .running)
        XCTAssertEqual(
            ScriptURLTarget.targets(for: gated, supportsTunnels: true).map(\.kind), ["direct"])
        XCTAssertEqual(
            ScriptURLTarget.targets(for: gated, supportsTunnels: true).first?.url,
            "http://localhost:3000")
        XCTAssertEqual(
            ScriptURLTarget.serviceAddress(for: gated, supportsTunnels: true),
            "http://localhost:3000")

        // 0.17.4 has no tunnels, so its proxy URLs are still the phone-reachable routes.
        let legacy = WorkspaceScript(
            scriptName: "web", type: .service, hostname: "web", port: 3000,
            localProxyUrl: "http://web.paseo.localhost",
            publicProxyUrl: "https://public.example.test", lifecycle: .running)
        XCTAssertEqual(
            ScriptURLTarget.targets(for: legacy, supportsTunnels: false).map(\.kind),
            ["public", "paseo", "direct"])
        XCTAssertEqual(
            ScriptURLTarget.local(for: legacy, supportsTunnels: false)?.url,
            "http://localhost:3000")
        XCTAssertEqual(
            ScriptURLTarget.serviceAddress(for: legacy, supportsTunnels: false),
            "http://web.paseo.localhost")

        // An empty proxy field is not a link; 0.17.4 falls back to the port as before.
        let emptyProxy = WorkspaceScript(
            scriptName: "web", type: .service, hostname: "web", port: 3000,
            localProxyUrl: "", lifecycle: .running)
        XCTAssertEqual(
            ScriptURLTarget.serviceAddress(for: emptyProxy, supportsTunnels: false),
            "http://localhost:3000")

        try writeReport(rows: rows)
    }

    // MARK: Helpers

    private func script(
        type: WorkspaceScriptType = .service,
        lifecycle: WorkspaceScriptLifecycle = .running,
        port: Int? = 3000
    ) -> WorkspaceScript {
        WorkspaceScript(
            scriptName: "web", type: type, hostname: "web", port: port,
            lifecycle: lifecycle)
    }

    private func tunnel(
        state: TunnelExposureState, url: String? = "https://demo.trycloudflare.com",
        stability: TunnelStability? = .ephemeral, error: String? = nil
    ) -> WorkspaceScriptTunnel {
        WorkspaceScriptTunnel(
            exposureId: "service:wks_1:web", providerId: "cloudflared", state: state, url: url,
            stability: stability, detail: nil, error: error)
    }

    private func state(
        script: WorkspaceScript, supports: Bool = true, isOpening: Bool = false
    ) -> ScriptTunnelRowState? {
        ScriptTunnelRowState.resolve(
            script: script, supportsTunnels: supports, isOpening: isOpening)
    }

    private func state(tunnel: WorkspaceScriptTunnel) -> ScriptTunnelRowState? {
        state(
            script: WorkspaceScript(
                scriptName: "web", type: .service, hostname: "web", port: 3000, tunnel: tunnel,
                lifecycle: .running))
    }

    private func record(_ name: String, _ state: ScriptTunnelRowState) -> Row {
        Row(
            state: name, kind: "\(state.kind)", label: state.label,
            showsStop: state.showsStop, ephemeral: state.isEphemeral, url: state.url)
    }

    private func writeReport(rows: [Row]) throws {
        let directory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent(
                "script-tunnel-row-harness")
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)

        var markdown = """
            # Script tunnel row states

            The row appears only for a running service with a port, on a host with
            `features.workspaceScriptTunnels`. The link row is the service's loopback address;
            the tunnel row below it is the state machine. A host with no proxy URLs shows only
            the Direct `http://localhost:<port>` target.

            | tunnel state | row | label | stop | temporary URL |
            |---|---|---|---|---|
            """
        for row in rows {
            markdown +=
                "\n| \(row.state) | \(row.kind) | \(row.label) | \(row.showsStop ? "yes" : "no") "
                + "| \(row.ephemeral ? "yes" : "no") |"
        }
        markdown += "\n"
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(
            to: URL(fileURLWithPath: directory).appendingPathComponent("report.json"))

        print(markdown)
    }
}
