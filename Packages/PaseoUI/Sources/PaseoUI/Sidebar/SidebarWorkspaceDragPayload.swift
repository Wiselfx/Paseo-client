#if canImport(UIKit)
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// The payload of a sidebar row's manual-order drag. A dedicated type keeps the drag out of every
/// `String` drop target in the app: the composer would otherwise turn a dragged workspace id into
/// an `@` file mention a workspace drag never meant to create.
struct SidebarWorkspaceDragPayload: Codable, Sendable, Transferable {
    let workspaceId: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .sidebarWorkspaceOrder)
    }
}

extension UTType {
    /// The in-app type of a sidebar reorder drag. It is never exported through Info.plist because
    /// the drag never leaves the app; both sides agree on this identifier.
    static let sidebarWorkspaceOrder = UTType(exportedAs: "com.paseo.sidebar-workspace-order")
}
#endif
