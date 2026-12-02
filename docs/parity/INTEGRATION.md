# Integration report — parity work on `parity/integration`

Rows are the 144 partial/missing rows in `PARITY.md` section 2 (the 172 rows already marked *have* are not repeated).
Checks run at the head: `unsigned-ipa.yml`, `core-tests.yml`, `transcript-harness.yml`; results are in the harness table at the end.

Status values: **done** (implemented and merged), **partial** (merged, with the stated gap), **skipped** (not implemented; reason given).

## Summary

| Area | Rows in PARITY.md | Done | Partial | Skipped |
|---|---|---|---|---|
| Chat and transcript | 17 | 16 | 0 | 1 |
| Composer and input | 20 | 18 | 2 | 0 |
| Dictation and voice | 13 | 12 | 0 | 1 |
| Sessions, agents, workspaces | 23 | 18 | 4 | 1 |
| Git, files, terminal | 21 | 20 | 0 | 1 |
| Settings, hosts, pairing | 24 | 20 | 1 | 3 |
| Schedules, notifications, plugins, links | 20 | 12 | 4 | 4 |
| Rich content and artifacts | 6 | 5 | 0 | 1 |
| **Total** | **144** | **121** | **11** | **12** |

## Held and dropped items

- **Held (plugin UI, per PLUGINS policy — never render plugin-provided UI):** SN27 plugin surfaces, SN28 plugin UI contribution host, SN29 plugin client runtime, RC35 plugin file panels. SN26 is done for the management/logs half; the plugin-supplied settings host stays held with SN29.
- **Dropped by the user:** SN19 remote push, ST52 app language, CH13 long-prompt Show more. Do not reintroduce.
- **N/A on iOS:** DV10, GT59, SA50, ST53, ST59.

## Rows by area

### Chat and transcript

| ID | Status | Note |
|---|---|---|
| CH13 | skipped | Skipped — dropped by the user (long-prompt Show more). Prompts render in full. |
| CH30 | done | Markdown: admonition callouts and link long-press menu |
| CH39 | done | Permission and question cards: failure retry and dismiss behaviour |
| CH41 | done | Permission and question cards: failure retry and dismiss behaviour |
| CH20 | done | Transcript: per-turn metrics in the turn footer |
| CH36 | done | Plan cards: history outcome and pending-approval actions |
| CH37 | done | Plan cards: history outcome and pending-approval actions |
| CH11 | done | Transcript: prompt outline rail |
| CH18 | done | Transcript: Markdown copy and turn duration label |
| CH19 | done | Transcript: Markdown copy and turn duration label |
| CH22 | done | Markdown: admonition callouts and link long-press menu |
| CH46 | done | Transcript: retry after a background-work failure |
| CH47 | done | Transcript: timeline sync status states |
| CH48 | done | Transcript: speak tool-call row |
| CH29 | done | Markdown: forge shorthand and agent command links |
| CH33 | done | Transcript: tool-call details as a sheet on compact widths |
| CH45 | done | Transcript: archive subagents |

### Composer and input

| ID | Status | Note |
|---|---|---|
| CP4 | done | Keyboard: Escape interrupts the running agent |
| CP22 | done | Composer: @file mention ranking, recents and quoting |
| CP24 | done | Model picker: search and filter |
| CP32 | done | Composer queue: full list and send-now rollback |
| CP34 | done | Composer queue: full list and send-now rollback |
| CP12 | done | Composer queue: attachments and relaunch persistence |
| CP15 | done | Composer: workspace-file attachment pill and external drop |
| CP19 | done | Composer: slash and @file menus in the draft |
| CP20 | partial | Client slash commands done; no source tag/icon for Paseo-provided commands. |
| CP21 | done | Composer: arrow-key recall of sent messages |
| CP25 | done | Saved agent profiles in the composer model picker (composer-controls fix pass). |
| CP31 | done | Composer queue: attachments and relaunch persistence |
| CP41 | done | Composer: mic and voice entry in full screen |
| CP43 | done | Transcript: above-composer tracks |
| CP6 | done | Keyboard: chords, model/effort/mode cycles and sidebar shortcuts |
| CP10 | done | Composer: workspace-file attachment pill and external drop |
| CP5 | partial | All chords except keyboard voice-mute: upstream binds it to bare Space, which would eat spaces in every text field; needs a product decision on a chord. The primary button mute tap works. |
| CP14 | done | Composer: auto-attach issue and PR references |
| CP16 | done | Composer: review feedback as an editable pill |
| CP45 | done | Composer: import an existing session pill |

### Dictation and voice

| ID | Status | Note |
|---|---|---|
| DV28 | done | Voice: keep the screen awake for the whole session |
| DV24 | done | AEC warm-up: 2.0 s dropped from the first reply chunk while capture is live; capture start never discards (upstream parity). |
| DV23 | done | Barge-in: capture stays live through waiting and replay; only the lane ending stops it. |
| DV4 | done | Dictation: wire the speech-provider settings into dictation |
| DV2 | done | Dictation: daemon speech-to-text stream |
| DV3 | done | Dictation: switch and capability gating |
| DV27 | done | Voice: interruption and route-change recovery |
| DV8 | done | Dictation: processing, failure and interruption states |
| DV9 | done | Dictation: processing, failure and interruption states |
| DV11 | done | Dictation: processing, failure and interruption states |
| DV21 | done | Voice: speaking indicator from server VAD |
| DV13 | done | Dictation: voice-processing capture |
| DV10 | skipped | Skipped — N/A on iOS: upstream emits the paused state only on Android. |
| 87427c2aa1 | covered | Voice: `stop()` releases the microphone and lands at `.disabled` even when the `set_voice_mode` send fails; test only, behaviour already matched. |

### Sessions, agents, workspaces

| ID | Status | Note |
|---|---|---|
| SA47 | done | Multi-host: several hosts connected at once, All-hosts view, per-host routing, cross-host notifications. One product follow-up: DraftStore.lastScreen is a single global slot (A→B→A lands on a host's first agent, not the last one opened). |
| SA14 | done | Sidebar rows: title source, checks, service state, host, pending badge |
| SA34 | partial | Stop/interrupt from the session and workspace menus done; no disabled "Cancelling agent" state while a cancel is in flight. |
| SA2 | done | Sidebar: group by status and by label |
| SA5 | done | Sidebar: manual order, last-prompt sort, host and project filters |
| SA8 | partial | CI checks and the running service are shown; the host name is not drawn (blocked by an upstream gate). |
| SA9 | done | Sidebar: manual order, last-prompt sort, host and project filters |
| SA15 | done | Sidebar: multi-select and bulk archive |
| SA20 | done | Sidebar: restore and search archived workspaces |
| SA23 | done | Add project: folder browser, new folder, clone by URL |
| SA28 | partial | Launch creates the workspace and terminal, but does not navigate to the created terminal (upstream does). |
| SA48 | done | Host picker: live online/offline/reconnecting status |
| SA40 | done | History: cross-host history with host filter |
| SA3 | done | Sidebar: group by status and by label |
| SA6 | done | Sidebar rows: title source, checks, service state, host, pending badge |
| SA22 | partial | Model, thinking, mode and grouping actions done; profile-apply and the plan/fast toggles are not implemented (no atomic applyAgentConfig request; toggle UI needs a product decision). |
| SA26 | done | Sidebar: new workspace from the project header |
| SA33 | done | Menus: copy resume command, stop and interrupt agent |
| SA24 | done | Add project: folder browser, new folder, clone by URL |
| SA25 | done | Add project: folder browser, new folder, clone by URL |
| SA35 | done | Session tabs: close above, below and others |
| SA54 | done | Keyboard: chords, model/effort/mode cycles and sidebar shortcuts |
| SA50 | skipped | Skipped — N/A on iOS: remote SSH is Electron-only upstream. |

### Git, files, terminal

| ID | Status | Note |
|---|---|---|
| GT6 | done | Changes: diff scope modes |
| GT12 | done | Git: pull-and-push, MR wording, auto-merge methods |
| GT40 | done | File browser: find files by name |
| GT4 | done | Diff: side-by-side layout toggle |
| GT14 | done | Git: merge branch into local base |
| GT15 | done | New workspace: existing branch and existing worktree |
| GT16 | done | New workspace: start from a PR or MR |
| GT17 | done | New workspace: existing branch and existing worktree |
| GT28 | done | PR: check details drill-down |
| GT34 | done | Workspaces: inspect and restore recoverable workspaces |
| GT48 | done | Terminal: saved launch profiles and editor |
| GT51 | done | Terminal: find text in output |
| GT5 | done | Diff: jump to file picker |
| GT24 | done | Git: pull-and-push, MR wording, auto-merge methods |
| GT26 | done | Git: pull-and-push, MR wording, auto-merge methods |
| GT31 | done | Forge: CLI and auth setup copy for non-GitHub forges |
| GT50 | done | Terminal: copy terminal ID |
| GT2 | done | Changes: changed files grouped into a tree |
| GT22 | done | Changes: commit graph lanes |
| GT30 | done | Forge: Gitea, Forgejo and Codeberg handling |
| GT59 | skipped | Skipped — N/A on iOS: desktop-only open-in-editor/file-manager. |

### Settings, hosts, pairing

| ID | Status | Note |
|---|---|---|
| ST26 | done | Provider settings: add from the ACP catalogue |
| ST27 | partial | Install/update/remove and progress done; the provider-list row version/update summary and the ACP-catalog install-guide fallback are not built. |
| ST52 | skipped | Skipped — dropped by the user (no app-language catalogue). |
| ST25 | done | Provider settings: detail sheet with docs, remove and install |
| ST13 | done | Settings: configure a saved host without switching |
| ST16 | done | Settings: Tailscale status and control |
| ST19 | done | Settings: update the host daemon with progress |
| ST30 | done | Settings: agent profile editing |
| ST33 | done | Settings: orchestration skills install and update |
| ST38 | done | Settings: host usage page |
| ST43 | done | Settings: per-event notification toggles |
| ST47 | done | Appearance: app theme and syntax theme |
| ST51 | done | Appearance: app theme and syntax theme |
| ST11 | done | Hosts: multiple connection routes with latency |
| ST7 | done | Onboarding: advanced connection URI schemes |
| ST35 | done | Settings: metadata generation instructions |
| ST46 | done | Settings: sidebar header and footer rows |
| ST56 | done | Settings: What's new in-app release notes |
| ST12 | done | Settings: host name, icon, colour and badge |
| ST28 | done | Settings: shown models order and reset |
| ST49 | done | Appearance: font family, interface size, content width |
| ST50 | done | Appearance: font family, interface size, content width |
| ST53 | skipped | Skipped — N/A on iOS: upstream setup modal never opens on native phones. |
| ST59 | skipped | Skipped — N/A on iOS: desktop/web-only settings. |

### Schedules, notifications, plugins, links

| ID | Status | Note |
|---|---|---|
| SN19 | skipped | Skipped — dropped by the user (no remote push while the app is closed). |
| SN2 | done | Schedules: Active and Ended filter |
| SN7 | partial | Host picker in the schedule create form is missing; with a fleet, New uses the filtered host. Its dependency branch had no commits. |
| SN8 | done | Schedules: project directory or new worktree |
| SN25 | done | Settings: plugins on or off per host |
| SN3 | done | Schedules: cross-host list with host filter |
| SN20 | done | Settings: host-synced notification preferences |
| SN23 | partial | Directory done; author avatar and the wide 4/2-column featured grid are not implemented (presentational). |
| SN24 | done | Plugins: install, update and uninstall |
| SN27 | skipped | Skipped — held. Plugin-provided UI is never rendered (PLUGINS: server half and management UI only). |
| SN28 | skipped | Skipped — held. Plugin-provided UI is never rendered (PLUGINS policy). |
| SN4 | done | Schedules: last run and created time on rows |
| SN9 | done | Schedules: archive-on-finish control |
| SN15 | done | Deep links: schedules, workspace intents, sessions and settings |
| SN35 | done | Deep links: schedules, workspace intents, sessions and settings |
| SN37 | partial | Sessions/settings/welcome/new deep links done; plugin deep links skipped (plugin-UI policy). |
| SN39 | done | Rich content: system share sheet |
| SN18 | done | Plugins: notification toggle and per-plugin mute |
| SN26 | partial | Management side done (per-plugin page and logs); the plugin-supplied settings screens are not rendered (plugin-UI policy, held with SN29). |
| SN29 | skipped | Skipped — held. Plugin-provided UI is never rendered (PLUGINS policy); also needs an iOS runtime decision. |

### Rich content and artifacts

| ID | Status | Note |
|---|---|---|
| RC11 | done | Rich content: mermaid source policy |
| RC22 | done | Files: line anchors and find within source |
| RC37 | done | Diff: word-level emphasis and syntax-highlighted lines |
| RC30 | done | Files: YAML front matter fields in Markdown preview |
| RC27 | done | Files: line anchors and find within source |
| RC35 | skipped | Skipped — held. Plugin-provided UI is never rendered (PLUGINS policy). |


## Composer, terminal and chrome fixes requested with this pass

These four fixes are in the head and measured by the harness classes named beside them.

- **Composer backdrop too bright in dark mode.** `UI/Conversation/Screen/ComposerUnderBlur.swift` no longer fills the band with a system material in dark or Pure Black; it fills with the canvas colour. A material composites the light transcript into a grey haze that reads brighter than the canvas even after a 50 % canvas wash. Light keeps `.ultraThinMaterial`, unchanged. Measured by `ComposerBackdropHarnessTests` (band luminance vs canvas in light/dark/pureblack).
- **The blur no longer hides text above the composer.** The backdrop now stops at the bar's top edge; the earlier 28 pt lead softened the last lines the user was reading. The mask is clear at the top and opaque by 70 %. Measured by the same harness (`textUnderFade`, `fadeAboveChrome`, `lastContentVsChrome`).
- **Terminal tab titles blurry when focused.** `Workspace/TerminalChip.swift` draws the selected chip's capsule as a still, per-chip `Palette.chip` fill, not Liquid Glass or a `matchedGeometryEffect` capsule. Both of those composited the selected label and softened it. The full-screen switcher puts its glass behind the label for the same reason. Measured by `TerminalChipHarnessTests` (text pixel phase, rasterisation, sharpness beside unselected chips).
- **Composer controls aligned coherently.** `DesignSystem/ComposerMetrics.swift` is the single metric source: every control is a 36 pt painted shape in a 44 pt target, `controlOverhang` = 4 pt, an 8 pt painted gap and a zero frame gap, one glyph size and weight, and one label face for both chips. The add/mic discs and the model/fast chips now share one centre line in draft, expanded, recording and queue states. Measured by `ComposerControlHarnessTests`.

## Harness

`transcript-harness.yml` on the integration head against `main`. DRAWN motion is the top-and-bottom motion of what each cell actually draws, unexplained by the commanded scroll; it is the jank guard.

| Scenario | main `f5e7feebd` drawn | integration `0f5e482cd` drawn | main jumps | integration jumps |
|---|---|---|---|---|
| A-scroll-up | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| A-scroll-up/drag12 | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| A-scroll-up/flick40 | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| B-reopen | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| B-reopen/drag12 | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| B-reopen/flick40 | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| C-cold-flick | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |
| D-device-safe-area | 0 (0.00 pt) | 0 (0.00 pt) | 0 | 0 |

Row motion inside cells stays non-zero (text layout and the synthetic streaming turns); the drawn extent does not move, so the transcript matches main. Harness run 46410530521 (artifact `transcript-harness`) on `0f5e482cd`; the INTEGRATION.md commit adds no code. Main baseline run 46364618970 on `f5e7feebd`.

## Device test checklist

Everything here needs a real device or a real host. Grouped by area; device-only chunks are listed in full.

### Voice and dictation
- [ ] **DV23 barge-in / echo:** start a voice turn; while the reply plays, speak over it. The daemon must hear you and the app must not stop capture or tear down the reply. Check the reply is not echoed back as your input (AEC).
- [ ] **DV24 AEC warm-up:** the first 2.0 s of mic input after the first reply chunk is dropped on purpose; confirm the reply is not transcribed as your speech, and barge-in still works.
- [ ] **DV28 keep-awake:** start a session, leave it in starting/waiting/playing with auto-lock short; the screen must stay awake until the lane ends.
- [ ] **DV2 daemon dictation:** on a host advertising `voice.dictation`, speak; partial text streams live, final text lands on stop, finish waits for ack.
- [ ] **DV4 speech provider:** change the dictation provider in Settings → Voice; dictation must use it (not on-device only).
- [ ] **DV27 interruption/route:** take a call, connect/disconnect AirPods or the car; capture pauses/resumes or fails cleanly.
- [ ] **DV3 capability gating:** hosts without dictation hide the control.
- [ ] **DV8/DV9/DV11 dictation states:** processing, failure and interruption (including route changes) each show their state; a blocked end becomes a failure.
- [ ] **DV13 voice-processing capture:** speaker + mic echo cancellation (AEC) in a real room.
- [ ] **DV21 server VAD:** the speaking indicator lights from the daemon's VAD while you speak.

### Composer and input
- [ ] **Composer backdrop:** in dark and Pure Black, the band above the composer card is never brighter than the chat canvas; text just above the composer stays sharp.
- [ ] **Button rhythm:** add, mic, model chip and fast chip share one centre line and one glyph size/weight in draft, expanded, recording, queue and full-screen states; 44 pt targets touch without visual gaps changing.
- [ ] **CP15/CP10 attachments:** attach a workspace file (pill) and drop an external file/image from Files onto the composer.
- [ ] **CP41 full screen:** the full-screen composer shows mic and voice entry beside Send; both leave full screen first.
- [ ] **CP4 Escape:** with the composer focused, Escape interrupts the running agent (and closes the drawer when nothing runs).
- [ ] **CP5/CP6/SA54 hardware keyboard:** Cmd+L, Cmd+D, Shift+Cmd+D, Shift+Cmd+H, Cmd+/, Shift+Cmd+/, Shift+Tab, Shift+Cmd+Backspace, Shift+Cmd+P. (Keyboard voice-mute is intentionally not bound: upstream uses bare Space.)
- [ ] **CP21 recall:** up-arrow recalls sent messages, including multi-line.
- [ ] **CP25 profiles:** saved agent profiles appear in the composer model picker.

### Terminal
- [ ] **Tab titles:** select each terminal tab in light, dark and Pure Black. The focused title must be as crisp as the others; check the full-screen switcher too. The selected capsule is a still fill, with no sliding selection.
- [ ] **GT48/GT50/GT51:** profiles, copy terminal ID, and find in a live terminal.

### Sessions, agents and multi-host
- [ ] **SA47 multi-host:** connect two or more hosts; switch; All-hosts lists every host's agents; one host going offline leaves the others; a failed host still lays out its row. Known follow-up: last-screen memory is one global slot.
- [ ] **SA48 host status:** online/offline/reconnecting updates live in the picker.
- [ ] **SA40 cross-host history:** History lists and filters by host.
- [ ] **SA23/24/25 add project:** folder browser, new folder, clone by URL.

### Git, files and terminal
- [ ] **GT16 new workspace from a PR/MR.**
- [ ] **GT12/GT24/GT26:** pull-and-push, MR wording, per-method auto-merge and disarm.
- [ ] **GT28 PR checks:** check details drill-down.
- [ ] **GT2/GT4/GT6/GT22:** file tree, split diff, diff scopes, commit graph.

### Settings and hosts
- [ ] **ST11 connection routes:** add several routes to one host and watch latency/selection.
- [ ] **ST13 configure a saved host without switching.**
- [ ] **ST25/ST27 provider detail:** docs link, remove (gated), install/update with progress and failure states.
- [ ] **ST33 orchestration skills:** install and update.
- [ ] **ST43 per-event notification toggles; SN20 host-synced preferences.**
- [ ] **ST16 Tailscale:** status and control.
- [ ] **ST19 daemon update:** progress, success and failure.
- [ ] **SN18 plugin notifications:** per-plugin toggle and mute.
- [ ] **SN3 cross-host schedules:** list and host filter. SN7's host picker in the create form is missing; New uses the filtered host.

### Plugins (management only)
- [ ] SN24 install/update/uninstall from the settings UI, SN25 host and per-plugin enables, SN26 plugin logs. Plugin-provided UI is never rendered (SN27–SN29, RC35 held).
