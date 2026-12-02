import PaseoProtocol

/// The thinking level a running agent is on can be missing from its model's reported options (for
/// example an agent on Extra High with a Claude settings model that lists only Low, Medium, High,
/// Max). Upstream `includeResolvedThinkingOption` (`composer/agent-controls/utils.ts`) appends the
/// missing level to the list, so every control shows and checks it instead of falling back to the
/// first option.
public enum ThinkingOptionResolution {
    /// `options` with `resolvedId` appended when it is non-empty and absent. The appended label is
    /// formatted like upstream's `formatThinkingOptionLabel`, so a compact id such as `xhigh`
    /// reads "Extra high" rather than its raw id. An empty list or a nil/empty id returns
    /// `options` unchanged, and an id already present is not duplicated. Order is preserved; the
    /// resolved level comes last.
    public static func thinkingOptions(
        _ options: [ProviderThinkingOption], including resolvedId: String?
    ) -> [ProviderThinkingOption] {
        guard !options.isEmpty, let resolvedId, !resolvedId.isEmpty,
            !options.contains(where: { $0.id == resolvedId })
        else { return options }
        return options + [
            ProviderThinkingOption(id: resolvedId, label: ThinkingOptionLabel.format(id: resolvedId))
        ]
    }
}
