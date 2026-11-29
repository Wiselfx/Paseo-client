#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI
import UIKit

/// The command center's results, built once per input change (PLAN §RE, R-1): the query is
/// debounced at 100 ms, and workspace activity is folded into one dictionary per agents change so
/// neither a comparator nor a row's status dot ever scans the agent list.
@MainActor @Observable final class SearchModel {
    enum ResultKind: Equatable {
        case agent, workspace, project, file, action, hostEntry, choice, grouping
    }

    /// One flattened row in the results list; carries everything needed to render and act.
    struct Result: Identifiable {
        let id: String
        let kind: ResultKind
        let title: String
        let subtitle: String?
        let symbol: String?
        let dot: StatusDot.State?
        let archived: Bool
        let agent: AgentSnapshot?
        let workspace: WorkspaceDescriptor?
        /// Set on an archived-workspace row; `workspace` is nil because the directory no longer
        /// lists it. Activating the row restores it when the host can, then opens its newest
        /// agent; otherwise it opens that agent directly.
        let archivedWorkspace: ArchivedWorkspace?
        let fileRow: MentionIndexRow?
        let action: CommandAction?
        let hostEntry: HostSwitchEntry?
        /// Set on a `choice` row: what picking it does to the open agent.
        var choice: ChoiceAction? = nil
        /// The choice is already the agent's current value; picking it is a no-op.
        var choiceSelected = false
        /// Set on a `grouping` row: the sidebar grouping mode picking it switches to.
        var groupingTarget: SidebarGrouping? = nil
    }

    /// One query-only choice for the open agent, built from the provider catalogue.
    struct ChoiceGroup {
        let header: String
        let keywords: String
        let choices: [Choice]
    }

    struct Choice: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let symbol: String
        let selected: Bool
        let keywords: String
        let action: ChoiceAction
    }

    enum ChoiceAction: Equatable {
        case model(String)
        case thinking(String)
        case mode(String)
    }

    struct Section: Identifiable {
        var id: String { header }
        let header: String
        let rows: [Result]
    }

    /// A workspace's rolled-up agent state, computed once when the agents change.
    struct WorkspaceActivity {
        var latestActivity: Date = .distantPast
        var isRunning = false
        var needsInput = false
        var failed = false
        var unread = false
    }

    private(set) var sections: [Section] = []
    private(set) var flatRows: [Result] = []

    /// The debounced query the sections were built for.
    private var query = ""
    private var agents: [AgentSnapshot] = []
    private var workspaces: [WorkspaceDescriptor] = []
    private var projects: [WorkspaceProjectDescriptor] = []
    /// Archived workspaces for the current query, newest archive first. Replaced by the sheet
    /// after each debounced host search; empty without a query.
    private var archivedWorkspaces: [ArchivedWorkspace] = []
    /// True when the host matched `archivedWorkspaces` itself, so its typo-tolerant matches stand
    /// even where the row does not locally contain the query. False while a previous query's
    /// results stand in for the next one; those must still match the query on their own.
    private var archivedMatchedByHost = false
    private var files: MentionIndex?
    private var isLoadingFiles = false
    private var actions: [CommandAction] = []
    private var hostEntries: [HostSwitchEntry] = []
    private var hostExpanded = false
    private var choiceGroups: [ChoiceGroup] = []
    private var grouping: SidebarGrouping = .project

    /// Derived lookups, rebuilt with the inputs, never per section build.
    private var activityByWorkspace: [String: WorkspaceActivity] = [:]
    private var recencyByAgent: [String: Date] = [:]
    private var workspaceByID: [String: WorkspaceDescriptor] = [:]
    private var providerLabels: [String: String] = [:]
    /// The workspace whose files are searched; nil when no agent is open.
    private var fileWorkspaceID: String?

    init() {}

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var isLoadingFilesIndex: Bool { isLoadingFiles && (files?.rows.isEmpty ?? true) }

    var noResultsText: String {
        trimmedQuery.isEmpty ? "No recents yet" : "No results for “\(trimmedQuery)”"
    }

    /// New inputs: agents, workspaces, projects, the file index and the action list. Rebuilds the
    /// derived lookups (workspace activity once) and then the sections.
    func update(
        agents: [AgentSnapshot],
        workspaces: [WorkspaceDescriptor],
        projects: [WorkspaceProjectDescriptor],
        archivedWorkspaces: [ArchivedWorkspace],
        archivedMatchedByHost: Bool,
        files: MentionIndex?,
        isLoadingFiles: Bool,
        actions: [CommandAction],
        hostEntries: [HostSwitchEntry],
        hostExpanded: Bool,
        providerLabels: [String: String],
        fileWorkspaceID: String?,
        choiceGroups: [ChoiceGroup] = [],
        grouping: SidebarGrouping = .project
    ) {
        self.agents = agents
        self.workspaces = workspaces
        self.projects = projects
        self.archivedWorkspaces = archivedWorkspaces
        self.archivedMatchedByHost = archivedMatchedByHost
        self.files = files
        self.isLoadingFiles = isLoadingFiles
        self.actions = actions
        self.hostEntries = hostEntries
        self.hostExpanded = hostExpanded
        self.providerLabels = providerLabels
        self.fileWorkspaceID = fileWorkspaceID
        self.choiceGroups = choiceGroups
        self.grouping = grouping
        rebuildLookups()
        rebuild()
    }

    /// Only the actions changed (a menu expand, a capability appeared).
    func updateActions(_ actions: [CommandAction], hostEntries: [HostSwitchEntry], hostExpanded: Bool) {
        self.actions = actions
        self.hostEntries = hostEntries
        self.hostExpanded = hostExpanded
        rebuild()
    }

    func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        rebuild()
    }

    // MARK: Lookups

    /// One pass over the agents: recency by id, and the per-workspace roll-up the dots read.
    private func rebuildLookups() {
        var activity: [String: WorkspaceActivity] = [:]
        var recency: [String: Date] = [:]
        var byID: [String: WorkspaceDescriptor] = [:]
        for workspace in workspaces {
            byID[workspace.id] = workspace
            activity[workspace.id] = WorkspaceActivity()
        }
        for agent in agents {
            let date = Self.recency(agent)
            recency[agent.id] = date
            guard let workspaceId = agent.workspaceId, var entry = activity[workspaceId] else {
                continue
            }
            if date > entry.latestActivity { entry.latestActivity = date }
            if agent.status == .running { entry.isRunning = true }
            if agent.attention == .permission { entry.needsInput = true }
            if agent.attention == .error || agent.status == .error { entry.failed = true }
            if agent.attention == .finished { entry.unread = true }
            activity[workspaceId] = entry
        }
        activityByWorkspace = activity
        recencyByAgent = recency
        workspaceByID = byID
    }

    // MARK: Build

    private func rebuild() {
        var out: [Section] = []
        let agentRows = buildAgentRows()
        if !agentRows.isEmpty {
            // An empty query shows the same rows under "Recents".
            out.append(Section(header: trimmedQuery.isEmpty ? "Recents" : "Agents", rows: agentRows))
        }
        let workspaceRows = buildWorkspaceRows() + buildArchivedWorkspaceRows()
        if !workspaceRows.isEmpty { out.append(Section(header: "Workspaces", rows: workspaceRows)) }
        let projectRows = buildProjectRows()
        if !projectRows.isEmpty { out.append(Section(header: "Projects", rows: projectRows)) }
        let fileRows = buildFileRows()
        if !fileRows.isEmpty {
            out.append(
                Section(
                    header: isLoadingFilesIndex ? "Files (indexing…)" : "Files", rows: fileRows))
        }
        let actionRows = buildActionRows()
        if !actionRows.isEmpty { out.append(Section(header: "Actions", rows: actionRows)) }
        out.append(contentsOf: buildChoiceSections())
        sections = out
        flatRows = out.flatMap(\.rows)
    }

    private func buildAgentRows() -> [Result] {
        let q = trimmedQuery
        if q.isEmpty {
            return agents
                .sorted { recency($0) > recency($1) }
                .prefix(8)
                .map(agentRow)
        }
        let scored: [(score: Int, agent: AgentSnapshot)] = agents.compactMap { agent in
            let title = Self.title(for: agent)
            if title.range(of: q, options: [.caseInsensitive, .anchored]) != nil {
                return (100, agent)
            }
            if title.localizedStandardContains(q) {
                return (60, agent)
            }
            if let workspace = self.workspace(for: agent),
                workspaceMatchScore(workspace, q) != nil
            {
                return (30, agent)
            }
            return nil
        }
        return scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return recency($0.agent) > recency($1.agent)
            }
            .prefix(8)
            .map { agentRow($0.agent) }
    }

    private func buildWorkspaceRows() -> [Result] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        let scored: [(score: Int, workspace: WorkspaceDescriptor)] = workspaces.compactMap {
            workspace in
            guard let score = workspaceMatchScore(workspace, q) else { return nil }
            return (score, workspace)
        }
        return scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return activity($0.workspace).latestActivity
                    > activity($1.workspace).latestActivity
            }
            .prefix(5)
            .map { workspaceRow($0.workspace) }
    }

    /// Archived matches, after the active ones, like upstream's command center. Only a query shows
    /// them: the archived list is a search result, not a browsing surface.
    private func buildArchivedWorkspaceRows() -> [Result] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        let activeIds = Set(workspaces.map(\.id))
        return archivedWorkspaces
            .filter {
                !activeIds.contains($0.workspaceId) && (archivedMatchedByHost || $0.matches(q))
            }
            .prefix(5)
            .map(archivedWorkspaceRow)
    }

    private func buildProjectRows() -> [Result] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        let scored: [(score: Int, project: WorkspaceProjectDescriptor)] = projects.compactMap {
            project in
            let name = (project.projectCustomName ?? "") + " " + project.projectDisplayName
            if name.range(of: q, options: [.caseInsensitive, .anchored]) != nil {
                return (100, project)
            }
            if name.localizedStandardContains(q) {
                return (60, project)
            }
            return nil
        }
        return scored
            .sorted { $0.score > $1.score }
            .prefix(5)
            .map { projectRow($0.project) }
    }

    private func buildFileRows() -> [Result] {
        let q = trimmedQuery
        guard !q.isEmpty, fileWorkspaceID != nil, let files else { return [] }
        return files.matches(query: q, recent: [])
            .filter { !$0.isDirectory }
            .prefix(5)
            .map { mentionRow in
                Result(
                    id: "file.\(mentionRow.path)", kind: .file,
                    title: (mentionRow.path as NSString).lastPathComponent,
                    subtitle: mentionRow.path, symbol: "doc",
                    dot: nil, archived: false, agent: nil, workspace: nil,
                    archivedWorkspace: nil, fileRow: mentionRow, action: nil, hostEntry: nil)
            }
    }

    private func buildActionRows() -> [Result] {
        let q = trimmedQuery
        var rows: [Result]
        if q.isEmpty {
            rows = actions.map(actionRow)
        } else {
            rows = actions.compactMap { action in
                action.matchScore(q).map { _ in actionRow(action) }
            }
        }
        if q.isEmpty, hostExpanded, !hostEntries.isEmpty {
            rows += hostEntries.map { entry in
                Result(
                    id: "host.\(entry.id.uuidString)", kind: .hostEntry,
                    title: entry.label, subtitle: nil,
                    symbol: entry.isCurrent ? "checkmark.circle.fill" : "desktopcomputer",
                    dot: nil, archived: false, agent: nil, workspace: nil,
                    archivedWorkspace: nil, fileRow: nil, action: nil, hostEntry: entry)
            }
        }
        if !q.isEmpty, let row = groupingRow {
            rows.append(row)
        }
        return rows
    }

    /// The sidebar grouping toggle. Like upstream, it always names the mode you are not in, so
    /// with two modes it can never read as a no-op; it is query-only, leaving the empty field's
    /// row list unchanged.
    private var groupingRow: Result? {
        let target: SidebarGrouping = grouping == .project ? .date : .project
        let title = "Group by \(target.title.lowercased())"
        let keywords = "group grouping sort sidebar project date"
        guard matches(trimmedQuery, fields: [title, keywords]) else { return nil }
        return Result(
            id: "action.toggleGrouping", kind: .grouping, title: title, subtitle: nil,
            symbol: target == .project ? "square.grid.2x2" : "calendar",
            dot: nil, archived: false, agent: nil, workspace: nil, archivedWorkspace: nil,
            fileRow: nil, action: nil, hostEntry: nil, groupingTarget: target)
    }

    /// The open agent's model, thinking and mode choices as query-only sections. An empty query
    /// keeps the palette's default list: these groups would otherwise crowd it out.
    private func buildChoiceSections() -> [Section] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        return choiceGroups.compactMap { group -> Section? in
            let rows = group.choices.compactMap { choice -> Result? in
                let fields = [
                    group.header, choice.title, choice.subtitle ?? "", group.keywords,
                    choice.keywords,
                ]
                guard matches(q, fields: fields) else { return nil }
                return Result(
                    id: choice.id, kind: .choice, title: choice.title,
                    subtitle: choice.subtitle, symbol: choice.symbol, dot: nil,
                    archived: false, agent: nil, workspace: nil, archivedWorkspace: nil,
                    fileRow: nil, action: nil, hostEntry: nil, choice: choice.action,
                    choiceSelected: choice.selected)
            }
            return rows.isEmpty ? nil : Section(header: group.header, rows: rows)
        }
    }

    /// Every whitespace-separated query token must appear in some field, so `opus plan` finds a
    /// row whose label and keyword split the tokens. Upstream ranks by field; this app's search
    /// keeps containment, with the same stable ordering.
    private func matches(_ q: String, fields: [String]) -> Bool {
        let tokens = q.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return true }
        let haystack = fields.joined(separator: "\n").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    // MARK: Rows

    private func agentRow(_ agent: AgentSnapshot) -> Result {
        let title = Self.title(for: agent)
        var subtitle = workspace(for: agent).map(workspaceTitle) ?? ""
        if let provider = providerLabels[agent.provider] {
            subtitle += subtitle.isEmpty ? provider : " · \(provider)"
        }
        return Result(
            id: "agent.\(agent.id)", kind: .agent, title: title,
            subtitle: subtitle.isEmpty ? nil : subtitle, symbol: nil,
            dot: agentDot(agent), archived: agent.archivedAt != nil,
            agent: agent, workspace: nil, archivedWorkspace: nil,
            fileRow: nil, action: nil, hostEntry: nil)
    }

    private func workspaceRow(_ workspace: WorkspaceDescriptor) -> Result {
        var meta = workspace.projectDisplayName
        if let branch = workspace.branch, !branch.isEmpty {
            meta += " · \(branch)"
        }
        if workspace.workspaceKind == .worktree {
            meta += " · Worktree"
        }
        return Result(
            id: "ws.\(workspace.id)", kind: .workspace, title: workspaceTitle(workspace),
            subtitle: meta, symbol: nil, dot: workspaceDot(workspace),
            archived: false, agent: nil, workspace: workspace, archivedWorkspace: nil,
            fileRow: nil, action: nil, hostEntry: nil)
    }

    /// An archived workspace found by search. No status dot: an archived workspace runs nothing;
    /// the subtitle carries the archive time, as upstream's row does.
    private func archivedWorkspaceRow(_ workspace: ArchivedWorkspace) -> Result {
        var meta = workspace.projectName ?? ""
        if let branch = workspace.branch, !branch.isEmpty {
            meta += meta.isEmpty ? branch : " · \(branch)"
        }
        let archivedAgo = PaseoFormat.relative(workspace.archivedAt)
        meta += meta.isEmpty ? archivedAgo : " · \(archivedAgo)"
        return Result(
            id: "archived-ws.\(workspace.workspaceId)", kind: .workspace,
            title: workspace.name, subtitle: meta.isEmpty ? nil : meta, symbol: "archivebox",
            dot: nil, archived: true, agent: nil, workspace: nil,
            archivedWorkspace: workspace, fileRow: nil, action: nil, hostEntry: nil)
    }

    private func projectRow(_ project: WorkspaceProjectDescriptor) -> Result {
        let newest = workspaces
            .filter { $0.projectId == project.projectId }
            .max { activity($0).latestActivity < activity($1).latestActivity }
        return Result(
            id: "project.\(project.projectId)", kind: .project,
            title: project.projectCustomName ?? project.projectDisplayName,
            subtitle: project.projectRootPath, symbol: "folder",
            dot: nil, archived: false, agent: nil, workspace: newest,
            archivedWorkspace: nil, fileRow: nil, action: nil, hostEntry: nil)
    }

    private func actionRow(_ action: CommandAction) -> Result {
        Result(
            id: "action.\(action.rawValue)", kind: .action,
            title: action.title, subtitle: nil, symbol: action.symbol,
            dot: nil, archived: false, agent: nil, workspace: nil,
            archivedWorkspace: nil, fileRow: nil, action: action, hostEntry: nil)
    }

    // MARK: Dots

    private func agentDot(_ agent: AgentSnapshot) -> StatusDot.State {
        if agent.archivedAt != nil { return .idle }
        if agent.attention == .permission { return .attention }
        if agent.attention == .error || agent.status == .error { return .failed }
        if agent.status == .running { return .running }
        if agent.attention == .finished { return .unread }
        return .idle
    }

    /// Reads the precomputed roll-up; never scans the agent list.
    private func workspaceDot(_ workspace: WorkspaceDescriptor) -> StatusDot.State {
        let entry = activity(workspace)
        if entry.needsInput { return .attention }
        if entry.failed { return .failed }
        if entry.isRunning { return .running }
        if entry.unread { return .unread }
        return .idle
    }

    // MARK: Values

    private func activity(_ workspace: WorkspaceDescriptor) -> WorkspaceActivity {
        activityByWorkspace[workspace.id] ?? WorkspaceActivity()
    }

    private func recency(_ agent: AgentSnapshot) -> Date {
        recencyByAgent[agent.id] ?? Self.recency(agent)
    }

    private func workspace(for agent: AgentSnapshot) -> WorkspaceDescriptor? {
        guard let workspaceId = agent.workspaceId else { return nil }
        return workspaceByID[workspaceId]
    }

    private func workspaceTitle(_ workspace: WorkspaceDescriptor) -> String {
        let title = workspace.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty == false ? title : nil) ?? workspace.name
    }

    private func workspaceMatchScore(_ workspace: WorkspaceDescriptor, _ q: String) -> Int? {
        let title = workspaceTitle(workspace)
        if title.range(of: q, options: [.caseInsensitive, .anchored]) != nil { return 100 }
        if title.localizedStandardContains(q) { return 60 }
        let project = workspace.projectDisplayName
        if project.range(of: q, options: [.caseInsensitive, .anchored]) != nil { return 50 }
        if project.localizedStandardContains(q) { return 30 }
        if let branch = workspace.branch, branch.localizedStandardContains(q) {
            return 40
        }
        return nil
    }

    /// `updatedAt`, else `lastUserMessageAt`: parsed once per input change.
    static func recency(_ agent: AgentSnapshot) -> Date {
        for stamp in [agent.updatedAt, agent.lastUserMessageAt] {
            if let stamp, let date = PaseoDate.parse(stamp) { return date }
        }
        return .distantPast
    }

    static func title(for agent: AgentSnapshot) -> String {
        let title = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty == false ? title : nil) ?? "New agent"
    }
}
extension SearchModel {
    /// The open agent's model, thinking and mode choices, built from the provider catalogue for
    /// this agent's provider. Mirrors upstream's agent-control contributions: only that provider's
    /// models, thinking levels only when there is a real choice, and modes without the planning
    /// mode (which upstream exposes as its own Plan toggle).
    static func makeChoiceGroups(agent: AgentSnapshot, catalog: AgentControlStore) -> [ChoiceGroup] {
        let providerId = agent.provider
        let providerLabel = catalog.provider(providerId)?.label ?? providerId
        let models = catalog.models(forProvider: providerId)
        // The composer shows the provider default when the agent has no model override
        // (`ComposerView.modelLabel`); upstream resolves the same effective id before marking a
        // choice selected (`composer/agent-controls/index.tsx:1207`, `utils.ts:148-158`). Without
        // it the default row carries no checkmark and tapping it sends a real `setModel`.
        let effectiveModelId: String? = {
            guard let configured = agent.model else {
                return catalog.defaultModel(forProvider: providerId)?.id
            }
            if let byID = models.first(where: { $0.id == configured }) { return byID.id }
            if let byAlias = models.first(where: { ($0.aliases ?? []).contains(configured) }) {
                return byAlias.id
            }
            return configured
        }()

        let modelChoices = models
            .filter { !$0.id.isEmpty }
            .map { model in
                Choice(
                    id: "choice.model.\(model.id)",
                    title: model.label.isEmpty ? model.id : model.label,
                    subtitle: providerLabel, symbol: "cpu", selected: model.id == effectiveModelId,
                    keywords: model.id, action: .model(model.id))
            }

        let selectedModel = effectiveModelId.flatMap { id in models.first { $0.id == id } }
        let thinkingOptions =
            effectiveModelId.map { catalog.thinkingOptions(forProvider: providerId, modelId: $0) }
            ?? []
        // Upstream also appends the running level when the model's list omits it, so the controls
        // show and check it instead of silently falling back to the first option
        // (`utils.ts: includeResolvedThinkingOption`). The preferred id falls back to the model's
        // default and then the option marked default, matching `resolveThinkingId`.
        let explicitThinking =
            agent.effectiveThinkingOptionId
            ?? agent.thinkingOptionId.flatMap { $0 == "default" ? nil : $0 }
        let preferredThinking =
            explicitThinking
            ?? selectedModel?.defaultThinkingOptionId
            ?? thinkingOptions.first { $0.isDefault == true }?.id
        var thinkingEntries: [(id: String, label: String, description: String?)] =
            thinkingOptions.map { (id: $0.id, label: $0.label, description: $0.description) }
        if let preferredThinking, !thinkingEntries.isEmpty,
            !thinkingEntries.contains(where: { $0.id == preferredThinking })
        {
            thinkingEntries.append(
                (id: preferredThinking, label: preferredThinking, description: nil))
        }
        // Upstream falls back to the first option when the resolved id is not in the list.
        let selectedThinking =
            preferredThinking.flatMap { id in thinkingEntries.first { $0.id == id }?.id }
            ?? thinkingEntries.first?.id
        let thinkingChoices: [Choice] =
            thinkingEntries.count > 1
            ? thinkingEntries.map { entry in
                Choice(
                    id: "choice.thinking.\(entry.id)", title: entry.label,
                    subtitle: entry.description, symbol: "sparkles",
                    selected: entry.id == selectedThinking, keywords: "",
                    action: .thinking(entry.id))
            } : []

        let modes =
            agent.availableModes.isEmpty
            ? catalog.modes(forProvider: providerId) : agent.availableModes
        let modeChoices = modes.filter { !Self.isPlanningMode($0) }.map { mode in
            Choice(
                id: "choice.mode.\(mode.id)", title: mode.label, subtitle: mode.description,
                symbol: "shield", selected: mode.id == agent.currentModeId, keywords: "",
                action: .mode(mode.id))
        }

        var groups: [ChoiceGroup] = []
        if !modelChoices.isEmpty {
            groups.append(
                ChoiceGroup(
                    header: "Model", keywords: "switch model change model set model select model",
                    choices: modelChoices))
        }
        if !thinkingChoices.isEmpty {
            groups.append(
                ChoiceGroup(
                    header: "Thinking", keywords: "reasoning effort thinking think",
                    choices: thinkingChoices))
        }
        if !modeChoices.isEmpty {
            groups.append(
                ChoiceGroup(
                    header: "Mode", keywords: "access permission approval mode",
                    choices: modeChoices))
        }
        return groups
    }

    /// Upstream excludes planning modes from the Mode group; it exposes them as its own Plan
    /// toggle instead. The wire carries the same `colorTier` signal (`AgentModeSchema`), so match
    /// `policy.ts: isPlanningAgentMode`.
    static func isPlanningMode(_ mode: AgentMode) -> Bool {
        mode.colorTier == "planning" || mode.id == "plan" || mode.id.hasSuffix("#plan")
    }
}

extension SearchModel {
    /// One command the search sheet can run.
    enum CommandAction: String, CaseIterable {
        case newSession
        case newWorkspace
        case importSession
        case openHistory
        case openSchedules
        case openUsage
        case openSettings
        case togglePanel
        case switchHost

        var title: String {
            switch self {
            case .newSession: "New session"
            case .newWorkspace: "New workspace"
            case .importSession: "Import session"
            case .openHistory: "History"
            case .openSchedules: "Schedules"
            case .openUsage: "Usage"
            case .openSettings: "Open settings"
            case .togglePanel: "Toggle panel"
            case .switchHost: "Switch host…"
            }
        }

        var symbol: String {
            switch self {
            case .newSession: "square.and.pencil"
            case .newWorkspace: "plus"
            case .importSession: "square.and.arrow.down"
            case .openHistory: "clock.arrow.2.circlepath"
            case .openSchedules: "clock"
            case .openUsage: "chart.bar"
            case .openSettings: "gearshape"
            case .togglePanel: "sidebar.right"
            case .switchHost: "desktopcomputer"
            }
        }

        var keywords: String {
            switch self {
            case .newSession: "create start run"
            case .newWorkspace: "create add worktree"
            case .importSession: "existing cli terminal session resume host"
            case .openHistory: "recent sessions archived agents"
            case .openSchedules: "recurring heartbeat automation"
            case .openUsage: "reports tokens plan limits"
            case .openSettings: "preferences gear"
            case .togglePanel: "sidebar right files changes terminal"
            case .switchHost: "daemon saved server machine"
            }
        }

        /// Scoring against the typed query; nil hides the row.
        func matchScore(_ q: String) -> Int? {
            if title.range(of: q, options: [.caseInsensitive, .anchored]) != nil { return 100 }
            if title.localizedStandardContains(q) { return 60 }
            if keywords.localizedStandardContains(q) { return 30 }
            return nil
        }
    }
}
#endif
