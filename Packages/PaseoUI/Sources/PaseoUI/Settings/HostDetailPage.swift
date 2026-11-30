#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One saved host: its appearance (name, icon, colour, badge), its connection routes and remove.
/// `Back` returns to the list. The routes section mirrors upstream `ClientHostRoutesSection`
/// (packages/app/src/screens/settings/client-hosts-page.tsx:273-420): each saved route with its
/// kind, endpoint, the Active badge and the live latency, plus Add route and a confirmed
/// remove. Removing the last route removes the host, as upstream's `removeConnection` does.
struct HostDetailPage: View {
    let session: HostSession
    let hostID: UUID

    @Environment(\.hostSwitch) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var confirmRemove = false
    @State private var routeRemoveTarget: HostSwitchEntry.Route?
    @State private var latencyByRoute: [String: Double] = [:]
    @State private var measuringRoutes: Set<String> = []
    @State private var probedRoutes: Set<String> = []

    private var host: HostSwitchEntry? {
        context?.hosts.first { $0.id == hostID }
    }

    /// Re-measure when the page appears, when the host goes online, or when its chosen route
    /// changes. The task id reads the live status through the context, so it updates with the
    /// session (SA48's observation path).
    private var latencyTaskID: String {
        guard let host else { return "none" }
        let online = (context?.hostStatus(host.id) ?? .offline) == .online
        let active = host.routes.first(where: \.isActive)?.id ?? "none"
        return "\(host.id.uuidString)-\(online)-\(active)"
    }

    var body: some View {
        PageList {
            if let host {
                HostAppearanceSection(
                    host: host,
                    detectedMachineKind: host.isCurrent ? session.serverInfo?.machineKind : nil)
                Section {
                    ForEach(host.routes) { route in
                        HostRouteRow(
                            route: route,
                            isOnline: isOnline(host),
                            latencyText: latencyText(for: route),
                            remove: { routeRemoveTarget = route }
                        )
                    }
                    ListRow(title: "Add route", systemImage: "plus") {
                        context?.addHost()
                    }
                    .panelRow()
                    .accessibilityIdentifier("settings.hosts.addRoute")
                } header: {
                    Text("How this device connects")
                } footer: {
                    Text(
                        "Saved routes this device uses to reach this host. Paseo picks the fastest available route."
                    )
                }
                Section {
                    ListRow(title: "Last connected", accessory: ListRow.Accessory.value(lastConnected(host)))
                        .panelRow()
                } header: {
                    Text("Connection")
                }
                Section {
                    Button(role: .destructive) {
                        confirmRemove = true
                    } label: {
                        Text("Remove host")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .panelRow()
                    .accessibilityIdentifier("settings.hosts.remove")
                    // On the trigger, not the page, so the dialog animates from the button.
                    .confirmationDialog(
                        "Remove host?",
                        isPresented: $confirmRemove,
                        titleVisibility: .visible
                    ) {
                        Button("Remove host", role: .destructive) {
                            context?.forgetHost(hostID)
                            // The page's host is gone: leave the pushed page instead of
                            // rendering "Host not found" on top of the Hosts list.
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Removes this host and its saved connections from this device")
                    }
                } footer: {
                    Text("Removes this host and its saved connections from this device")
                }
            } else {
                EmptyState(title: "Host not found")
                    .panelRow(Palette.background)
            }
        }
        .inlinePageTitle(host?.label ?? "Host")
        .task(id: latencyTaskID) {
            await measureActiveRoute()
        }
        .confirmationDialog(
            "Remove connection",
            item: $routeRemoveTarget,
            titleVisibility: .visible
        ) { route in
            Button("Remove", role: .destructive) {
                context?.removeRoute(hostID, route.id)
                // Removing the last route removes the host; one of several keeps this page.
                if context?.hosts.contains(where: { $0.id == hostID }) != true { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { route in
            Text("Remove \(name(of: route))? This cannot be undone.")
        }
    }

    private func isOnline(_ host: HostSwitchEntry) -> Bool {
        (context?.hostStatus(host.id) ?? .offline) == .online
    }

    private func lastConnected(_ host: HostSwitchEntry) -> String {
        guard let date = host.lastConnectedAt else { return "Never connected on this device" }
        if host.isCurrent { return "Connected now" }
        return "Last connected \(PaseoFormat.relative(date))"
    }

    private func name(of route: HostSwitchEntry.Route) -> String {
        route.endpoint.isEmpty ? route.title : "\(route.title) (\(route.endpoint))"
    }

    private func latencyText(for route: HostSwitchEntry.Route) -> String {
        if measuringRoutes.contains(route.id) { return "..." }
        if let latency = latencyByRoute[route.id] { return PaseoFormat.latency(latency) }
        // A finished probe that heard no pong is upstream's "Timeout"; a route this client
        // cannot probe (only one socket exists) reads as never measured.
        return probedRoutes.contains(route.id) ? "Timeout" : "—"
    }

    /// Probes the route the live session is on. This client holds one connection at a time, so
    /// only the current host's active route can answer; the rest keep "—".
    @MainActor
    private func measureActiveRoute() async {
        guard let host, let context, isOnline(host),
            let route = host.routes.first(where: \.isActive)
        else { return }
        measuringRoutes.insert(route.id)
        let latency = await context.measureRouteLatency(host.id, route.id)
        measuringRoutes.remove(route.id)
        probedRoutes.insert(route.id)
        latencyByRoute[route.id] = latency
    }
}
#endif
