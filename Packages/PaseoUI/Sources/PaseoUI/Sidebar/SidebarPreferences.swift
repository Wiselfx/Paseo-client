#if canImport(UIKit)
import Foundation
import Observation

/// The sidebar's comma-joined preferences, parsed once and written back on change (§3).
///
/// The storage keys and their comma-joined values are unchanged, so every existing preference
/// carries over; only the reads stop splitting strings in `body`.
@MainActor
@Observable
final class SidebarPreferences {
    private enum Storage {
        static let hiddenWorkspaces = "paseo.sidebar.hiddenWorkspaces"
        static let manualUnread = "paseo.sidebar.manualUnread"
        static let collapsedProjects = "paseo.sidebar.collapsedProjects"
        static let collapsedStatusGroups = "paseo.sidebar.collapsedStatusGroups"
        static let collapsedDateGroups = "paseo.sidebar.collapsedDateGroups"
        static let setupCalloutDismissed = "paseo.sidebar.setupCalloutDismissed"
        static let workspaceOrderByProject = "paseo.sidebar.workspaceOrderByProject"
    }

    private(set) var hiddenWorkspaces: Set<String>
    private(set) var manualUnread: Set<String>
    private(set) var collapsedProjects: Set<String>
    private(set) var collapsedStatusGroups: Set<String>
    private(set) var collapsedDateGroups: Set<String>
    private(set) var setupCalloutDismissed: Set<String>
    /// The manual drag order, per project id. Only read while `SidebarSort.manual` is chosen;
    /// keeping it separate from the automatic sorts means switching sorts never discards a drag
    /// order, as upstream's `sidebar-project-workspace-order` store does.
    private(set) var workspaceOrderByProject: [String: [String]]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hiddenWorkspaces = Self.read(Storage.hiddenWorkspaces, from: defaults)
        manualUnread = Self.read(Storage.manualUnread, from: defaults)
        collapsedProjects = Self.read(Storage.collapsedProjects, from: defaults)
        collapsedStatusGroups = Self.read(Storage.collapsedStatusGroups, from: defaults)
        collapsedDateGroups = Self.read(Storage.collapsedDateGroups, from: defaults)
        setupCalloutDismissed = Self.read(Storage.setupCalloutDismissed, from: defaults)
        workspaceOrderByProject = Self.readOrder(
            Storage.workspaceOrderByProject, from: defaults)
    }

    // MARK: Hidden workspaces

    func isHidden(_ workspaceId: String) -> Bool {
        hiddenWorkspaces.contains(workspaceId)
    }

    func toggleHidden(_ workspaceId: String) {
        hiddenWorkspaces = Self.toggled(workspaceId, in: hiddenWorkspaces)
        write(hiddenWorkspaces, to: Storage.hiddenWorkspaces)
    }

    // MARK: Manual unread marks (DSH `manual-unread`)

    func isUnread(_ workspaceId: String) -> Bool {
        manualUnread.contains(workspaceId)
    }

    func toggleUnread(_ workspaceId: String) {
        manualUnread = Self.toggled(workspaceId, in: manualUnread)
        write(manualUnread, to: Storage.manualUnread)
    }

    /// Cleared when the workspace is opened.
    func clearUnread(_ workspaceId: String) {
        guard manualUnread.remove(workspaceId) != nil else { return }
        write(manualUnread, to: Storage.manualUnread)
    }

    // MARK: Collapse state

    func isCollapsed(projectId: String) -> Bool {
        collapsedProjects.contains(projectId)
    }

    func toggleCollapsed(projectId: String) {
        collapsedProjects = Self.toggled(projectId, in: collapsedProjects)
        write(collapsedProjects, to: Storage.collapsedProjects)
    }

    func isStatusGroupCollapsed(_ bucket: SidebarStatusBucket) -> Bool {
        collapsedStatusGroups.contains(bucket.id)
    }

    func toggleStatusGroupCollapsed(_ bucket: SidebarStatusBucket) {
        collapsedStatusGroups = Self.toggled(bucket.id, in: collapsedStatusGroups)
        write(collapsedStatusGroups, to: Storage.collapsedStatusGroups)
    }

    func isDateGroupCollapsed(_ id: String) -> Bool {
        collapsedDateGroups.contains(id)
    }

    func toggleDateGroupCollapsed(_ id: String) {
        collapsedDateGroups = Self.toggled(id, in: collapsedDateGroups)
        write(collapsedDateGroups, to: Storage.collapsedDateGroups)
    }

    // MARK: "Set up worktree scripts" callout

    func isSetupCalloutDismissed(projectId: String) -> Bool {
        setupCalloutDismissed.contains(projectId)
    }

    func dismissSetupCallout(projectId: String) {
        guard setupCalloutDismissed.insert(projectId).inserted else { return }
        write(setupCalloutDismissed, to: Storage.setupCalloutDismissed)
    }

    // MARK: Manual workspace order

    func workspaceOrder(projectId: String) -> [String] {
        workspaceOrderByProject[projectId] ?? []
    }

    func setWorkspaceOrder(projectId: String, order: [String]) {
        var seen: Set<String> = []
        let deduped = order.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard deduped != workspaceOrder(projectId: projectId) else { return }
        if deduped.isEmpty {
            workspaceOrderByProject.removeValue(forKey: projectId)
        } else {
            workspaceOrderByProject[projectId] = deduped
        }
        writeOrder(workspaceOrderByProject, to: Storage.workspaceOrderByProject)
    }

    // MARK: Storage

    private static func read(_ key: String, from defaults: UserDefaults) -> Set<String> {
        let raw = defaults.string(forKey: key) ?? ""
        return Set(
            raw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private static func toggled(_ id: String, in set: Set<String>) -> Set<String> {
        var next = set
        if next.contains(id) {
            next.remove(id)
        } else {
            next.insert(id)
        }
        return next
    }

    /// The comma-joined form the sidebar has always written, sorted so the stored value is stable.
    private func write(_ set: Set<String>, to key: String) {
        defaults.set(set.sorted().joined(separator: ","), forKey: key)
    }

    private static func readOrder(
        _ key: String, from defaults: UserDefaults
    ) -> [String: [String]] {
        guard let raw = defaults.string(forKey: key), let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return [:] }
        return decoded
    }

    private func writeOrder(_ order: [String: [String]], to key: String) {
        guard !order.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        guard let data = try? JSONEncoder().encode(order) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: key)
    }
}
#endif
