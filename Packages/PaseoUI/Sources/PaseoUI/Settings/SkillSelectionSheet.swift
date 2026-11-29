#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI

/// The skill picker: "All skills" or a custom set of the bundled skills. Saving converges the
/// host's directories; a save that would delete directories asks first.
/// Upstream: `packages/app/src/agent-skills/selection-sheet.tsx`.
struct SkillSelectionSheet: View {
    let skills: AgentSkillsStore

    @Environment(\.dismiss) private var dismiss
    /// The draft form state only; the saved selection belongs to the host.
    @State private var draft: AgentSkillSelection = .all
    @State private var isSeeded = false
    @State private var saveError: String?
    @State private var pendingRemovals: [String] = []
    @State private var asksRemovals = false

    var body: some View {
        SheetScaffold(
            "Choose skills",
            detents: .large,
            confirm: SheetConfirm(
                "Save", isWorking: skills.isWorking, identifier: "settings.skills.save",
                action: save),
            onClose: {
                if !skills.isWorking { dismiss() }
            }
        ) {
            PageList {
                Section {
                    ListRow(
                        title: "All skills",
                        subtitle: "Keep every bundled skill installed, including ones added later.",
                        accessory: .toggle(allSkills))
                        .panelRow()
                        .disabled(skills.isWorking)
                }
                Section {
                    if skills.available.isEmpty {
                        Text("This host bundles no skills.")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.md)
                            .panelRow()
                    } else {
                        ForEach(skills.available, id: \.self) { name in
                            ListRow(title: name, accessory: .toggle(skillBinding(name)))
                                .panelRow()
                                .disabled(isAllSkills || skills.isWorking)
                        }
                    }
                } header: {
                    Text("Bundled skills")
                }
                if let saveError {
                    Section {
                        Text(saveError)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.failureInk)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.md)
                            .panelRow()
                    }
                }
            }
            .onAppear(perform: seed)
        }
        .interactiveDismissDisabled(skills.isWorking)
        .confirmationDialog(
            "Remove deselected skills?", isPresented: $asksRemovals, titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { confirmRemovals() }
            Button("Cancel", role: .cancel) { pendingRemovals = [] }
        } message: {
            Text(
                "\(pendingRemovals.joined(separator: ", ")) will be deleted from ~/.agents, ~/.claude, ~/.codex, and ~/.gemini/config on this host. Anything you added inside those skill folders is deleted too."
            )
        }
    }

    private var isAllSkills: Bool {
        if case .all = draft { true } else { false }
    }

    private var allSkills: Binding<Bool> {
        Binding(
            get: { isAllSkills },
            set: { next in
                // Leaving `all` keeps every currently bundled skill checked, so turning the
                // switch off is a starting point rather than a reset.
                draft = next ? .all : .custom(skills.available)
            })
    }

    private func skillBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: {
                guard case .custom(let names) = draft else { return true }
                return names.contains(name)
            },
            set: { next in
                guard case .custom(var names) = draft else { return }
                if next {
                    if !names.contains(name) {
                        names.append(name)
                        names.sort()
                    }
                } else {
                    names.removeAll { $0 == name }
                }
                draft = .custom(names)
            })
    }

    /// Seeded when the sheet opens, not whenever a status refresh hands back a new selection:
    /// that would throw away edits in progress.
    private func seed() {
        guard !isSeeded else { return }
        isSeeded = true
        draft = skills.selection ?? .all
    }

    private func save() {
        guard !skills.isWorking else { return }
        saveError = nil
        Task {
            do {
                let result = try await skills.saveSelection(draft)
                if let required = result.confirmationRequired {
                    pendingRemovals = required.removals
                    asksRemovals = true
                } else {
                    dismiss()
                }
            } catch {
                saveError = "Could not save your skill selection."
            }
        }
    }

    /// The host refused the first save because it would delete directories it was not told
    /// about, and answered with the names it found. Retry with exactly those names.
    private func confirmRemovals() {
        let removals = pendingRemovals
        pendingRemovals = []
        Task {
            do {
                let result = try await skills.saveSelection(draft, confirmedRemovals: removals)
                // Something else changed the directories while the dialog was up. Ask about the
                // new list rather than deleting it unannounced.
                if result.confirmationRequired != nil {
                    saveError = "Could not save your skill selection."
                } else {
                    dismiss()
                }
            } catch {
                saveError = "Could not save your skill selection."
            }
        }
    }
}
#endif
