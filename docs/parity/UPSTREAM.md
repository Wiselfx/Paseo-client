# Upstream tracking

Tracks the changes getpaseo/paseo makes after the parity audit, so the Swift iOS client stays in step.
Each upstream commit is triaged once, and the watermark below moves past it.
Triage is cheap: read the subject, glance at the paths, decide, move on.

Triaged through: f4a6d7841c (2026-12-02)

## How to triage

1. Run `docs/parity/upstream-new.sh`.
2. Decide each commit: skip, have, or todo. Decide have vs todo by grepping `Packages/` for the behaviour; use `check:` only when it truly needs a device or a running host to tell.
3. Add todo commits to the table.
4. Set the watermark to the newest sha the script printed.
5. Commit.

Skipped and have commits are NOT recorded; the watermark plus git history is the record.

## Never port (policy)

- desktop, Electron, web-only (`*.web.tsx`), Android-only, and website changes;
- plugin UI surfaces and plugin client runtime (held by policy: SN27, SN28, SN29, RC35);
- push notifications (SN19, dropped by the owner);
- app language and i18n (ST52, dropped: English only);
- the long-prompt "Show more" (CH13, dropped);
- CLI, relay, and server internals, unless the protocol or wire messages change;
- tests, CI and docs-only commits.

## Todo

| Upstream | Subject | What it means for us | Size (S/M/L) |
|---|---|---|---|
| 0b5b9b5111 | Warn when a host's daemon key changes, and keep clients out of daemon state (#11452) | Partial: the identity warning and password clearing ship; the daemon-side state guard is server code and never ported. | M |
| 5f453a2f74 | Switch providers within the same chat on durable SQLite timelines (#11410) | Partial: in-chat switching ships; `timeline_rewind_operations` is not advertised or implemented, so rewinds keep the derived-epoch path. | L |
| e06218e9f4 | Stop status rings jumping when the sidebar slides in on Android (#11591) | Partial: the shared `IndicatorHoldClock` and the 15 Hz `StatusDot` ship; the `ComposerKnot` hold-elapsed-time part is deferred because that file is voice-owned. | S |
| b34d4f5c3f | fix(daemon): clamp oversized images before they enter agent history (#5119) | Partial: the phone-side 2000 px / 4.5 MiB clamp ships; the daemon Photon clamp is server-only and absent from 0.17.4. | S |
| 914143e8b0 | Show connected clients and hosts with scopes in Devices settings (#11209) | Partial: connected clients, inbound daemons and scopes ship; the outbound connected-hosts directory (`features.connectedHosts`) is not ported, a follow-up once a host offers it. | M |
| d131b54230 | Fix Markdown collapse and layout shifts on plugin store navigation (#11691) | Partial: press-in warm-up, document-sized skeleton and a stable Details slot ship; the web WASM parse, first-frame estimate and Updates count are web-only or separate gaps. | M |
| — | Surface a local queue hidden by the host queue | After a host starts advertising `agentMessageQueue`, rows in `composer-queues.json` written by an older build are hidden and cannot be edited or sent; show them as a local-only group. | S |

## Client notes

- 6fffbb8c18 (host message queues): a local `composer-queues.json` written by a build that
  predates the host queue stays on disk after the host starts advertising `agentMessageQueue`, but
  it is hidden and never auto-uploaded (the host owns the queue). Follow-up: surface those rows as
  a local-only group so the reader can edit or send them again.
- 87427c2aa1 (voice stop): already covered by the voice repair on main (2930092298). A refused
  `setVoiceMode(false)` still reaches `.disabled`, which stops capture and lowers the keep-awake
  lock; no follow-up.

## Landed

These upstream changes are implemented in the Swift client. An entry stays here only while its
device or host check is outstanding; delete it once verified.

| Upstream | What landed | Check |
|---|---|---|
| ab5e1d6fcb | Files, the file viewer, Skills and the add-project folder browser wait while the host reconnects, then reload once per connection with no tap. | Device: open Files with the host away, bring it back, and confirm the listing appears. |
| 839d45103b | A foreground replaces a handshake stalled for 3 s; the replacement stays under the reconnect loop, so a retryable failure keeps backing off instead of parking in Failed. | Device: background the app during a stalled connect, foreground it, and confirm it keeps retrying. |
| 753947a118 | Sends wait 150 s, matching the host's run-start budget; every other request keeps 30 s. | Device: message a Codex agent that is slow to start. |
| d9497fb1e4 | The terminal reports the palette it actually paints on create, theme change and focus. The live `palette` input is gated on `terminal-palette-ownership`, so it needs daemon 0.18; daemon 0.17.4 still receives the additive `defaultColors` create field and strips it. | Device: switch light/dark with a terminal open; OSC 10/11/12 and COLORFGBG should follow. |
| 27e35a198d | The Files name filter gives up focus before opening a match, so the keyboard closes over the opened file (`WorkspaceFilesDirectoryList.open(_:)`). | Device: focus the Files filter, tap a match, and confirm the keyboard closes over the opened file. |

## Lane deviations

- `f4a6d7841c` (tighten local image path checks): `RichLocalSource.validate` is applied before
  every daemon read (`ChatController.presentInlineImage`, `ProseMarkdownImage`,
  `RichImageGrouping`), and the PaseoStore tests cover each rejected shape, including mixed-slash
  UNC and `file:`-wrapped UNC. The "no request sent" assertion lives in
  `ProseImageRequestTests`: it drives `ChatController.presentInlineImage` with a request-recording
  fake and asserts no `file_explorer_request` leaves the app. The fake is the PaseoUI harness's
  `SyntheticDaemonClient`; the package-level `FakeDaemonClient` belongs to PaseoCore.
- `cb5bcb5a60` (act on files from chat links): Reveal opens the Files page on the parent folder
  without highlighting the row. Follow-up: highlight the file in `WorkspaceFilesView` (lane 2,
  Files view), which this lane does not edit.
- `cb5bcb5a60` (continued): a `paseo-file:` link inside a table cell still gets only the web
  `soleLinkTarget` menu, so a file cell that is not a single link has no long-press actions.
  Follow-up: route `MarkdownTableCell` through `FileLinkMenuModel` once the cell can select a
  single file target.
- `d131b54230` (warm plugin overview): the listing page puts Details above the overview. This is
  a lane decision, pending owner confirmation, not part of the upstream change: a README can be
  many screens tall, so no fixed placeholder can hold its slot, and growth below Details cannot
  move what the reader is looking at. The loaded overview keeps its floor so a short README does
  not shrink the page's end. The "Overview" headers that had been added to the error and loading
  placeholders are gone.

## Deliberate deviations

Recorded where our Swift client cannot or should not match upstream exactly. Each names the
upstream sha and the check that covers the behaviour.

- **Usage poll schedule (82415b7c15, 5adfd4961c).** Upstream reads the wall clock inside its
  query hook; our SwiftUI driver (`SidebarUsageDriver`) starts a `Task` on the real clock and has
  no injected clock. The schedule itself is one pure function, `UsageModel.nextPollDelay`, and its
  hide/show continuity is pinned by `HostUsageTests.hidingAndShowingTheFooterKeepsThePollSchedule`.
  The minute countdown is pinned by the PaseoUI check
  `UsageReportClockTests.testTheRetryCountdownFollowsTheInjectedClock`, which draws the real card
  body at two fixed dates.
- **Unknown permission scopes (914143e8b0).** Upstream's `summarizePermissions` counts unique
  values, so eight known permissions plus one unknown read as "Full access". We compare against
  the nine known permissions explicitly; an unknown scope counts in the numeric pill but never
  stands in for a known permission (`ConnectedClientsStoreTests.permissionsSummarizeLikeUpstream`).

## Known gaps in ported lanes

- 5f453a2f74 (in-chat provider switch, `feature/p2-provider-switch`): a staged switch's
  `providerOptions` are never populated. The Features page is hidden while staging because it
  lists the *live* agent's features, not the provider being switched to. The switch request and
  the post-commit `agent.config.apply.request` already carry options as soon as a surface sets
  them.
- 5f453a2f74 marker copy (accepted divergence): the expandable marker's endpoint line prints the
  raw model id (`Claude (claude-opus-4) -> Codex (gpt-5)`), where upstream resolves catalogue
  labels from the providers snapshot and joins with `→`. A timeline row has no host catalogue in
  its environment, so there is nothing to resolve there; provider names use the shared fallback
  spelling (`ProviderDisplayName`). The `->` join is the lane's acceptance text.

## Archive

The full parity audit is archived in `docs/parity/PARITY.md` and `docs/parity/INTEGRATION.md`; both stay unchanged.
