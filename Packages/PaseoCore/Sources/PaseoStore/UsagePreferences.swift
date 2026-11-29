import Foundation
import PaseoProtocol

/// One summary window the user pinned to the sidebar Usage item. It matches every account of the
/// source, so two accounts of one provider share the selection.
/// Upstream: `packages/app/src/usage/preferences.ts:10-13` (`UsagePin`).
public struct UsagePin: Sendable, Hashable, Codable {
    public var sourceId: String
    public var windowId: String

    public init(sourceId: String, windowId: String) {
        self.sourceId = sourceId
        self.windowId = windowId
    }
}

/// The device's usage display choices: which share percentages show, which windows the sidebar
/// summary draws, the card order, and which accounts are turned off.
///
/// Device-local, like upstream's `UsagePreferences` (`packages/app/src/usage/preferences.ts:16-33`).
/// Nothing here is sent to the host, so the same choices apply to every host's reports: the card
/// order is keyed by report id and the pins by source and window id.
public struct UsagePreferences: Sendable, Equatable, Codable {
    /// Whether percentages read as the share used or the share left.
    public var displayAs: UsageDisplayAs
    /// The user's pin selection. `nil` follows the source defaults (a window marked `summary`,
    /// else the first window that has a figure); an array is the user's own selection, even empty.
    public var pins: [UsagePin]?
    /// Report ids in the order the user arranged their cards. Ids not named here keep the default
    /// order, so a report that streams in late lands in its own slot.
    public var cardOrder: [String]
    /// Explicit per-report visibility overrides. An id absent here follows the host's
    /// `defaultEnabled` hint; an explicit `false` hides the card and its windows.
    public var cardVisibility: [String: Bool]

    public static let defaults = UsagePreferences(
        displayAs: .used, pins: nil, cardOrder: [], cardVisibility: [:])

    public init(
        displayAs: UsageDisplayAs,
        pins: [UsagePin]?,
        cardOrder: [String],
        cardVisibility: [String: Bool]
    ) {
        self.displayAs = displayAs
        self.pins = pins
        self.cardOrder = cardOrder
        self.cardVisibility = cardVisibility
    }

    private enum CodingKeys: String, CodingKey {
        case displayAs, pins, cardOrder, cardVisibility
    }

    /// Every field is optional in storage: a key added by a newer build reads as its default, and
    /// one missing from an older preference never discards the others.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayAs = (try? c.decode(UsageDisplayAs.self, forKey: .displayAs)) ?? .used
        pins = try? c.decodeIfPresent([UsagePin].self, forKey: .pins)
        cardOrder = (try? c.decodeIfPresent([String].self, forKey: .cardOrder)) ?? []
        cardVisibility =
            (try? c.decodeIfPresent([String: Bool].self, forKey: .cardVisibility)) ?? [:]
    }

    // MARK: - Cards (preferences.ts:100-224)

    /// Whether a report's card is shown: an explicit user choice first, then the host's hint
    /// (`isUsageCardOn`, preferences.ts:208-217).
    public func isCardOn(_ entry: UsageReportEntry) -> Bool {
        if let explicit = cardVisibility[entry.id] { return explicit }
        return entry.defaultEnabled != false
    }

    public mutating func setCardOn(_ reportId: String, on: Bool) {
        cardVisibility[reportId] = on
    }

    /// Reports in the order their cards show: the arranged ones first, in their order, then the
    /// rest by source, account and id. Arrival order never matters (`arrangeUsageReports`,
    /// preferences.ts:160-179).
    public func arranged(_ reports: [UsageReportEntry]) -> [UsageReportEntry] {
        var rank: [String: Int] = [:]
        for (index, id) in cardOrder.enumerated() where rank[id] == nil {
            rank[id] = index
        }
        return reports.sorted { a, b in
            switch (rank[a.id], rank[b.id]) {
            case let (.some(rankA), .some(rankB)): return rankA < rankB
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return Self.defaultOrder(a, b)
            }
        }
    }

    /// Reports whose cards are on, in card order: what the sidebar summary reads
    /// (`usageReportsOn`, preferences.ts:182-188).
    public func reportsOn(_ reports: [UsageReportEntry]) -> [UsageReportEntry] {
        arranged(reports).filter(isCardOn)
    }

    /// The summary windows the sidebar draws. Until the user edits the selection, each account
    /// contributes its windows marked `summary`, else its first window that has a figure
    /// (`effectiveUsagePins`, preferences.ts:78-97).
    public func effectivePins(_ reports: [UsageReportEntry]) -> [UsagePin] {
        if let pins { return pins }
        var pins: [UsagePin] = []
        for entry in reports {
            let displayable = Self.availableWindows(entry).filter {
                UsageModel.displayPercent($0, as: displayAs) != nil
            }
            let marked = displayable.filter { $0.summary == true }
            for window in marked.isEmpty ? Array(displayable.prefix(1)) : marked {
                let pin = UsagePin(sourceId: entry.sourceId, windowId: window.id)
                if !pins.contains(pin) { pins.append(pin) }
            }
        }
        return pins
    }

    /// The windows of the report's current successful fetch, else its last successful one. The
    /// snapshot form of `resolveUsageSnapshot` (model.ts): a failed report keeps the windows the
    /// sidebar was already showing while it retries.
    private static func availableWindows(_ entry: UsageReportEntry) -> [ProviderUsageWindow] {
        if case .available(let report) = entry.report { return report.windows }
        return entry.lastSuccessful?.report.windows ?? []
    }

    public func isPinned(_ pin: UsagePin, reports: [UsageReportEntry]) -> Bool {
        effectivePins(reports).contains(pin)
    }

    /// The first edit snapshots the displayed defaults before toggling one window
    /// (`toggleUsagePin`, preferences.ts:100-116).
    public mutating func togglePin(_ pin: UsagePin, reports: [UsageReportEntry]) {
        let selected = effectivePins(reports)
        if selected.contains(pin) {
            pins = selected.filter { $0 != pin }
        } else {
            pins = selected + [pin]
        }
    }

    /// The order after a card moves. Only the moved card changes place: it goes just before its
    /// successor in `after`, or just after its predecessor when it lands last. Shown cards not yet
    /// arranged are appended in their shown order; other arranged cards keep their relative
    /// places (`arrangeUsageCards`, preferences.ts:190-206).
    public mutating func arrangeCards(moved: String, after: [String]) {
        let arranged = Set(cardOrder + [moved])
        var rest = cardOrder.filter { $0 != moved } + after.filter { !arranged.contains($0) }
        guard let index = after.firstIndex(of: moved) else { return }
        let successor = index + 1 < after.count ? after[index + 1] : nil
        let at: Int
        if let successor, let position = rest.firstIndex(of: successor) {
            at = position
        } else if index > 0, let previous = rest.firstIndex(of: after[index - 1]) {
            at = previous + 1
        } else {
            at = 0
        }
        rest.insert(moved, at: min(max(at, 0), rest.count))
        cardOrder = rest
    }

    public mutating func setDisplayAs(_ value: UsageDisplayAs) {
        displayAs = value
    }

    // MARK: - Default order

    /// Reports the user has not arranged: by source, then account, then id, compared the way the
    /// system compares display names (`compareByDefaultOrder`, preferences.ts:120-127).
    private static func defaultOrder(_ a: UsageReportEntry, _ b: UsageReportEntry) -> Bool {
        let bySource = a.sourceLabel.localizedStandardCompare(b.sourceLabel)
        if bySource != .orderedSame { return bySource == .orderedAscending }
        let byAccount = (a.accountLabel ?? "").localizedStandardCompare(b.accountLabel ?? "")
        if byAccount != .orderedSame { return byAccount == .orderedAscending }
        return a.id < b.id
    }
}
