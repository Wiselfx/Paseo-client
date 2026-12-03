#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Agents → Orchestration skills, one row: whether the bundled help, plugin and
/// orchestration skills are installed, a gear that opens the skill picker, and Update when the
/// installed copy lags behind the bundle.
/// Upstream: `packages/app/src/agent-skills/index.tsx` `AgentSkillsRow`.
struct AgentSkillsRow: View {
    let skills: AgentSkillsStore

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var choosing = false
    @State private var pendingInstalled: Bool?
    @State private var confirmingUninstall = false
    @State private var confirmingUpdate = false

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.md) {
                    labels
                    trailingControls
                }
            } else {
                HStack(spacing: Space.md) {
                    labels
                    Spacer(minLength: Space.sm)
                    trailingControls
                }
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
        .sheet(isPresented: $choosing) {
            SkillSelectionSheet(skills: skills)
        }
        .task {
            // Refreshed every time the row comes into view, like upstream's useFocusEffect: the
            // daemon may have auto-updated skills, and the status is cheap to read.
            await skills.load()
        }
        // The switch reflects the daemon's answer, so a completed install or uninstall, or a
        // failed one, clears the intent the person expressed.
        .onChange(of: skills.isInstalled) { _, _ in clearPending() }
        .onChange(of: skills.error) { _, _ in clearPending() }
        .onChange(of: skills.isWorking) { _, working in if !working { clearPending() } }
    }

    /// The title and the explanatory line, shared by the horizontal and accessibility layouts.
    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Paseo skills")
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
            Text(
                skills.needsUpdate
                    ? "Update available"
                    : "Install bundled help, plugin, and orchestration skills"
            )
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var trailingControls: some View {
        HStack(spacing: Space.md) {
            if skills.needsUpdate {
                Button(skills.isWorking ? "Working…" : "Update") { confirmingUpdate = true }
                    .font(.paseo(.callout))
                    .frame(minHeight: Metrics.hitSize)
                    .contentShape(.rect)
                    .buttonStyle(.paseoPress)
                    .disabled(skills.isWorking)
                    .accessibilityLabel("Update Paseo skills")
                    .accessibilityIdentifier("settings.skills.update")
                    .confirmationDialog(
                        "Update Paseo skills?", isPresented: $confirmingUpdate,
                        titleVisibility: .visible
                    ) {
                        Button("Update") {
                            Haptics.medium()
                            Task { await skills.reconcile() }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(skills.updateMessage)
                    }
            }
            Button { choosing = true } label: {
                Image(systemName: "gearshape")
                    .font(.glyph(.regular, weight: .regular))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.paseoPress)
            .disabled(skills.status == nil || skills.isWorking)
            .accessibilityLabel("Choose skills")
            .accessibilityIdentifier("settings.skills.choose")
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Palette.toggleTint)
                .disabled(switchIsDisabled)
                .accessibilityLabel("Paseo skills")
                .accessibilityIdentifier("settings.skills.enabled")
                .confirmationDialog(
                    "Uninstall Paseo skills?", isPresented: $confirmingUninstall,
                    titleVisibility: .visible
                ) {
                    Button("Uninstall", role: .destructive) {
                        Haptics.medium()
                        Task { await skills.uninstall() }
                    }
                    Button("Cancel", role: .cancel) { clearPending() }
                } message: {
                    Text(
                        "Removes all Paseo orchestration skills from ~/.agents, ~/.claude, ~/.codex, and ~/.gemini/config on this host."
                    )
                }
        }
    }

    /// The switch reflects the host, not the tap: it stays on until the daemon reports the
    /// uninstall, and stays off until it reports the install.
    private var isOn: Binding<Bool> {
        Binding(
            get: { pendingInstalled ?? skills.isInstalled },
            set: { next in
                Haptics.selection()
                if next {
                    pendingInstalled = true
                    Task { await skills.reconcile() }
                } else {
                    pendingInstalled = false
                    confirmingUninstall = true
                }
            })
    }

    /// Drops the person's intent once the daemon has answered, so the switch shows the host's
    /// state again. A failed action arrives through `error`, which reverts the same way.
    private func clearPending() {
        guard pendingInstalled != nil else { return }
        withAnimation(Motion.feedback.resolved(reduceMotion: reduceMotion)) {
            pendingInstalled = nil
        }
    }

    /// Nothing picked means nothing to install; the gear is the way forward.
    private var switchIsDisabled: Bool {
        skills.status == nil || skills.isWorking || (!skills.isInstalled && !skills.hasSelectedSkills)
    }
}
#endif
