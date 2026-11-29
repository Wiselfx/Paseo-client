import Foundation
import PaseoProtocol
import Testing

/// GT34: the workspace recovery wire types, after `messages.workspace-recovery.test.ts`.
@Suite struct WorkspaceRecoveryProtocolTests {
    let decoder = JSONDecoder()

    private func inspectPayload(_ json: String) throws -> WorkspaceRecoveryInspectRequest.Response {
        try decoder.decode(
            SessionPayloadEnvelope<WorkspaceRecoveryInspectRequest.Response>.self,
            from: Data(json.utf8)
        ).payload
    }

    @Test func recoverableRecoveryInspectionDecodes() throws {
        let payload = try inspectPayload(
            """
            {"type":"session","message":{"type":"workspace.recovery.inspect.response","payload":{
              "requestId":"inspect-1",
              "state":{
                "kind":"recoverable",
                "workspaceId":"wks_15a1b5630ebaab33",
                "workspaceName":"Codex TDD reproduction",
                "action":"restore",
                "branch":"diagnose-repro-tdd"
              }
            }}}
            """)
        #expect(payload.requestId == "inspect-1")
        guard case .recoverable(let recovery) = payload.state else {
            Issue.record("expected a recoverable state")
            return
        }
        #expect(recovery.workspaceId == "wks_15a1b5630ebaab33")
        #expect(recovery.workspaceName == "Codex TDD reproduction")
        #expect(recovery.action == "restore")
        #expect(recovery.branch == "diagnose-repro-tdd")
    }

    @Test func recoverableWithoutBranchDecodes() throws {
        let payload = try inspectPayload(
            """
            {"type":"session","message":{"type":"workspace.recovery.inspect.response","payload":{
              "requestId":"inspect-2",
              "state":{
                "kind":"recoverable","workspaceId":"wks_1","workspaceName":"Plain",
                "action":"unarchive","branch":null
              }
            }}}
            """)
        guard case .recoverable(let recovery) = payload.state else {
            Issue.record("expected a recoverable state")
            return
        }
        #expect(recovery.branch == nil)
        #expect(recovery.action == "unarchive")
    }

    @Test func unavailableRecoveryInspectionDecodes() throws {
        let payload = try inspectPayload(
            """
            {"type":"session","message":{"type":"workspace.recovery.inspect.response","payload":{
              "requestId":"inspect-3",
              "state":{
                "kind":"unavailable","workspaceId":"wks_1",
                "reason":"workspace_not_archived",
                "message":"This workspace is not archived, but it is unavailable from the host."
              }
            }}}
            """)
        guard case .unavailable(let unavailable) = payload.state else {
            Issue.record("expected an unavailable state")
            return
        }
        #expect(unavailable.reason == "workspace_not_archived")
        #expect(unavailable.message.contains("not archived"))
    }

    @Test func newerActionAndReasonStringsDecode() throws {
        let payload = try inspectPayload(
            """
            {"type":"session","message":{"type":"workspace.recovery.inspect.response","payload":{
              "requestId":"inspect-4",
              "state":{
                "kind":"recoverable","workspaceId":"wks_1","workspaceName":"Feature",
                "action":"repair_from_snapshot","branch":"feature"
              }
            }}}
            """)
        guard case .recoverable(let recovery) = payload.state else {
            Issue.record("expected a recoverable state")
            return
        }
        #expect(recovery.action == "repair_from_snapshot")
    }

    @Test func restoreResponsesDecodeBothOutcomes() throws {
        let outcomes: [(Bool, String?)] = [
            (true, nil), (false, "Project root is missing: /repo"),
        ]
        for (accepted, error) in outcomes {
            let json = """
                {"type":"session","message":{"type":"workspace.recovery.restore.response","payload":{
                  "requestId":"restore-1","workspaceId":"wks_1",
                  "accepted":\(accepted),"error":\(error.map { "\"\($0)\"" } ?? "null")
                }}}
                """
            let payload = try decoder.decode(
                SessionPayloadEnvelope<WorkspaceRecoveryRestoreRequest.Response>.self,
                from: Data(json.utf8)
            ).payload
            #expect(payload.accepted == accepted)
            #expect(payload.error == error)
        }
    }
}
