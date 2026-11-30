/// What a completed New workspace flow produced.
///
/// A chat launch yields an `agentId`. A terminal launch yields the `workspaceId` and
/// `terminalId` so the shell can open that workspace's terminal tab, as upstream's
/// `runCreateTerminalWorkspace` navigates to it. `message` carries a toast line for a partial
/// failure (e.g. the workspace was created but the agent or terminal could not start).
struct NewWorkspaceResult {
    var agentId: String?
    var workspaceId: String?
    var terminalId: String?
    var message: String?
}
