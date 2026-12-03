#if canImport(UIKit)
import Foundation
import PaseoStore
import PaseoProtocol
import SwiftUI

/// The terminal profile editor: name, command and space-separated arguments. Seeded from an
/// existing profile in edit mode, empty in create mode. Saves by writing the whole list through
/// `HostSettingsStore.saveTerminalProfiles` (daemon config `terminalProfiles`), like upstream.
struct TerminalProfileEditSheet: View {
    let session: HostSession
    let target: TerminalProfileEditTarget

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var command = ""
    @State private var args = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var didSeed = false
    /// The values the sheet opened with, so it can tell an edit from a seed.
    @State private var seeded = Seeded(name: "", command: "", args: "")
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name, command, args
    }

    private struct Seeded: Equatable {
        var name: String
        var command: String
        var args: String
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCommand: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !saving && !trimmedName.isEmpty && !trimmedCommand.isEmpty }
    private var sheetTitle: String {
        target.mode == .create ? "Add terminal profile" : "Edit terminal profile"
    }
    private var isDirty: Bool { didSeed && Seeded(name: name, command: command, args: args) != seeded }

    var body: some View {
        SheetScaffold(
            sheetTitle,
            detents: .large,
            confirm: SheetConfirm(
                "Save", isEnabled: canSave, isWorking: saving,
                identifier: "settings.terminalProfiles.save"
            ) {
                save()
            }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    SettingsSectionLabel(title: "Name")
                    RowGroup { nameField }
                    SettingsSectionLabel(title: "Command")
                    RowGroup { commandField }
                    SettingsSectionLabel(title: "Arguments")
                    RowGroup { argsField }
                    Text("Space-separated arguments passed to the command.")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.leading, Space.lg)
                    if let saveError {
                        InlineBanner(.failure, title: saveError)
                            .padding(.horizontal, Space.lg)
                    }
                }
                .padding(.bottom, Space.xxl)
                .sheetDirty(isDirty)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear(perform: seedIfNeeded)
        .task {
            // Focus the name field when creating, after the sheet has settled on screen.
            guard target.mode == .create else { return }
            try? await Task.sleep(for: .milliseconds(350))
            focusedField = .name
        }
    }

    // MARK: Fields

    private var nameField: some View {
        TextField("Claude Code", text: $name)
            .font(.paseo(.body))
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .textInputAutocapitalization(.words)
            .submitLabel(.next)
            .focused($focusedField, equals: .name)
            .onSubmit { focusedField = .command }
            .accessibilityIdentifier("settings.terminalProfiles.name")
    }

    private var commandField: some View {
        TextField("claude", text: $command)
            .font(.paseo(.code))
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .focused($focusedField, equals: .command)
            .onSubmit { focusedField = .args }
            .accessibilityIdentifier("settings.terminalProfiles.command")
    }

    private var argsField: some View {
        TextField("--dangerously-skip-permissions", text: $args)
            .font(.paseo(.code))
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($focusedField, equals: .args)
            .onSubmit {
                focusedField = nil
                save()
            }
            .accessibilityIdentifier("settings.terminalProfiles.args")
    }

    // MARK: Lifecycle

    private func seedIfNeeded() {
        guard !didSeed else { return }
        didSeed = true
        name = target.profile?.name ?? ""
        command = target.profile?.command ?? ""
        args = target.profile?.args?.joined(separator: " ") ?? ""
        seeded = Seeded(name: name, command: command, args: args)
    }

    // MARK: Save

    private func save() {
        guard canSave else { return }
        saving = true
        saveError = nil

        let parsedArgs = Self.parseArgs(args)
        var next = session.hostSettings.terminalProfiles
        if let existing = target.profile {
            var profile = existing
            profile.name = trimmedName
            profile.command = trimmedCommand
            profile.args = parsedArgs
            if let index = next.firstIndex(where: { $0.id == existing.id }) {
                next[index] = profile
            } else {
                next.append(profile)
            }
        } else {
            next.append(
                TerminalProfile(
                    id: Self.newProfileID(), name: trimmedName, command: trimmedCommand,
                    args: parsedArgs))
        }

        Task {
            let ok = await session.hostSettings.saveTerminalProfiles(next)
            saving = false
            if ok {
                Haptics.success()
                dismiss()
            } else {
                saveError = session.hostSettings.error ?? "The host rejected that profile."
            }
        }
    }

    /// Upstream splits on whitespace with no shell quoting: `parseArgsString` in host-page.tsx.
    private static func parseArgs(_ raw: String) -> [String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Upstream's generated ids are `profile_<time>_<random>`; the exact alphabet does not matter,
    /// only that a profile created here never collides with a shipped default's id.
    private static func newProfileID() -> String {
        let millis = Int(Date.now.timeIntervalSince1970 * 1_000)
        let suffix = UUID().uuidString.prefix(8).lowercased()
        return "profile_\(millis)_\(suffix)"
    }
}
#endif
