# Upstream tracking

Tracks the changes getpaseo/paseo makes after the parity audit, so the Swift iOS client stays in step.
Each upstream commit is triaged once, and the watermark below moves past it.
Triage is cheap: read the subject, glance at the paths, decide, move on.

Triaged through: e5edb6efd5 (2026-12-01)

## How to triage

1. Run `docs/parity/upstream-new.sh`.
2. Decide each commit: skip, have, or todo. "Have" means our app already does it; check with a quick grep in `Packages/`. When unsure between have and todo, choose todo and start its cell with `check:`.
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
| 82415b7c15 | feat(usage): live Claude and Codex usage telemetry and poll schedule fix (#11170) | check: Claude and Codex usage numbers update as soon as the host reports a change, not only on the next poll. | S |
| eae885fba4 | fix(app): hold back a closing code fence while it is still being typed (#7006) | check: While a reply streams, a half-typed closing code fence no longer flashes as a line of code. | S |
| aa957c9ca9 | fix(app): show focus on the composer frame (#11097) | check: The composer frame shows a focus border while you type in it, as the other inputs do. | S |
| 08298dcc10 | Show an agent's thinking level when its model does not list it (#10937) | check: An agent's thinking level shows in the composer and the model picker even when its model's list leaves that level out. | S |
| 990721e134 | fix(app): keep agent metadata after reload (#11265) | check: Agents keep their names and details after an app relaunch instead of showing a blank list until the host answers. | S |
| df45627da5 | fix(app): measure and draw SVG files in native image previews (#9094) | check: SVG files show as pictures in the file view instead of an empty panel. | S |
| 0d215ecf29 | fix(app): keep the composer's focus border neutral (#11272) | check: The focused composer frame uses a neutral gray border, not the accent color. | S |
| e1bb1f8ff1 | Quieter, consistent indent guides in the file trees (#11299) | check: File tree indent guides are quieter and keep the same weight in every theme. | S |
| 27e35a198d | fix(app): close the keyboard when opening a file from the Files tree (#11320) | check: Opening a match from the Files filter closes the keyboard so the opened file is not covered. | S |
| d059fcfd10 | Show Schedules when a saved host is still connecting (#11361) | check: The schedules list shows its results while another saved host is still connecting, instead of loading forever. | S |
| 614b4d3860 | Open Profiles first and even out row heights in mobile Agent settings (#11371) | check: On a phone, a new chat's agent settings open with Profiles expanded when profiles exist. | S |
| c77a53ffdc | fix(app): hold the launch splash until the restored workspace is on screen (#11348) | check: A cold start keeps the launch screen up until the restored workspace is on screen, without a chain of spinners. | S |
| 3abb0cb18e | Leave unexpanded Windows variable paths unlinked in chat (#11228) | check: Paths with unexpanded Windows variables such as `%USERPROFILE%` stay plain text in chat instead of becoming links. | S |
| a9c98a187d | Choose an available model for new session defaults (#9052) | check: A new chat starts on a model the host still offers, not a remembered model that is no longer available. | S |
| f81d433afc | fix(app): keep batched user messages on distinct timeline row keys (#11324) | check: User messages that arrive in the same batch each stay visible as their own row in the transcript. | S |
| 75abc739e6 | Fix header taps scrolling panes to the top on iOS (#11262) | check: Tapping a pane header no longer scrolls that pane to the top. | S |
| 96fee23fbd | Switch Direct connection between Form and URI modes (#11402) | check: The direct connection form can switch between separate host and port fields and a single pasted address. | S |
| 839d45103b | Reconnect promptly when the app returns to a stalled handshake (#10348) | check: Returning to the app reconnects promptly even when the last connection attempt stalled. | S |
| bd20e3fe98 | fix(app): keep Markdown table <br> line breaks inside their cells (#9587) | check: A `<br>` inside a Markdown table cell breaks the line instead of showing as literal text. | S |
| 397d1e14d6 | fix(app): Keep chats synchronized after online connection replacement (#11029) | check: Chats stay in sync when the host connection is replaced while the app is online. | S |
| 37cb22dac8 | Allow slow provider discovery to finish in project suggestions (#11438) | check: Project suggestions wait for a slow provider to finish instead of dropping its results. | S |
| 8f696db2f2 | Fix timeline sync when reopening a cached chat (#11464) | check: Reopening a cached chat syncs its timeline without showing a stale view. | S |
| e350293d13 | fix(app): apply content font size to existing chat messages (#11469) | check: A change to the message text size applies to messages already on screen, not only to new ones. | S |
| 81357c6e7b | fix(app): keep the Restoring screen up until a restored workspace is ready (#11486) | check: The Restoring screen stays up until the restored workspace is ready to show. | S |
| 0437922aff | fix(app): preserve filesystem roots in Explorer paths (#11206) | check: Absolute paths keep their leading slash in the Files view, so the filesystem root stays reachable. | S |
| 7454db9b0d | Show when a worktree archive is pending (#11519) | check: Archiving a worktree shows that the archive is pending until it finishes. | S |
| 5140065373 | fix(app): send with hardware-keyboard Return on iPhone (#11537) | check: With a hardware keyboard on iPhone, Return sends the message. | S |
| 753947a118 | fix: 协调 Codex 启动与消息发送的超时期限 (#11547) | check: Codex agents that take a while to start no longer hit a spurious send timeout. | S |
| b6220fd9c6 | Show the host icon with a status dot on host selectors (#11568) | check: Host pickers show each host's icon with a status dot for its connection state. | S |
| 16b4c0b25c | Show archiving with a neutral trailing spinner instead of the Working ring (#11574) | check: An archiving workspace shows a neutral spinner, not the working ring. | S |
| 0a0544fa4f | fix(app): keep chat loading minimal and stop post-load Updating messages flash (#11575) | check: Opening a chat shows one quiet loading state, and the "Updating messages" banner no longer flashes after the chat loads. | S |
| 43aaf62c7d | fix: prevent workspace update storms on reconnect and batch client directory commits (#11145) | check: Reconnecting to a host with many workspaces no longer stalls or freezes the app. | M |
| d9497fb1e4 | fix(terminal): report active light/dark palette for OSC, COLORFGBG, and live DEC 2031 theme switches (#11163) | check: Terminal programs see the app's light or dark palette from their first byte, so colors and theme switches match the app. | M |
| 6ec8941943 | fix(server): report a delegated agent's turn ends as compact tool calls until it settles (#11175) | check: Subagent notices (finished, errored, needs permission, closed) show as compact tool-call rows instead of message bubbles. | M |
| c026b27639 | Polish model picker stability, rails, and Agent settings profiles (#11280) | check: Agent settings shows Profiles in a collapsed card above Model. | M |
| c9ec9863ba | Keep worktrees with uncommitted changes when archiving (#11430) | check: Archiving a worktree with uncommitted changes keeps its folder on the host instead of deleting it. | M |
| 95cc11ab7b | Put agent tools behind one Enable tools setting with tool groups (#11189) | check: Agent tools sit behind one Enable tools switch, with groups for orchestration, schedules, change requests and browser. | M |
| af36a85a8f | Share workspace services through tunnel providers and remove the service proxy (#11490) | check: A workspace service can be opened as a public link through a tunnel provider, and closed again from the app. | M |
| 0b5b9b5111 | Warn when a host's daemon key changes, and keep clients out of daemon state (#11452) | check: A host whose daemon key changed shows a warning and asks before the app trusts the new key. | M |
| 82ef763fc2 | fix(markdown): stabilize incomplete Markdown while streaming (#11572) | check: A reply that is still streaming keeps its Markdown stable, with no flicker from half-formed lists, code and links. | M |
| 914143e8b0 | Show connected clients and hosts with scopes in Devices settings (#11209) | Devices settings lists the connected clients and hosts, with the scopes each one holds. | M |
| cb5bcb5a60 | feat(app): act on files from chat links, file tabs, and a filterable Files tree (#11073) | check: Tapping a file link in chat offers the same file actions as the Files view, so a linked file opens the same way from either place. | L |
| 9815d68f3b | Redesign model selection across desktop, phones, and provider settings (#11186) | check: Model pickers can list the models you choose first, and older Claude models fold away as legacy entries. | L |
| 5f453a2f74 | Switch providers within the same chat on durable SQLite timelines (#11410) | A chat can switch to another provider mid-conversation, keeping its history with a switch marker in the timeline. | L |
| 6fffbb8c18 | feat: unify and persist agent message queues on the daemon (#11424) | Queued messages are kept on the host, so they survive an app restart and show on every device. | L |

## Archive

The full parity audit is archived in `docs/parity/PARITY.md` and `docs/parity/INTEGRATION.md`; both stay unchanged.
