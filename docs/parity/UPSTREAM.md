# Upstream tracking

Tracks the changes getpaseo/paseo makes after the parity audit, so the Swift iOS client stays in step.
Each upstream commit is triaged once, and the watermark below moves past it.
Triage is cheap: read the subject, glance at the paths, decide, move on.

Triaged through: e5edb6efd5 (2026-12-01)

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
| 82415b7c15 | feat(usage): live Claude and Codex usage telemetry and poll schedule fix (#11170) | Claude and Codex usage numbers move as soon as the host sees a rate-limit change, instead of only on pull-to-refresh or the next five-minute poll. | S |
| eae885fba4 | fix(app): hold back a closing code fence while it is still being typed (#7006) | While a reply streams, the one or two backticks of a code block's closing fence no longer flash as a line of code before the block closes. | S |
| 0d215ecf29 | fix(app): keep the composer's focus border neutral (#11272) | The composer card shows a neutral gray border while you type in it; ours keeps the same hairline border focused or not. | S |
| 08298dcc10 | Show an agent's thinking level when its model does not list it (#10937) | An agent whose thinking level is missing from its model's list shows no level in the composer and no check in the picker; it should show and check that level. | S |
| 27e35a198d | fix(app): close the keyboard when opening a file from the Files tree (#11320) | check: on a device, focus the Files filter, tap a match, and confirm the keyboard closes over the opened file; if it stays up, resign the field's focus in `WorkspaceFilesDirectoryList.open(_:)`. | S |
| 3abb0cb18e | Leave unexpanded Windows variable paths unlinked in chat (#11228) | A Windows path with an unexpanded variable such as `%USERPROFILE%\notes\a.txt` turns its last segment into a link to a file that is not there; it should stay plain text. | S |
| 96fee23fbd | Switch Direct connection between Form and URI modes (#11402) | The direct connection form can switch between separate host and port fields and one pasted address, carrying the text across; ours has an Advanced URI field that does not convert. | S |
| 839d45103b | Reconnect promptly when the app returns to a stalled handshake (#10348) | Returning to the app while a connect attempt started in the background is stuck on Connecting waits out the 15 s handshake timeout instead of retrying at once. | S |
| bd20e3fe98 | fix(app): keep Markdown table <br> line breaks inside their cells (#9587) | A `<br>` inside a Markdown table cell, or anywhere in a reply, shows as literal text instead of a line break. | S |
| c9ec9863ba | Keep worktrees with uncommitted changes when archiving (#11430) | Archiving a worktree after confirming its uncommitted-changes warning must ask the host to force removal; our archive request has no force flag, so a current host keeps the folder. | S |
| 7454db9b0d | Show when a worktree archive is pending (#11519) | Tapping Archive on a worktree shows nothing while the host checks it, so people tap again; the row should show a quiet spinner and ignore repeat taps until the warning or the archive starts. | S |
| 5140065373 | fix(app): send with hardware-keyboard Return on iPhone (#11537) | With a hardware keyboard, Return inserts a newline in the composer and only Command-Return sends; upstream sends on Return on iPad and iPhone. | S |
| 753947a118 | fix: 协调 Codex 启动与消息发送的超时期限 (#11547) | Sending a message to an agent that is slow to start (Codex) fails with a timeout after 30 s, while the host waits up to 120 s; upstream now allows 150 s. | S |
| b6220fd9c6 | Show the host icon with a status dot on host selectors (#11568) | Host pickers in Schedules and History show a generic dot or just the name; they should show each host's icon in its colour with a connection-status dot. | S |
| 9815d68f3b | Redesign model selection across desktop, phones, and provider settings (#11186) | Model pickers list older Claude releases that the host marks legacy among the current models; they should fold under an "Older models" row. Shown-first ordering is already in place. | S |
| d9497fb1e4 | fix(terminal): report active light/dark palette for OSC, COLORFGBG, and live DEC 2031 theme switches (#11163) | Terminal programs see a dark palette whatever the app theme, because we never send the terminal's colours; send them on create and on theme change so OSC colour queries, COLORFGBG and light/dark switches match. | M |
| c026b27639 | Polish model picker stability, rails, and Agent settings profiles (#11280) | Agent settings Home has no Profiles card; add one above Model, open for a new chat and collapsed for a running agent, instead of profiles living only inside the Model page. | M |
| 95cc11ab7b | Put agent tools behind one Enable tools setting with tool groups (#11189) | The Agents settings page still shows the old Enable Paseo tools and Browser tools switches; a current host uses one Enable tools switch with orchestration, schedules, change request and browser groups, so ours may change nothing. | M |
| 0b5b9b5111 | Warn when a host's daemon key changes, and keep clients out of daemon state (#11452) | Opening a pairing link for a saved host whose daemon key changed shows the ordinary changed-connection sheet; it should warn "Host identity changed" with both fingerprints, and replacing the key should clear the saved password. | M |
| 82ef763fc2 | fix(markdown): stabilize incomplete Markdown while streaming (#11572) | A reply that is still streaming shows half-formed emphasis, links, headings, list markers and tables as raw text before they snap into place; hold or close them until they complete. | M |
| 914143e8b0 | Show connected clients and hosts with scopes in Devices settings (#11209) | Devices settings lists the connected clients and hosts, with the scopes each one holds. | M |
| cb5bcb5a60 | feat(app): act on files from chat links, file tabs, and a filterable Files tree (#11073) | Long-pressing a file link in chat offers nothing; it should offer the Files view's file actions (Reveal in Files, Copy path, Share), as Files rows do. | M |
| af36a85a8f | Share workspace services through tunnel providers and remove the service proxy (#11490) | A running workspace service can be shared at a public link from the Scripts menu through a tunnel provider and closed again; the old proxy addresses are gone, so today the phone only gets a localhost address it cannot reach. | L |
| 5f453a2f74 | Switch providers within the same chat on durable SQLite timelines (#11410) | A chat can switch to another provider mid-conversation, keeping its history with a switch marker in the timeline. | L |
| 6fffbb8c18 | feat: unify and persist agent message queues on the daemon (#11424) | Queued messages are kept on the host, so they survive an app restart and show on every device. | L |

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

## Archive

The full parity audit is archived in `docs/parity/PARITY.md` and `docs/parity/INTEGRATION.md`; both stay unchanged.
