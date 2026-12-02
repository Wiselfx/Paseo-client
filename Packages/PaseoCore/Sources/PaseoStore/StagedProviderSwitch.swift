import Foundation
import PaseoProtocol

/// The provider/model/mode a user has staged for the next message, before it is sent.
/// Mirrors upstream `composer/provider-switch/store.ts` `StagedProviderSwitch`: provider is
/// required; the rest are the values the new session starts with.
public struct StagedProviderSwitch: Sendable, Equatable {
    public var provider: String
    public var model: String?
    public var modeId: String?
    public var thinkingOptionId: String?
    public var providerOptions: [String: JSONValue]?

    public init(
        provider: String, model: String? = nil, modeId: String? = nil,
        thinkingOptionId: String? = nil, providerOptions: [String: JSONValue]? = nil
    ) {
        self.provider = provider
        self.model = model
        self.modeId = modeId
        self.thinkingOptionId = thinkingOptionId
        self.providerOptions = providerOptions
    }
}
