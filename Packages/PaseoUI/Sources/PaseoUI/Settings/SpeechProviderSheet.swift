#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One speech site's provider and that provider's settings: the Local model catalog
/// (download/delete, sizes, recommended) or the OpenAI fields (API key, base URL, model,
/// language or voice). Mounted fresh by the caller for every open (`voice-page.tsx`
/// upstream); the form seeds from the saved site and only changed fields are patched.
///
/// The API key is a secret: it is only ever written into the patch and never shown after
/// save. The read model carries `hasApiKey` only, and the field starts empty.
struct SpeechProviderSheet: View {
    let session: HostSession
    let siteID: SpeechSiteID

    @Environment(\.dismiss) private var dismiss

    @State private var provider: SpeechProvider
    @State private var localModel: String?
    @State private var apiKey = ""
    @State private var baseUrl: String
    @State private var openAiModel: String
    @State private var language: String
    @State private var voiceName: String
    @State private var saving = false
    @State private var saveError: String?
    @State private var pendingDelete: LocalSpeechModel?

    private let savedProvider: SpeechProvider
    private let savedLocalModel: String?
    private let hasSavedApiKey: Bool
    private let savedBaseUrl: String
    private let savedOpenAiModel: String
    private let savedLanguage: String
    private let savedVoice: String
    /// Field sources for the provider the site was saved with (upstream `savedFields`).
    private let savedFields: [SpeechProviderField: SpeechFieldSource]

    init(session: HostSession, siteID: SpeechSiteID) {
        self.session = session
        self.siteID = siteID
        let voiceSettings = session.voiceSettings
        let site = voiceSettings.site(siteID) ?? SpeechSite.defaultLocal
        let savedProvider = site.provider.isKnown ? site.provider : .local
        // The daemon reports env vars for the provider in effect, so the OpenAI fields seed
        // from the site only when OpenAI is saved. Otherwise they start at their defaults
        // (`savedOpenAi` upstream), never at the local model id.
        let savedOpenAI: SpeechSite? = site.provider == .openai ? site : nil
        self.savedProvider = savedProvider
        self.savedLocalModel = site.provider == .local ? site.model : nil
        self.hasSavedApiKey = savedOpenAI?.hasApiKey ?? false
        self.savedBaseUrl = savedOpenAI?.baseUrl ?? ""
        self.savedOpenAiModel = resolveOpenAIModel(kind: siteID.kind, model: savedOpenAI?.model)
        self.savedLanguage = site.language ?? ""
        self.savedVoice = resolveOpenAIVoice(savedOpenAI?.voice)
        self.savedFields = speechFieldSources(siteID: siteID, envOverrides: voiceSettings.envOverrides)
        _provider = State(initialValue: savedProvider)
        _localModel = State(initialValue: nil)
        _baseUrl = State(initialValue: savedBaseUrl)
        _openAiModel = State(initialValue: savedOpenAiModel)
        _language = State(initialValue: savedLanguage)
        _voiceName = State(initialValue: savedVoice)
    }

    private var voice: VoiceSettingsStore { session.voiceSettings }
    /// Where each field's value comes from, for the provider currently selected. Switching
    /// provider stops applying the saved provider's env vars to provider-specific fields —
    /// only `provider` and `language` stay decided by their env vars — matching upstream's
    /// `savedFields` / `switchedFields`.
    private var fields: [SpeechProviderField: SpeechFieldSource] {
        guard provider != savedProvider else { return savedFields }
        var switched = speechFieldSources(siteID: siteID, envOverrides: [:])
        switched[.provider] = savedFields[.provider]
        switched[.language] = savedFields[.language]
        return switched
    }
    private var title: String {
        switch siteID {
        case .dictationSTT: "Speech-to-text"
        case .voiceModeSTT: "Listening"
        case .voiceModeTTS: "Speaking"
        }
    }
    private var selectedLocalModelID: String? {
        localModel ?? resolveLocalModel(kind: siteID.kind, model: savedLocalModel, models: voice.models)?.id
    }

    private enum ChangedOpenAIField { case baseUrl, model, voice }

    private var changedOpenAIFields: [ChangedOpenAIField] {
        var changed: [ChangedOpenAIField] = []
        if baseUrl.trimmingCharacters(in: .whitespacesAndNewlines) != savedBaseUrl { changed.append(.baseUrl) }
        if openAiModel != savedOpenAiModel { changed.append(.model) }
        if siteID.kind == .tts, voiceName != savedVoice { changed.append(.voice) }
        return changed
    }

    /// Whether Save has anything to write (same rule as upstream's form `isChanged`).
    private var isChanged: Bool {
        if provider != savedProvider { return true }
        if siteID.kind == .stt,
            language.trimmingCharacters(in: .whitespacesAndNewlines) != savedLanguage { return true }
        if provider == .local { return localModel != nil && localModel != savedLocalModel }
        return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !changedOpenAIFields.isEmpty
    }

    var body: some View {
        SheetScaffold(
            title,
            detents: .large,
            confirm: SheetConfirm(
                "Save", isEnabled: isChanged, isWorking: saving,
                identifier: "settings.voice.save"
            ) {
                save()
            }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    RowGroup {
                        HStack {
                            Text("Provider")
                                .font(.paseo(.body))
                            Spacer(minLength: 8)
                            Picker("Provider", selection: $provider) {
                                Text("Local").tag(SpeechProvider.local)
                                Text("OpenAI").tag(SpeechProvider.openai)
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 180)
                        }
                        .padding(.horizontal, Space.lg)
                        .frame(minHeight: 60)
                        .accessibilityIdentifier("settings.voice.provider")
                        if let hint = fields[.provider]?.setByHint {
                            Text(hint)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                                .padding(.leading, Space.lg)
                        }
                    }
                    .disabled(fields[.provider]?.readOnly == true)

                    switch provider {
                    case .local:
                        LocalSpeechModelsSection(
                            voice: voice,
                            siteID: siteID,
                            fields: fields,
                            selectedModelID: selectedLocalModelID,
                            language: $language,
                            onSelect: { localModel = $0 },
                            onDelete: { pendingDelete = $0 }
                        )
                    case .openai:
                        OpenAISpeechSection(
                            kind: siteID.kind,
                            fields: fields,
                            hasSavedApiKey: hasSavedApiKey,
                            apiKey: $apiKey,
                            baseUrl: $baseUrl,
                            openAiModel: $openAiModel,
                            voiceName: $voiceName,
                            language: $language
                        )
                    case .unknown:
                        // The page never opens a sheet for an unknown provider; unreachable.
                        EmptyView()
                    }

                    if let saveError {
                        InlineBanner(.failure, title: saveError)
                            .padding(.horizontal, Space.lg)
                    }
                }
                .padding(.bottom, Space.md)
                .sheetDirty(isChanged)
            }
            .scrollIndicators(.hidden)
        }
        .task {
            await voice.loadModels()
        }
        .onDisappear {
            voice.stopModelPolling()
            apiKey = ""
        }
        .confirmationDialog(
            pendingDelete.map { "Delete \($0.label)?" } ?? "Delete model?",
            item: $pendingDelete,
            titleVisibility: .visible
        ) { model in
            Button("Delete", role: .destructive) {
                Task { _ = await voice.delete(modelId: model.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { model in
            Text("This frees \(formatModelSize(bytes: model.downloadSizeBytes)). You can download it again later.")
        }
    }

    // MARK: Footer + save


    private func save() {
        guard isChanged, !saving else { return }
        saving = true
        saveError = nil
        let patch = buildSitePatch()
        Task {
            let ok = await voice.save(siteID: siteID, sitePatch: patch)
            saving = false
            if ok {
                apiKey = ""
                Haptics.success()
                dismiss()
            } else {
                saveError = voice.error ?? session.hostSettings.error ?? "Unable to update voice settings"
            }
        }
    }

    /// Changed fields only, skipping read-only ones — same rules as upstream's form.
    private func buildSitePatch() -> SpeechSitePatch {
        var patch = SpeechSitePatch()
        let trimmedLanguage = language.trimmingCharacters(in: .whitespacesAndNewlines)
        let languageField = fields[.language]
        // Language applies to either STT provider, so re-send it when switching provider
        // (upstream's `languagePatch`): the daemon keeps the shared value across providers.
        let languageChanged = siteID.kind == .stt
            && languageField?.readOnly != true
            && (trimmedLanguage != savedLanguage
                || (provider != savedProvider && !trimmedLanguage.isEmpty))
        if languageChanged {
            patch.language = .some(trimmedLanguage.isEmpty ? nil : trimmedLanguage)
        }
        switch provider {
        case .local:
            patch.provider = .local
            if let localModel, fields[.model]?.readOnly != true {
                patch.model = .some(localModel)
            }
        case .openai:
            patch.provider = .openai
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty { patch.apiKey = .some(trimmedKey) }
            for field in changedOpenAIFields {
                switch field {
                case .baseUrl:
                    if fields[.baseUrl]?.readOnly != true {
                        patch.baseUrl = .some(baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : baseUrl.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                case .model:
                    if fields[.model]?.readOnly != true { patch.model = .some(openAiModel) }
                case .voice:
                    if fields[.voice]?.readOnly != true { patch.voice = .some(voiceName) }
                }
            }
        case .unknown:
            break
        }
        return patch
    }
}
#endif
