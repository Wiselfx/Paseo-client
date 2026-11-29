import Foundation

// Bulk close: archive agents and kill terminals in one request. The workspace tab menus use it
// so closing several tabs is one round trip, and a failure of one item never stops the rest.
//
// Source: packages/protocol/src/messages.ts `CloseItemsRequestMessageSchema`,
// `CloseItemsResponseSchema`; packages/server/src/server/session.ts `handleCloseItemsRequest`.
//
// Forward compatibility: extra fields a newer daemon adds are ignored, and a missing result for a
// requested id simply means the daemon did not close that item.

public struct CloseItemsRequest: PaseoRequest {
    public static let type = "close_items_request"
    public static let responseType = "close_items_response"
    public var requestId = ""
    public var agentIds: [String]
    public var terminalIds: [String]

    public init(agentIds: [String] = [], terminalIds: [String] = []) {
        self.agentIds = agentIds
        self.terminalIds = terminalIds
    }

    public struct Response: Decodable, Sendable {
        public var agents: [ArchivedAgent]
        public var terminals: [ClosedTerminal]
        public var requestId: String
    }

    /// One agent the daemon archived. Agents that failed to archive are omitted from the batch
    /// result, so the client closes their tabs without a result (`handleCloseItemsRequest`).
    public struct ArchivedAgent: Decodable, Sendable, Hashable {
        public var agentId: String
        public var archivedAt: String
    }

    /// One terminal the daemon tried to kill, with its own success flag: a batch may close some
    /// terminals and fail others.
    public struct ClosedTerminal: Decodable, Sendable, Hashable {
        public var terminalId: String
        public var success: Bool
    }
}
