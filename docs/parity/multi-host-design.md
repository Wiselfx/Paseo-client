# SA47 — several hosts connected at once, with an All-hosts view

Status: design + first vertical slice (sessions per host, aggregated agent view, per-host
reconnect). Workspace-directory merging, host filters and cross-host notifications are named as
follow-ups rather than built here.

## What upstream does

Upstream keeps one `HostRuntime` per saved daemon in one process:

- `packages/app/src/runtime/host-runtime.ts:1897` — `HostRuntimeStore` owns a map of runtimes,
  each with its own socket, reconnect/backoff and directory-sync state. `subscribeAll`
  (`:2208`) and a version counter drive every aggregated surface.
- `packages/app/src/hooks/use-aggregated-agents.ts:35` — the All-hosts list asks every host for
  its directory (`useAllDirectoryDemand`), then walks each session's agent map in
  `:88-120`, skips background and archived rows, and tags every row with `serverId` and
  `serverLabel`.
- `use-aggregated-agents.ts:128` — running agents first, then `lastActivityAt` descending.
- `use-aggregated-agents.ts:65-157` — object/array identity is preserved across renders and the
  sort result is returned by reference when unchanged. This exists because the list re-renders
  on every agent delta; dropping it caused regressions (`c4d544baf`, `5f645d6b7`, `d426088c3`).
- `use-aggregated-agents.ts:163-169` — `isInitialLoad` / `isRevalidating` come from each host's
  runtime directory status, not from the rows' count.
- `packages/app/src/components/hosts/host-picker-constants.ts:1-19` — `ALL_HOSTS_OPTION_ID`
  (`__all_hosts__`) is a picker value, not a host; `getHostPickerLabel` falls back to
  "All hosts". Test: `host-picker.test.tsx:1-19`.
- The sidebar is not switched by a host picker. `a49c658d1` merged workspaces across hosts and
  removed the global active-host model. Projects merge by shared `projectKey`
  (`packages/app/src/projects/workspace-structure.ts:162-166`); workspace keys are
  `serverId:workspaceId` (`:98`), so two hosts' identical workspace ids never collide.
- Two clones with the same `projectKey` on one host stay separate (`canUseSharedKey`, `:162`);
  project order must not choose which clone joins a remote host's copy
  (`workspace-structure.test.ts:76-127`).
- Host labels appear on every row once the visible set spans more than one host
  (`shouldShowSidebarHostLabels`, `sidebar-workspaces-view-model.ts:464`), and only then.
  Single-host stays unchanged. Fix: `9b6aa9939`.

Reconnect gotchas from the fix history:

- A healthy selected socket must not be replaced by a stale alternate probe
  (`8cc8e1200`, `03adc4d4b`); a disconnected direct link must fail over to relay
  (`4673ab190`).
- Returning from background with several saved connections must not reconnect the selected
  host twice (`b0a8a5db6`).
- Reconnect keeps running while backgrounded and is nudged on foreground
  (`d779514f1`, `b21c004ff`).
- One host's reconnect resyncs only that host's directory, conversations and subscriptions.

## Our architecture after this change

### One session per host

`HostFleet` (`Packages/PaseoCore/Sources/PaseoStore/HostFleet.swift`) holds:

- `sessions: [UUID: HostSession]` — the saved-host id owns the session. `HostSession` remains
  the only owner of a daemon's agents, workspaces, conversations and reconnect loop.
- `hosts: [FleetHost]` — saved-host id, display label, daemon server id once known.
- `primaryHostID` — the host whose `HostSession` the existing shell (`ShellView`,
  `PaseoSidebar`, composer) renders. The single-host app has exactly one entry, so every code
  path behaves as before.
- `AggregatedAgent` rows carry `hostID`, `hostLabel`, `serverID` and the `AgentSnapshot`.
  Identity is `"<hostID>:<agentID>"`; a bare agent id is never assumed unique.

Ownership rule: an agent belongs to the session that returned it. Conversations, drafts,
terminals, file reads and permission answers always go through that session. The fleet never
copies or mutates a session's stores.

### App wiring

`AppModel` remains the only place that creates a `DaemonConnection`:

- A successful primary connect attaches its `HostSession` to the fleet and makes it primary.
- After the primary settles, every other saved host is connected in the background (one task
  each). Background failures are recorded on the fleet and never replace the shell with the
  connect screen and never prompt for a relay password.
- `switchToHost` reuses an already-connected session; it reconnects only when the saved host has
  no session yet. Switching no longer tears down the previous host.
- `disconnect()` tears down every session and connection; `removeHost` detaches only that host.
- `reconnectHosts()` calls `reconnectNow()` on every session; it runs on foreground and on the
  network coming back, in addition to the primary host's existing toast watcher.
- Notifications' permission actions look up the host by daemon server id across the fleet
  instead of assuming the primary.

### Sidebar aggregation

When more than one host is connected, `PaseoSidebar` renders `SidebarAllHostsAgents` above the
single-host directory. We do not add upstream's `__all_hosts__` sentinel to
`HostSwitchContext`: its entries are saved-host UUIDs, and the All-hosts surface here is a
section, not a selectable saved host (the sentinel fits upstream's history/command-center
filters, SA40).

- Rows come from `HostFleet.aggregatedAgents` (running first, then
  `lastActivityAt ?? updatedAt` descending, ties by `"<hostID>:<agentID>"` for a stable order).
- Every row names its host; a row from another host switches the primary session and routes the
  agent deep link, so the composer always belongs to the agent's own host.
- With one host the section is absent; the existing directory is unchanged.

This slice does not merge the host-local workspace directories. The design for that is:
`buildFleetWorkspaceStructure` mirrors upstream `workspace-structure.ts` — merge projects by
`projectKey` only when that key is unique on its host, key workspaces by `serverId:workspaceId`,
keep project rows ordered by name and workspace rows by the existing sidebar sort, and store a
workspace's owning host id on the row so every action resolves `fleet.session(for:)`. It lands
after this slice because every sidebar row action (archive, pin, labels, rename, terminals) must
first become host-addressed.

### Composer

The composer stays bound to `primaryHostID`'s session. Opening an agent from the All-hosts
section first makes its host primary, so the draft/composer never sends to the wrong daemon.
Cross-host drafts (start a session on host B while reading host A) are a follow-up; upstream
does this with an explicit host chooser on the New-workspace screen.

## Failure modes and invariants

- A background host that refuses a password is marked failed and retried on the next foreground;
  it never opens the password sheet by itself.
- Adding a host through Scan/Paste pairing while connected keeps the existing sessions; only the
  new connection becomes primary. The Direct-connection sheet still goes through the standalone
  connect screen and therefore disconnects the fleet; making that form additive is the next small
  change.
- Archived agents are filtered out of the aggregate, and so are agent-level background agents:
  `AgentSnapshot` decodes the daemon's `background` flag (upstream `agent.background`,
  use-aggregated-agents.ts:95). The client still does not advertise `background_agents`: the
  daemon only includes agent-level background agents in inclusive reads for sources with that
  capability (`resolveBackgroundVisibility`, session.ts), and the single-host directory and tabs
  do not hide them yet. Until they do, the aggregate's `background == true` filter is defensive.
- Aggregation is computed from session properties inside the observing view body, so a delta on
  any host invalidates the list; no per-delta copies are cached outside the sessions.

## Verification

- `HostFleetTests` (PaseoStore): cross-host aggregation, host labels, running-first and
  recency order, archived exclusion, detach/primary selection, and that one host reconnecting
  resyncs only its own agents.
- `MultiHostHarnessTests` (PaseoUI, simulator CI): hosts the real `SidebarAllHostsAgents` over two
  synthetic sessions, reads the inert `SidebarAllHostsProbe` row sink (SwiftUI does not build its
  accessibility tree in a unit-test host, so row identifiers cannot be counted there), measures
  the section's laid-out height, and times repeated aggregation.

## Not verifiable here

- A real second daemon over the network, relay failover between connections, and background
  foreground/background reconnect. Only a device with two reachable daemons proves those.
- Password/relay-password prompts and Keychain behaviour for the second host.
- Widget/Spotlight/notification aggregation across hosts (intentionally out of this slice).
