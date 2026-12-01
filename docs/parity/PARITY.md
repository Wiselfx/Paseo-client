# Paseo client parity list against paseo/main

Compiled from eight area audits. Static code reading only: nothing was built or run on a device.

Upstream lines are as the audits cite them. No paseo/main checkout exists on this host, so they were not re-checked. Our voice and dictation constants were re-read on this host in this pass; lines marked "(audit)" were not re-read.

## Legend

Path prefixes:
- `UI/` = Packages/PaseoUI/Sources/PaseoUI/
- `Store/` = Packages/PaseoCore/Sources/PaseoStore/
- `Wire/` = Packages/PaseoCore/Sources/PaseoProtocol/
- `App/` = App/Sources/ (widgets are App/PaseoWidgets/)
- Upstream `app/` = packages/app/src/, `srv/` = packages/server/src/, `proto/` = packages/protocol/src/, `hl/` = packages/highlight/src/, `expo-audio/` = packages/expo-two-way-audio/. Each upstream path is in paseo/main.

Status: have, partial, missing, unverified.

Size estimates: S = one row, flag or small view change. M = a new view or store, plus one protocol use. L = a new subsystem, protocol messages or daemon work.

Ordering in section 2: impact (high, medium, low), then size (S, M, L), then N/A rows last.

Merge rules: duplicates across audits are folded into one row (section 6). Where audits disagree on status, the merged row takes the more conservative status. Where they disagree on impact, it takes the higher impact, except where upstream gates the feature to a platform we do not ship, which is marked N/A. Every disagreement is listed in section 7.

IDs: CH chat and transcript, CP composer, DV dictation and voice, SA sessions, agents and workspaces, GT git, files and terminal, ST settings, hosts and pairing, SN schedules, notifications, plugins and links, RC rich content. The number is the row number in that audit's list.

Not counted: Live Activity, an iOS share extension and universal links. Neither side has them (schedules audit, scope note 2). Upstream's post-connect setup modal is covered by the N/A row ST53.

Swift places for missing rows are proposals. Files marked "new" do not exist yet.

---

## 1. Summary counts

| Area | Have | Partial | Missing | Unverified | Unique rows | Of which N/A on iOS |
|---|---|---|---|---|---|---|
| Chat and transcript | 31 | 11 | 6 | 1 | 49 | 0 |
| Composer and input | 20 | 10 | 10 | 1 | 41 | 0 |
| Dictation and voice | 21 | 9 | 4 | 0 | 34 | 1 |
| Sessions, agents, workspaces | 22 | 7 | 16 | 0 | 45 | 1 |
| Git, files, terminal | 33 | 9 | 12 | 1 | 55 | 1 |
| Settings, hosts, pairing | 26 | 12 | 12 | 0 | 50 | 2 |
| Schedules, notifications, plugins, links | 15 | 4 | 16 | 1 | 36 | 0 |
| Rich content and artifacts | 4 | 2 | 4 | 0 | 10 | 0 |
| **Overall** | **172** | **64** | **80** | **4** | **320** | **5** |

- Raw rows across the eight audits: 378.
- Folded into another row as duplicates: 58 (section 6).
- Unique rows: 320.
- Partial or missing rows: 144. By impact: high 10, medium 71, low 58, N/A 5.

---

## 2. Missing and partial features, ranked

### 2.1 High impact (10)

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| DV28 | Screen stays awake for the whole voice session. Ours turns auto-lock back on for every phase except listening, and on disappear. | partial | S | app/src/voice/voice-runtime.ts:12, 751-752, 805; app/src/contexts/voice-context.tsx:139-144 | UI/Conversation/Composer/ComposerVoiceWiring.swift:74, 110, 142 (74 clears isIdleTimerDisabled outside listening); UI/Conversation/Screen/UserActivityWiring.swift:31-39 |
| DV24 | AEC warm-up: drop 2.0 s of mic input after the first reply chunk. Same constant as upstream, but it arms only while capture is live. Capture is stopped before replies play (see DV23), so it normally never arms. Decide with DV23. | partial | S | expo-audio/ios/AudioEngine.swift:28-30, 243-254 | UI/Voice/VoiceCapturePipeline.swift:15, 55-62, 84-86; UI/Voice/VoiceAudioEngine.swift:504, 541-548, 647 |
| DV23 | Barge-in: mic stays live through waiting and reply playback. Ours calls stopCapture on every non-listening phase. stopCapture also stops playback and deactivates the audio session. | partial | M | app/src/voice/voice-runtime.ts:751-758, 634-639, 854-861, 900-917, 804 | UI/Conversation/Composer/ComposerVoiceWiring.swift:62-76 (comment at 66-69 says the engine keeps recording; the default branch at 72-74 stops it); UI/Voice/VoiceAudioEngine.swift:320-344, 146-153 |
| DV4 | Speech-to-text provider sheet for dictation. The sheet saves, but on-device dictation never reads the dictation site, so every value is inert for dictation. Depends on DV2. | partial | M | app/src/screens/settings/voice/speech-provider-sheet.tsx; app/src/screens/settings/voice/speech-provider-form.ts:26-29, 148-167; app/src/screens/settings/voice/voice-page.tsx:130 | UI/Settings/SpeechProviderSheet.swift:94-246; UI/Settings/OpenAISpeechSection.swift:7-70; UI/Settings/VoicePage.swift:79; Store/VoiceSettingsStore.swift |
| ST26 | Add a provider from the ACP catalogue: search and add. | missing | M | app/src/provider-settings/internal/add-provider-sheet.tsx; app/src/data/acp-provider-catalog.ts | UI/Settings/ProvidersPage.swift:85-128 (no add row); new UI/Settings/AddProviderSheet.swift |
| DV2 | Dictation through daemon speech-to-text (Local sherpa Parakeet or OpenAI), streamed PCM with partial and final text. Ours recognises on device only. | missing | L | app/src/dictation/dictation-stream-sender.ts; app/src/hooks/use-dictation.ts:143-189, 253-402; srv/server/dictation/dictation-stream-manager.ts:19-24 | UI/Voice/DictationController.swift:113-131 (on-device path); no dictation messages in Wire/; new sender in Store/ |
| SN19 | Remote push while the app is closed (Expo push through the host). | missing | L | srv/server/push/index.ts:47-57; srv/server/push/push-service.ts:32-70; srv/server/push/token-store.ts:76-136; app/src/push-notifications/index.native.ts; app/src/push-notifications/internal/expo-token.ts:9-38 | App/NotificationCoordinator.swift:11-12 (deliberately no remote push); Store/HostSettingsStore.swift:535-562 (registerPushToken and unregisterPushToken have no callers) |
| SA47 | Several hosts connected at once, with an All-hosts view. | missing | L | app/src/hooks/use-aggregated-agents.ts; app/src/components/hosts/host-picker-constants.ts (ALL_HOSTS_OPTION_ID); app/src/runtime/host-runtime.ts | App/AppModel.swift:331 (one host at a time, switchToHost); Store/HostSession.swift (one session) |
| ST27 | Provider installation: check, install and update, with progress. | missing | L | app/src/components/provider-installation-section.tsx; app/src/components/provider-installation.tsx; app/src/components/provider-update-progress.ts; proto/src/messages.ts (ProviderInstallationUpdate*) | none; new Wire/ProviderInstallation.swift; UI/Settings/ProviderDetailSheet.swift |
| ST52 | App language: system plus nine locales, with an in-app picker. No string catalogue exists. | missing | L | app/src/i18n/locales.ts:11-22; app/src/i18n/resources/*.ts (nine locales); app/src/i18n/resources/en.ts (settings.general.language) | none. Strings are inline Swift literals (e.g., UI/Settings/GeneralPage.swift). |

### 2.2 Medium impact (71)

Size S (18):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| CH13 | Long prompt preview with Show more and Show less. Ours renders the full text with no line or height cap. | missing | S | app/src/components/user-message/index.tsx (MessagePreview ~26-72); app/src/components/user-message/expansion.ts | UI/Conversation/Turn/ClaudeUserBubble.swift |
| CH30 | Long-press menu on inline Markdown links: open, copy link. Absorbs RC18; impact taken as medium. | missing | S | app/src/components/markdown/link-menu/index.tsx; app/src/components/markdown/renderer.tsx (useLinkMenuLongPress) | UI/Conversation/Prose/MarkdownBlockView.swift (context menu only on code, ~74); UI/Conversation/Prose/ClaudeMarkdownView.swift:64-72; copy link on cards in UI/Conversation/Prose/Rich/RichLinkCard.swift ~97-101 |
| CH39 | Permission answer failure message and retry. Ours re-arms the buttons silently after 10 s. Upstream waits 15 s and shows the error. | partial | S | app/src/components/question-form-card.tsx (responseError, isResponding); app/src/agent-stream/view.tsx (respondToPermissionAndWait, 15000 ms) | UI/Conversation/Turn/ClaudePermissionCard.swift (answerTimeout 10 s) |
| CH41 | Question dismiss. Upstream submits empty answers when every question is optional. Ours always denies with "Dismissed by user". | partial | S | app/src/components/question-form-card.tsx (handleDeny ~456-472); app/src/components/question-form-card-core.ts (shouldSubmitEmptyOnDismiss ~138) | UI/Conversation/Turn/PermissionQuestionCard.swift (~70) |
| CP4 | Escape interrupts the running agent while the composer is focused. Ours binds Escape to close the drawer only. | missing | S | app/src/keyboard/keyboard-shortcuts.ts:1247-1258; app/src/composer/index.tsx:595-600 | UI/Shell/ShellContainerController.swift:549-556, 575-578 |
| CP22 | @file mention menu: ranked matches, recents, drill-in. The index caps at 2000 entries and depth 5, so deeper files cannot be mentioned. Unquoted paths break on spaces. | partial | S | app/src/hooks/use-agent-autocomplete.ts; app/src/utils/file-mention-autocomplete.ts:1-56 (quotes every mention) | UI/Conversation/Composer/MentionIndex.swift:12-13, 24-105; UI/Conversation/Composer/MentionMenu.swift; UI/Conversation/Composer/ComposerMenus.swift:20-42; UI/Conversation/Screen/ChatController.swift:1044-1099 |
| CP24 | Model picker search and filter. Long provider catalogues can only be scrolled. | missing | S | app/src/components/model-browser.tsx (SearchInput, SearchNoMatches); app/src/i18n/resources/en.ts:1889-1920 | UI/Conversation/Sheets/AgentModelPage.swift:16-44; UI/Draft/DraftModelPage.swift:16-44 |
| CP32 | Queued-message list shows every item. Ours shows three rows, then "+N more" with no actions. | partial | S | app/src/composer/index.tsx:417-433 (renderQueueTrack) | UI/Conversation/Composer/ComposerQueueStack.swift:16-32 |
| CP34 | Send a queued message now, and restore it if the send fails. Ours removes the item first, so a failed send drops it when the draft already has text. | partial | S | app/src/composer/actions.ts:308-334 (re-queues on failure) | UI/Conversation/Composer/QueueRow.swift:40-51; UI/Conversation/Screen/ChatController.swift:986-991; Store/HostSession.swift:1314-1319 (rollBackSend restores only into an empty draft) |
| SA14 | Workspace status dot aggregated from agents. The pending-count badge is missing. | partial | S | app/src/components/agent-status-dot.tsx; app/src/components/agent-list.tsx; app/src/i18n/resources/en.ts (agentList.status, agentList.badges) | UI/Sidebar/SidebarWorkspaceRow.swift (workspaceStatusKind) |
| SA34 | Stop or interrupt a running agent from the session or workspace menus. Interrupt exists only as a send option. | partial | S | app/src/i18n/resources/en.ts (composer.cancel.stopAgent, composer.interruptAgent); app/src/composer/index.tsx | UI/Conversation/Composer/DefaultSendBehavior.swift:26; no stop action in UI/Conversation/Screen/ChatTitleMenu.swift or UI/Sidebar/SidebarWorkspaceRow.swift |
| GT6 | Diff scope modes: all changes, uncommitted, committed vs base. Ours has a two-way switch. | partial | S | app/src/git/diff-pane.tsx:135, 284 (diffMode: uncommitted, base, all); app/src/i18n/resources/en.ts (workspace.git.diff.diffMode, all, committed) | UI/Workspace/ChangesCompare.swift; UI/Workspace/ChangesCompareSwitch.swift |
| GT12 | Pull and push in one action, with its guard messages. | missing | S | app/src/git/actions-store.ts (pullAndPush); app/src/git/use-actions.tsx (pull-and-push); app/src/i18n/resources/en.ts (pullAndPush and guard copy) | none. Add to Store/GitActions.swift and UI/Workspace/WorkspaceChangesView.swift. |
| GT40 | Find files by name in the file browser. Search lives only in the command center. | partial | S | app/src/file-explorer/filter/internal/field.tsx ('Search files'); app/src/command-center/workspace-file-search.ts | UI/Sidebar/CommandCenterSheet.swift:9, 119; no filter in UI/Workspace/WorkspaceFilesView.swift |
| ST25 | Provider detail: docs link and Remove provider. Status and copyable diagnostic exist. | partial | S | app/src/provider-settings/internal/provider-detail.tsx:122-271 (docs; Danger zone remove) | UI/Settings/ProviderDetailSheet.swift; Wire/HostSettings.swift:272 (removeProviders exists, no UI) |
| SN2 | Active and Ended filter on the schedules list. ScheduleState.isEnded exists, but no view reads it. | missing | S | app/src/screens/schedules-screen.tsx:48-50, 257-258 | Store/SchedulesStore.swift:434; UI/Schedules/SchedulesListPage.swift |
| RC11 | Mermaid source policy: refuse unsafe source and show the code. Remote fetch is blocked by CSP, but unsafe source still renders. | partial | S | app/src/components/markdown/fence/mermaid/source-policy.ts (denylist: @{...}, url(), @import, themeCSS, entity-encoded and non br/i tags) | UI/Conversation/Prose/Rich/RichWebSnapshotRenderer.swift:219 (CSP); UI/Conversation/Prose/Rich/OfflineContentRules.swift:40-45; no pre-render denylist |
| RC22 | File path links with line anchors (file:12, lines 3-5). Line targets are dropped today. | missing | S | app/src/assistant-file-links/parse.ts (InlinePathTarget lineStart, lineEnd) | UI/Conversation/Prose/FilePathLinks.swift (no line parsing); UI/Workspace/FileSourceCode.swift (line jump unverified) |

Size M (45):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| CH20 | Per-turn metrics (tokens, cost) from the turn footer. Charts exist only in the context sheet. | partial | M | app/src/components/turn-metrics.tsx; app/src/components/message.tsx (TurnMetricsButton ~780) | UI/Conversation/Sheets/ContextTurnChartsSection.swift; UI/Conversation/Sheets/CostPerTurnChart.swift; UI/Conversation/Sheets/OutputPerTurnChart.swift; UI/Conversation/Sheets/ClaudeContextSheet.swift:26; footer control missing in UI/Conversation/Transcript/ClaudeTurnView.swift |
| CH36 | Plan in history: collapsible body with an approved, rejected or canceled label. Ours shows plain text. | partial | M | app/src/components/plan-card.tsx; app/src/components/message.tsx (timeline-plan-card ~2494-2499); app/src/tool-calls/presentation.ts (resolvePlanOutcome ~89-95) | UI/Conversation/Turn/ClaudeToolCallDetail.swift (.plan as Text); UI/Conversation/Turn/TurnTodoCard.swift (plan text, Show less); new UI/Conversation/Turn/PlanCard.swift |
| CH37 | Pending plan approval: Markdown body, and buttons from the daemon's actions. Ours shows plain text and fixed Reject and Approve buttons. | partial | M | app/src/agent-stream/view.tsx (PermissionRequestCard ~1498-1700, request.actions); app/src/components/plan-card.tsx | UI/Conversation/Turn/PermissionPlanCard.swift; UI/Conversation/Turn/ClaudePermissionCard.swift |
| CP12 | Unsent attachments persist with the draft. Attachments live in memory only, and only text is saved. | partial | M | app/src/composer/draft/input-draft.ts:96-99, 192-196 | Store/DraftStore.swift:5-33 (DraftAttachment has no writer), 225-240; UI/Conversation/Composer/ComposerAttachmentStore.swift; UI/Conversation/Composer/ComposerQueueStore.swift:6-8 |
| CP15 | Add file to chat as a workspace-file attachment pill. Ours inserts an @path text mention. | partial | M | app/src/panels/use-add-file-to-chat.ts:20-30; app/src/attachments/workspace-file.ts:50-60 (kind workspace_file) | UI/Workspace/ChatMentionAction.swift; UI/Conversation/Composer/ComposerView.swift:424-429, 844-856 (insertFileMention). Daemon expansion of @path is unverified. |
| CP19 | Slash and @file menus in the new-agent draft composer. | missing | M | app/src/agent-commands/use-query.ts:20-30 (DraftCommandTarget, draftConfig); app/src/hooks/use-agent-autocomplete.ts:132-139, 442-451 | UI/Conversation/Composer/ComposerView.swift:124-132 (menus only when not a draft); UI/Draft/DraftChatView.swift (no menus) |
| CP20 | Client slash commands. /exit (quit, q) archives the agent. /clear (new) archives it and starts a fresh draft. Absorbs SA37. | missing | M | app/src/client-slash-commands/index.ts:17-36, 46-62 | UI/Conversation/Screen/ChatController.swift:1015-1036 (daemon commands only); archive exists at :599-620 |
| CP21 | Up and Down arrows recall previously sent messages from an empty composer. | missing | M | app/src/composer/recall.ts:1-68 (ComposerRecall); app/src/composer/index.tsx (handleCommandKeyPress ~2157) | none under UI/Conversation/Composer. Add key handling in ComposerUITextView.swift and a history store. |
| CP25 | Saved agent profiles offered in the model picker, with create-profile from model. Profiles are excluded from the draft controls by documented design (UX-SPEC 3.1). Confirm the product call before building. Absorbs the profile part of SA43. | missing | M | app/src/components/model-browser.tsx; app/src/agent-profiles/index.ts:11-23; app/src/i18n/resources/en.ts:1898-1910 | UI/Conversation/Sheets/AgentModelPage.swift; UI/Draft/DraftModelPage.swift; Store/DraftSession.swift:73 (exclusion comment) |
| CP31 | Queue messages that carry attachments, and keep the queue across relaunch. | partial | M | app/src/composer/actions.ts:236-262 (queueComposerMessage keeps attachments) | UI/Conversation/Screen/ChatController.swift:945-956 (refuses attachments), 959-969; Store/MessageQueue.swift:1-79 (text only); UI/Conversation/Composer/ComposerQueueStore.swift:6-8 (lost on relaunch) |
| CP41 | Full-screen composer: add mic and voice entry. Done and Send exist. Full screen does not expose dictation or voice. Absorbs DV14. | partial | M | app/src/composer/dock/internal/fullscreen.tsx; app/src/composer/input/input.tsx:975-996, 1003-1015 (exits full screen when dictation or voice starts) | UI/Conversation/Composer/FullScreenComposer.swift:7-63 |
| CP43 | Above-composer tracks: task list, workspace diff stat, subagents, background work. Only subagents sit above the composer. | partial | M | app/src/panels/agent-tracks.tsx:1-30; app/src/composer/tracks.tsx; app/src/composer/task-list/index.tsx; app/src/composer/diff-stat-pill.tsx | UI/Conversation/Screen/ChatScreen.swift:139-148 (SubagentPill only); tasks and changes live in UI/Conversation/Transcript/ClaudeTurnView.swift:162-166 and UI/Conversation/Turn/TurnTodoCard.swift:94 |
| DV3 | Dictation switch and capability gating. The switch saves to the daemon, but nothing reads it. The mic works offline whatever the host reports. | partial | M | app/src/screens/settings/voice/voice-page.tsx:121-132; app/src/hooks/use-is-dictation-ready.ts:15-44; app/src/utils/server-info-capabilities.ts:25-50; app/src/composer/input/state.ts:108-119; srv/server/websocket-server.ts:440-455 | UI/Settings/VoicePage.swift:68-83; Store/VoiceSettingsStore.swift:89-95; Wire/VoiceMode.swift:65-83 (readiness decoded, never read) |
| DV27 | Interruption and route change during voice. Ours mutes the lane on .began and never unmutes after the system resumes. | partial | M | app/src/contexts/voice-context.tsx:121-133 (blocked interruption ends voice); app/src/audio/native-audio-engine.ts:119-128; expo-audio/ios/AudioEngine.swift:378-412 | UI/Voice/VoiceAudioEngine.swift:370-386, 388-412, 436-441; UI/Conversation/Composer/ComposerVoiceWiring.swift:123-125 |
| SA2 | Group sidebar by status. | missing | M | app/src/components/sidebar/sidebar-status-list.tsx; app/src/i18n/resources/en.ts (sidebar.display.grouping.status, sidebar.statusBucket) | UI/Sidebar/SidebarGrouping.swift (project and date only); status dots in UI/Sidebar/SidebarWorkspaceRow.swift |
| SA5 | Manual drag order, and last-prompt sort. | missing | M | app/src/i18n/resources/en.ts (sidebar.display.sort.manual, sidebar.display.sort.lastPrompt) | UI/Sidebar/SidebarSort.swift (activity, created, name); no drag reorder in UI/Sidebar/ |
| SA8 | Row checks summary, service running or unhealthy state, and host name on rows. | missing | M | app/src/components/sidebar/workspace-meta-row/check-indicator.tsx; app/src/components/sidebar/workspace-meta-row/service-summary.ts; app/src/i18n/resources/en.ts (sidebar.display.show.checks, show.host, sidebar.workspace.status) | UI/Sidebar/SidebarWorkspaceRow.swift (branch, diff stats, PR badge only); UI/Sidebar/SidebarSort.swift (toggles) |
| SA9 | Host and project filters in the sidebar. | missing | M | app/src/components/hosts/host-filter.tsx; app/src/components/sidebar/sidebar-project-filter.ts; app/src/i18n/resources/en.ts (sidebar.display.hostFilter, projectFilter) | UI/Sidebar/SidebarSort.swift (no host or project filter) |
| SA15 | Multi-select workspaces with bulk archive. | missing | M | app/src/sidebar-selection/index.ts; app/src/sidebar-selection/internal/archive-selected.ts; app/src/i18n/resources/en.ts (sidebar.workspace.selection, toasts.archivedCount) | none under UI/Sidebar/. Build on UI/Sidebar/WorkspaceArchiveActions.swift. |
| SA20 | Restore an archived workspace, and search archived workspaces. | missing | M | app/src/archived-workspaces/index.ts; app/src/archived-workspaces/internal/use-archived-workspace-search.ts | Store/WorkspaceDirectory+Mutations.swift (unarchive referenced; no UI caller) |
| SA23 | Add an existing folder as project, with a host folder browser. Ours takes a typed path. | partial | M | app/src/add-project-flow/existing-tab.tsx; app/src/add-project-flow/location-field.tsx; app/src/i18n/resources/en.ts (projectPicker.browse) | UI/Sidebar/AddProjectSheet.swift (folder mode, Path text field) |
| SA28 | Launch a terminal from the new-workspace flow. Narrowed from the original row. Existing branch, PR and worktree choices are GT15 to GT17. | missing | M | app/src/screens/new-workspace/form/launch-control.tsx; app/src/screens/new-workspace-screen.tsx:1807 (terminal-launch composer) | UI/Sidebar/ClaudeNewWorkspaceSheet.swift (no launch control) |
| SA48 | Live host status (online, offline, reconnecting) in the host picker. | missing | M | app/src/components/host-status-dot.tsx; app/src/components/hosts/host-picker.tsx | UI/Settings/HostChooserSheet.swift (checkmark only); UI/Settings/HostSwitchEntry.swift (lastConnectedAt). Needs per-host state, which ties to SA47. |
| GT4 | Side-by-side (split) diff layout, with a layout toggle. | missing | M | app/src/git/diff-pane.tsx:106-109 (canUseSplitLayout); app/src/i18n/resources/en.ts (workspace.git.diff.split) | UI/Workspace/WorkspaceChangesDiffView.swift (unified only); UI/Workspace/DiffRender.swift |
| GT14 | Merge branch into local base ("Merge locally"). The wire type exists, with no caller. | missing | M | app/src/git/actions-store.ts (mergeBranch); app/src/git/use-actions.tsx (merge-branch); app/src/i18n/resources/en.ts (mergeBranch) | Wire/GitActions.swift:160-164 (CheckoutMergeRequest, no caller). Add a store method and confirmation. |
| GT15 | Start a workspace on an existing branch (checkout into a new worktree). | partial | M | app/src/screens/new-workspace/form/index.tsx:279-285, 348 (checkout action) | Store/WorkspaceDirectory.swift:546 (WorkspaceSource.checkout(refName:), no UI caller); UI/Sidebar/ClaudeNewWorkspaceSheet.swift:286 (branchOff only) |
| GT16 | Start a workspace from an open PR or MR. | partial | M | app/src/screens/new-workspace-screen.tsx:1971 (githubPrSearchQuery); app/src/screens/new-workspace/form/index.tsx:124, 299 (changeRequestContext mr) | Store/WorkspaceDirectory.swift:548, 570 (WorkspaceSource.changeRequest, no UI); UI/Conversation/Composer/ForgeSearchPicker.swift (chat attachments only) |
| GT17 | Pick an existing worktree when creating a workspace. | missing | M | app/src/screens/new-workspace/existing-worktrees.ts (listCheckoutWorktrees); app/src/screens/new-workspace/form/index.tsx:198 | none (no worktree list request in Wire/); UI/Sidebar/ClaudeNewWorkspaceSheet.swift creates worktrees only |
| GT28 | Check details drill-down: logs and annotations for one check. | missing | M | app/src/git/pull-request-panel/pane.tsx; app/src/git/pull-request-panel/use-pipeline.ts; app/src/git/client-forge-module.ts (checkout.forge.get_check_details.request) | none. UI/Workspace/PRChecksBlock.swift and PRCheckRow.swift show the rollup only. |
| GT34 | Restore or unarchive recoverable workspaces: inspect, then restore. | missing | M | app/src/workspace-recovery/model.ts; app/src/workspace-recovery/use-workspace-recovery.ts (workspace.recovery.inspect, restore) | none |
| GT48 | Terminal profiles: saved launch commands and a profile editor. Absorbs ST39. | missing | M | app/src/screens/workspace/terminals/use-workspace-terminals.ts; app/src/screens/settings/terminal-profile-edit-modal.tsx; app/src/screens/settings/host-page.tsx:976-1290 (TerminalProfilesSection) | none; no profile type in Wire/Terminals.swift |
| GT51 | Find text in terminal output. | missing | M | app/src/terminal/find/index.tsx; app/src/i18n/resources/en.ts (paneFind) | none; UI/Workspace/PaseoTerminalView.swift (SwiftTerm) |
| ST13 | Configure any saved host's settings from Settings without switching hosts. | partial | M | app/src/screens/settings-screen.tsx:844-1000 (HostPicker, SettingsSidebar, handleSelectHost) | UI/Settings/SettingsRoot.swift:7-9, 111-133 (one HostSession); App/AppModel.swift:332 (switchToHost connects) |
| ST16 | Tailscale: status, turn on or off, install link. | missing | M | app/src/devices/ways-to-connect.tsx (tailscale block); proto/src/messages.ts:1603 (daemon.tailscale.set.request) | UI/Onboarding/ConnectView.swift:137 (copy only); no Tailscale messages in Wire/ |
| ST19 | Update the host daemon to latest, with progress phases. | missing | M | app/src/screens/settings/host-page.tsx:579-765 (UpdateDaemonCard); proto/src/messages.ts:2141 (daemon.update.request, daemon.update.progress) | none in Wire/ |
| ST30 | Agent profiles: icon, system prompt, features, duplicate, search, move to top. | partial | M | app/src/agent-profiles/settings/agent-profile-edit-modal.tsx; app/src/agent-profiles/settings/agent-profiles-section.tsx; app/src/i18n/resources/en.ts (settings.host.agentProfiles) | UI/Settings/AgentProfilesSection.swift; UI/Settings/AgentProfileRow.swift; UI/Settings/AgentProfileEditSheet.swift |
| ST33 | Orchestration skills: install, update, uninstall, and choose bundled skills. Ours shows the selection label only. Absorbs the skills part of SA43. | partial | M | app/src/agent-skills/index.tsx; app/src/agent-skills/selection-sheet.tsx; app/src/agent-skills/use-agent-skills.ts; AgentSkills* RPCs in proto/src/messages.ts | UI/Settings/AgentsPage.swift:50-62 (read-only label); Wire/Skills.swift (read-only parse) |
| ST38 | Host usage page: per-account reports, pinned windows, reorder, turn accounts off. | partial | M | app/src/screens/settings/host-page.tsx:358-392 (HostUsagePage); app/src/usage/options.tsx; app/src/usage/pinned.ts | UI/Settings/SidebarPage.swift:39-55 (footer toggle); UI/Settings/OverviewPage.swift:63-71; UI/Sidebar/ClaudeUsageReportsSheet.swift |
| ST43 | Per-event notification toggles: permission, errored, finished, terminal needs input, terminal finished. Ours has one switch for every event. Absorbs SN17 and GT58. | partial | M | app/src/components/settings/notifications-section.tsx:26-32 (EVENT_KEYS), 237-256; app/src/components/settings/notifications-model.ts:55-66; app/src/i18n/resources/en.ts:2560-2581 | UI/Settings/GeneralNotificationsSection.swift:6-35; Store/AttentionCenter.swift:69-71 (one key) |
| ST47 | Theme choice: zinc, midnight, claude, ghostty and plugin themes. Ours offers system, light, dark and pure black. | partial | M | app/src/appearance/theme-picker.tsx; app/src/screens/settings/appearance/appearance-section.tsx; app/src/i18n/resources/en.ts (settings.appearance.theme.options) | UI/DesignSystem/ClaudeAppearance.swift:4-5; UI/DesignSystem/Components/AppearancePicker.swift:6-49 |
| ST51 | Syntax highlight theme with live preview. Absorbs RC8. Recorded as partial because highlighting works; only light and dark are offered. | partial | M | hl/src/themes.ts (GitHub, Catppuccin, Dracula, Tokyo Night, One, Nord, Gruvbox, Solarized); app/src/hooks/use-settings/storage.ts (syntaxTheme); app/src/screens/settings/appearance/appearance-section.tsx (SyntaxRow, AppearancePreview) | UI/Conversation/Prose/ClaudeCodeSyntaxTheme.swift:4 (atom-one-dark and atom-one-light only); UI/Conversation/Prose/CodeHighlighter.swift:17 |
| SN7 | Host picker in the schedule create form. | missing | M | app/src/components/schedules/schedule-form-sheet.tsx:706-715 | UI/Schedules/ClaudeSchedulesView.swift (one HostSession) |
| SN8 | Isolation choice in the schedule form: project directory or new worktree. The protocol carries it; the editor never sets it. | missing | M | app/src/components/schedules/schedule-form-sheet.tsx:828-883 | Wire/Schedules.swift:33-44 (decoded only); UI/Schedules/ScheduleEditorPage.swift; UI/Schedules/ScheduleWorkspaceRows.swift |
| SN25 | Plugins on or off per host: global switch, and per plugin. | missing | M | app/src/i18n/resources/plugin-settings.ts; srv/server/plugins/settings/index.ts; app/src/app/settings/hosts/[serverId]/plugins/[pluginId]/index.tsx | Wire/HostSettings.swift:155, 281 (pluginsEnabled decoded; no UI reads it) |
| RC37 | Unified diff: word-level change emphasis and syntax-highlighted lines. Horizontal scroll exists. | partial | M | app/src/components/diff-viewer.tsx (changed-segment highlight; horizontal and vertical ScrollView) | UI/Conversation/Turn/ClaudeDiffView.swift; UI/Conversation/Turn/DiffLineRow.swift; UI/Conversation/Turn/DiffLineStack.swift; UI/Workspace/WorkspaceDiffLineRow.swift; UI/Workspace/DiffRender.swift |

Size L (8):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| SA40 | History across connected hosts, with a host filter and per-host errors. | missing | L | app/src/screens/sessions-screen.tsx (host filter, sessions-host-errors banner, sessions.hostLoadFailed); app/src/components/hosts/host-filter.tsx | UI/History/ClaudeHistoryView.swift (bound to one HostSession) |
| ST11 | Multiple saved connection routes per host: route list with latency and active badge, and add and remove routes. | missing | L | app/src/screens/settings/client-hosts-page.tsx:223-420 (ClientHostRouteRow, ClientHostRoutesSection); app/src/i18n/resources/en.ts (settings.clientHosts.routesTitle, addRoute) | App/SavedHosts.swift:53-63 (one endpoint per host); UI/Settings/HostSwitchEntry.swift:6-16 |
| SN3 | Cross-host schedules list with a host filter and per-host errors. | missing | L | app/src/screens/schedules-screen.tsx:15, 30, 164-176, 340; app/src/schedules/aggregated-schedules.ts | UI/Schedules/ClaudeSchedulesView.swift (takes one HostSession); UI/Sidebar/PaseoSidebar.swift:158-159 |
| SN20 | Host-synced notification preferences that decide delivery on the daemon. | missing | L | proto/src/notification-preferences.ts:18-37, 133 (shouldDeliverNotification); app/src/components/settings/notifications-section.tsx:231-237 | Wire/HostSettings.swift:447-452 (RegisterPushToken only; no preference payload) |
| SN23 | Plugin directory: browse, search, categories, catalog sync. | missing | L | app/src/i18n/resources/plugin-gallery.ts; app/src/plugins/gallery/ (19 files); app/src/plugins/catalog-sync.tsx; proto/src/plugin-registry.ts | none |
| SN24 | Plugin install, update, uninstall, and install from a source reference. | missing | L | proto/src/plugin-source-reference.ts:9-49; srv/server/plugins/managed-source/npm.ts; srv/server/plugins/managed-source/registry.ts | none |
| SN27 | Plugin surfaces: full-screen plugin pages on a host. | missing | L | app/src/app/h/[serverId]/plugin/[pluginId]/[surfaceId].tsx; app/src/app/h/[serverId]/plugin/[pluginId]/[contributionKind]/[contributionId].tsx; app/src/plugins/surface-screen.tsx | Store/DeepLink.swift:173, 204 (plugin routes marked unsupported) |
| SN28 | Plugin UI contribution host: sidebar items and views, workspace panels, command center, composer pills and client slash commands, buttons, attachments, timeline items, themes. Absorbs CP44. | missing | L | app/src/plugins/ (sidebar-items/, sidebar-view/, workspace-panels/, command-center/, composer-items/, buttons/, attachments/, client-slash-commands/, timeline/, themes/); app/src/composer/agent-controls/plugin-toolbar-slot.tsx; app/src/composer/index.tsx:1451 | none. Wire/Handshake.swift:51-55 and Wire/Timeline.swift:21 (plugin rows fall into the unknown bucket). |

### 2.3 Low impact (58)

Size S (34):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| CH11 | Prompt outline rail is off. Only the Jump to message sheet ships. | partial | S | app/src/agent-stream/chat-outline/model.ts; app/src/agent-stream/chat-outline/rail.web.tsx (native rail disputed, see section 7) | UI/Conversation/Transcript/ChatOutlineRail.swift:20 (promptRailEnabled = false); UI/Conversation/Transcript/ChatTurnNavSheet.swift; UI/Conversation/Screen/ChatController.swift (jumpToPrompt, outlineAvailable) |
| CH18 | Copy the turn's response writes plain text. Upstream writes Markdown to the rich clipboard. Absorbs RC23. | partial | S | app/src/components/message.tsx (copyTurn ~1001; writeMarkdownToRichClipboard ~967) | UI/Conversation/Turn/ClaudeCopyButton.swift; UI/Conversation/Transcript/ClaudeTurnView.swift (copyText ~192) |
| CH19 | Turn duration label, without the ended-time swap. | partial | S | app/src/components/assistant-turn-footer-label.ts; app/src/components/message.tsx (~785-811) | UI/Conversation/Turn/TurnOutcomeLine.swift |
| CH22 | Admonition callouts (GitHub note and warning blocks) are not parsed or styled. Absorbs RC4. | missing | S | app/src/components/markdown/renderer.tsx (MD4C_FLAGS admonitions: true); app/src/components/markdown/styles.ts (~59) | UI/Conversation/Prose/MarkdownBlock.swift:25 (BlockQuote maps to a plain quote); UI/Conversation/Prose/MarkdownBlockView.swift |
| CH46 | Background work sheet: retry after an observation failure. | partial | S | app/src/background-work/model.ts (~98); app/src/background-work/index.tsx | UI/Conversation/Sheets/ChatBackgroundWorkSheet.swift (Stop with confirmation, error banner) |
| CH47 | Timeline sync status: updating and catching-up states inside the transcript. | partial | S | app/src/timeline/sync-status.tsx (TimelineSyncStatus) | UI/Shell/ConnectionStatusToast.swift (app level only) |
| CH48 | Speak message row for a speak tool call. Ours renders a generic tool row. | missing | S | app/src/agent-stream/view.tsx (speak branch ~800-816); app/src/components/message.tsx (SpeakMessage ~1364-1420) | none; new row under UI/Conversation/Turn/ |
| CP6 | Keyboard cycles: model (Mod+/), effort (Mod+Shift+/), mode (Shift+Tab). | missing | S | app/src/keyboard/keyboard-shortcuts.ts:1157-1189; app/src/keyboard/actions.ts | none (no keyCommands or onKeyPress in UI/) |
| CP10 | Drop images or files from other apps onto the composer. Upstream's drop is desktop-only, so iPad drag is an extra. | missing | S | app/src/composer/attachments/drop.ts:1-30; app/src/composer/index.tsx (handleGenericFilesDropped) | UI/Conversation/Composer/ComposerView.swift:425-429 (dropDestination takes String paths only) |
| DV8 | Processing state after stop. Nothing to wait for with on-device recognition. Relevant only if DV2 is built. | missing | S | app/src/hooks/use-dictation.ts:350-402; app/src/components/dictation-controls.tsx:102-106, 231-234; app/src/dictation/dictation-stream-sender.ts:6, 354-375 | UI/Voice/DictationController.swift:216-239 (stop is immediate) |
| DV9 | Failure state: Retry replays buffered audio, and Discard. Ours offers Retry only, and Retry starts a fresh recognition. | partial | S | app/src/components/dictation-controls.tsx:107-115, 220-226; app/src/hooks/use-dictation.ts:210-230, 404-442 | UI/Conversation/Composer/ComposerDictationFailureBanner.swift:9-19; UI/Conversation/Composer/ComposerView.swift:360-362, 503-508; UI/Voice/DictationController.swift:116, 142-159 |
| DV11 | Interruptions and route changes during dictation. Ours ends dictation and keeps the draft. Upstream resumes when iOS allows it. | partial | S | app/src/hooks/use-dictation.ts:239-246; app/src/audio/native-audio-engine.ts:119-128; expo-audio/ios/AudioEngine.swift:378-412 | UI/Voice/DictationController.swift:306-339 |
| DV21 | Speaking indicator from server VAD. The store publishes isSpeaking; no view reads it. | partial | S | app/src/components/volume-meter.tsx:121-136; app/src/voice/voice-runtime.ts:900-924 | Store/VoiceModeSession.swift:91, 319-329 |
| SA3 | Group sidebar by label. Labels filter one at a time today. | missing | S | app/src/components/sidebar/sidebar-labels.ts; app/src/i18n/resources/en.ts (sidebar.display.grouping.labels) | UI/Sidebar/SidebarGrouping.swift; UI/Sidebar/SidebarSort.swift (single label filter only) |
| SA6 | Title source toggle: workspace title or branch name. | missing | S | app/src/components/sidebar/sidebar-workspace-title.ts; app/src/i18n/resources/en.ts (sidebar.display.titleSource) | UI/Sidebar/SidebarWorkspaceRow.swift (title, then branch) |
| SA22 | Command center actions for model, thinking, mode, profile and group toggles. Ours has navigation actions only. | partial | S | app/src/command-center/workspace-contributions.ts; app/src/command-center/agent-control-contributions.ts; app/src/i18n/resources/en.ts (shell.commandCenter.groupByProject, groupByStatus, modelGroupLabel, thinkingGroupLabel, modeGroupLabel, profileGroupLabel) | UI/Sidebar/SearchModel.swift (actions); UI/Sidebar/CommandCenterSheet.swift |
| SA26 | New workspace from a project header. The header starts a session; new workspace sits on the generic row. | partial | S | app/src/i18n/resources/en.ts (sidebar.workspace.actions.createWorkspaceFor) | UI/Sidebar/SidebarProjectHeader.swift ("New session in project") |
| SA33 | Copy resume command. Copy agent ID exists. | partial | S | app/src/screens/workspace/workspace-tab-menu.ts (copyAgentId, copyResumeCommand); app/src/command-center/workspace-contributions.ts (copyResumeCommand) | UI/Conversation/Screen/ChatTitleMenu.swift:31 (Copy agent ID); UI/History/HistoryRow.swift |
| GT5 | Jump to file from the diff: a file picker inside the diff view. | missing | S | app/src/git/jump-to-file/index.tsx | none |
| GT24 | GitLab merge-request wording for create and merge actions. Labels say PR everywhere. | partial | S | app/src/i18n/resources/en.ts (createPr.label_mr, mergePr *_mr); app/src/git/forge.ts:70-74 | UI/Workspace/WorkspaceChangesView.swift (hard-coded Create PR, Merge PR); UI/Workspace/WorkspaceCreatePRSheet.swift; MR wording only at UI/Conversation/Composer/ComposerAddMenu.swift:38 and UI/Conversation/Composer/AttachmentForgePill.swift:54 |
| GT26 | PR auto-merge with merge and rebase, not only squash. | partial | S | app/src/git/actions-store.ts (enablePrAutoMerge, disablePrAutoMerge); app/src/i18n/resources/en.ts (autoMerge.enableSquash, enableMerge, enableRebase) | UI/Workspace/WorkspaceChangesView.swift:493-497 (squash only); Store/GitActions.swift (setAutoMerge) |
| GT31 | Forge CLI and auth setup copy for non-GitHub forges. | partial | S | app/src/git/forge.ts:39-40 (unauthenticated, cli_missing); app/src/git/diff-pane.tsx:1250-1252 | UI/Workspace/ForgeSetupBanner.swift; UI/Workspace/ForgeSetupIssue.swift:7-14 (GitHub CLI only) |
| GT50 | Copy terminal ID. | missing | S | app/src/i18n/resources/en.ts (copyTerminalId, terminalIdCopiedLabel) | UI/Workspace/TerminalChip.swift:62-64 (menu offers Rename and Close only) |
| ST7 | Advanced connection URI. Upstream takes tcp://host:port?ssl=true and relay links. Ours accepts ws:// and wss:// only. | partial | S | app/src/hosts/add-host/internal/add-host-modal.tsx:287-289, 549; proto/src/daemon-endpoints.ts:157-199 (tcp: scheme) | UI/Onboarding/ConnectionURI.swift:25-31; UI/Onboarding/ConnectDirectForm.swift:93-114 |
| ST35 | Metadata generation instructions applied to titles, branches, commits and PR drafts. | missing | S | app/src/screens/settings/metadata-generation-page.tsx (instructions); proto/src/messages.ts:224-233 (instructions, v0.18.0) | Wire/HostSettings.swift:134-140 (providers only) |
| ST46 | Sidebar header and footer rows: reorder, and the sidebar view picker. Ours shows and hides History, Schedules and Usage only. | partial | S | app/src/screens/settings/sidebar/sidebar-nav-section.tsx (SidebarViewPicker, header and footer lists); app/src/i18n/resources/en.ts (settings.appearance.sidebar) | UI/Settings/SidebarPage.swift:7-59 |
| ST56 | What's new: in-app release notes. Ours opens CHANGELOG.md in the browser. | partial | S | app/src/changelog/open-changelog.ts; app/src/changelog/changelog-host.tsx | UI/Settings/HelpPage.swift:12, 23 |
| SN4 | Row metadata: last run and created time. Ours shows next run only. | partial | S | app/src/components/schedules/schedule-row.tsx:97-116 (buildMeta) | UI/Schedules/ScheduleListRow.swift:52-63 |
| SN9 | Archive-on-finish control in create and edit. Ours shows it read-only on the detail page. | partial | S | app/src/components/schedules/schedule-form-sheet.tsx:801-806 | UI/Schedules/ScheduleTargetRows.swift:25-26 (read-only); UI/Schedules/ScheduleEditorPage.swift (no toggle) |
| SN15 | paseo:// link that opens Schedules. Ours shows the unsupported alert. | missing | S | app/src/app/schedules.tsx; app/src/utils/host-routes.ts:427-428 (buildSchedulesRoute) | Store/DeepLink.swift:173 (schedules unsupported); App/RootView.swift:253-262 |
| SN35 | Workspace links with file, draft and setup intents. Ours parses them but acts only on agent and terminal. | partial | S | app/src/utils/host-routes.ts:129-173, 290-312 | Store/DeepLink.swift:8-22 (parsed); UI/Shell/ShellView.swift:348-368 |
| SN37 | Sessions, settings, welcome, new and plugin links. Ours shows the unsupported alert. | missing | S | app/src/app/sessions.tsx; app/src/app/settings/index.tsx; app/src/app/welcome.tsx; app/src/app/new.tsx; app/src/utils/host-routes.ts:415-425 | Store/DeepLink.swift:173, 204 |
| SN39 | System share sheet for content. Ours wraps it for full-screen images only. | partial | S | app/src/stores/download-store.ts:386-395 (Sharing.shareAsync) | UI/Conversation/Prose/Rich/ActivityView.swift:8-16 |
| RC30 | YAML front matter shown as key and value fields in the Markdown preview. | missing | S | app/src/file-panels/markdown-preview/index.tsx; app/src/file-panels/markdown-preview/document.ts (parseMarkdownPreviewDocument) | UI/Workspace/FileMarkdownPreview.swift (no front matter parsing) |

Size M (21):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| CH29 | Forge shorthand (#12) and agent command links in Markdown do not become links. Absorbs RC19 and RC20. | missing | M | app/src/components/markdown/renderer.tsx (useForgeShorthand, useAgentCommandHints); app/src/agent-commands/use-query.ts | none under UI/Conversation/Prose/; Store/Rich/GitHubURL.swift parses full URLs only |
| CH33 | Tool-call details in a sheet on compact layouts. Phones expand details inline. | partial | M | app/src/components/tool-call-sheet.tsx; app/src/components/message.tsx (openToolCall ~2375; shouldRenderInline = !isMobile) | UI/Conversation/Transcript/WorkStepView.swift (inline disclosure); UI/Conversation/Turn/OutputSheet.swift |
| CH45 | Archive finished subagents, or one subagent. | missing | M | app/src/subagents/archive-finished.ts; app/src/subagents/archive-subagent.ts; app/src/subagents/use-archive-finished.ts | none (agent-level archive only: UI/Conversation/Screen/ChatHeaderBar.swift); rows in UI/Conversation/Turn/ClaudeSubagentRow.swift |
| CP5 | Hardware-key chords: composer focus (Cmd+L), dictation (Cmd+D), voice (Cmd+Shift+D), mute, dictation cancel and confirm (Enter). Plus a shortcuts help sheet. Absorbs DV15 and ST54. | missing | M | app/src/keyboard/keyboard-shortcuts.ts:1133-1147, 1197-1241, 1260-1265; app/src/components/keyboard-shortcuts-dialog.tsx | UI/Shell/ShellContainerController.swift:540-556 (Cmd-K, Cmd-N, Cmd-backslash, Shift-Cmd-backslash, Escape); no help sheet |
| CP14 | Auto-attach issue or PR references typed in the draft. | missing | M | app/src/composer/forge-auto-attach.ts:1-20 (extractForgeRefs, 300 ms debounce) | none in UI/ or Store/ |
| CP16 | Review feedback as an editable composer pill. Ours sends it straight from the Changes bar. | partial | M | app/src/i18n/resources/en.ts (composer.attachments.openReview, removeReview); app/src/review/feedback/use-feedback.ts:76-85 | UI/Workspace/ChangesSendFeedbackBar.swift:162; UI/Workspace/WorkspaceReviewAttachmentBuilder.swift:41; Wire/Attachments.swift:40 |
| CP45 | Import an existing session from the draft composer (import pill). | partial | M | app/src/composer/draft/import-pill.tsx; app/src/composer/draft/workspace-tab.tsx:12, 570 | UI/Sidebar/PaseoSidebar.swift:201; UI/Workspace/WorkspacePanel.swift:175; none under UI/Draft/ |
| DV13 | Echo-cancelled (voice-processing) capture for dictation. Ours uses measurement mode without voice processing. Matters only while audio plays. | missing | M | expo-audio/ios/AudioEngine.swift:160, 166; expo-audio/ios/ExpoTwoWayAudioModule.swift:62-66 | UI/Voice/DictationController.swift:375-380 (.playAndRecord with .measurement) |
| SA24 | Create a new folder on the host and register it as a project. | missing | M | app/src/add-project-flow/new-folder-tab.tsx | UI/Sidebar/AddProjectSheet.swift (folder and GitHub modes only) |
| SA25 | Clone a GitHub repository as a project, by URL over SSH or HTTPS. Ours searches only. | partial | M | app/src/add-project-flow/clone-tab.tsx; app/src/add-project-flow/options.ts | UI/Sidebar/AddProjectSheet.swift (GitHub mode: search and Clone) |
| SA35 | Close agent tabs in bulk: above, below, others. | missing | M | app/src/screens/workspace/workspace-tab-menu.ts (closeAbove, closeBelow, closeOthers); proto/src/messages.ts (close_items_request); srv/server/session.ts (handleCloseItemsRequest) | none under UI/Conversation or UI/Workspace |
| SA54 | Keyboard shortcuts for sidebar and workspace actions: new workspace, archive, pin, search. Cmd-K and Cmd-N exist; archive and pin do not. | missing | M | app/src/keyboard/keyboard-shortcuts.ts; app/src/command-center/workspace-shortcuts.ts; app/src/components/keyboard-shortcuts-dialog.tsx | UI/Shell/ShellContainerController.swift:540-556 (existing bindings) |
| GT2 | Changed files grouped into a folder tree. | missing | M | app/src/git/changed-files-tree.tsx; app/src/git/diff-folder-row.tsx; app/src/git/diff-tree.ts | UI/Workspace/WorkspaceChangesView.swift:153 (flat ForEach) |
| GT22 | Commit graph lanes in the commit list. | partial | M | app/src/git/commits-section/commit-graph-node.tsx | UI/Workspace/ChangesCommitRow.swift (subject, short SHA, age; no graph) |
| GT30 | Forge breadth: Gitea, Forgejo and Codeberg handling. Ours names GitHub and GitLab only. | partial | M | app/src/git/forges/github.ts, gitlab.ts, gitea.ts, forgejo.ts, codeberg.ts (with .view.tsx); app/src/git/forge.ts | UI/Workspace/PROpenOnForgeRow.swift:40-47 |
| ST12 | Host appearance: name, icon, colour and sidebar badge, with live preview. Rename is the only per-host label. | missing | M | app/src/screens/settings/host-appearance-section.tsx; app/src/i18n/resources/en.ts (settings.host.appearance) | none |
| ST28 | Shown models: checked models first in pickers; reset to show all. | missing | M | app/src/provider-settings/internal/use-shown-models.tsx; app/src/provider-settings/internal/shown-models.ts | none (UI/Settings/CustomModelsSection.swift and DiscoveredModelsSection.swift list everything) |
| ST49 | Interface and code font family, and interface size. | missing | M | app/src/screens/settings/appearance/appearance-section.tsx (FontFamilyRow, interface size); app/src/i18n/resources/en.ts (settings.appearance.fonts) | none |
| ST50 | Content width: default, wide, full, custom px. | missing | M | app/src/screens/settings/appearance/appearance-section.tsx (ContentWidthRow, layout section) | none |
| SN18 | Plugin notifications toggle, and per-plugin mute. Depends on SN23 and SN24. | missing | M | app/src/components/settings/notifications-section.tsx:258-281; app/src/components/settings/notifications-model.ts:69-88; app/src/plugins/notification-open.ts | none |
| RC27 | Find within a source or text file. Upstream find is web-only. | missing | M | app/src/file-panels/source/find/index.web.tsx; app/src/file-panels/source/find/model.web.ts | none in UI/Workspace/FileSourceCode.swift or UI/Workspace/FileEditor.swift |

Size L (3):

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| SN26 | Per-plugin settings screen and plugin logs. | missing | L | app/src/app/settings/hosts/[serverId]/plugins/[pluginId]/[screenId].tsx; i18n plugin-settings.ts (Logs, Refresh) | none |
| SN29 | Plugin client runtime: compile and evaluate plugin bundles in the app. Needs an iOS architecture decision, since upstream runs plugin code unsandboxed. | missing | L | app/src/plugins/client-runtime.ts; app/src/plugins/evaluate.ts; app/src/plugins/client-bundles/store.ts; srv/server/plugins/compiler.ts; srv/server/plugins/runtime.ts | none |
| RC35 | Plugin-contributed file panels, and the remembered open-with choice. | missing | L | app/src/file-panels/plugin-host.tsx; app/src/file-panels/choice/open-with.tsx; app/src/file-panels/choice/picker.tsx; app/src/file-panels/associations.ts | none |

### 2.4 N/A on iOS (5)

Upstream gates these to desktop, web or Android, or removes them from the iOS scope. They are not parity work.

| ID | Feature and gap | Status | Size | Upstream | Our place (Swift) |
|---|---|---|---|---|---|
| ST53 | Guided first-run setup (providers, projects, orchestration, phone steps). Absorbs SA45. Upstream's setup modal never opens on native phones, and "Show setup again" is hidden on native. Ours has the welcome screen and appearance sheet. | partial | N/A | app/src/onboarding/onboarding-host.tsx:8-13; app/src/screens/settings-screen.tsx:351, 357-371 | UI/Onboarding/WelcomeView.swift; UI/Onboarding/WelcomeHome.swift; UI/Onboarding/WelcomeAppearanceSheet.swift |
| ST59 | Desktop and web-only settings: remote SSH, built-in daemon, CLI integration, app updater and release channel, desktop permissions, browser data, open location, editor, chat outline, setup again. | missing | N/A | app/src/desktop/components/integrations-section.tsx; app/src/desktop/components/desktop-permissions-section.tsx; app/src/desktop/browser/settings/browser-data-section.tsx; app/src/screens/settings/open-location/open-location-section.tsx; app/src/screens/settings/editor-section.tsx; app/src/hosts/add-host/internal/add-remote-ssh-host-modal.tsx | none |
| SA50 | Remote SSH connection. Upstream offers it only in the Electron app (isElectronRuntime()). Absorbs SN31. | missing | N/A | app/src/components/welcome-screen.tsx:244 | UI/Pairing/AddHostMethodsSheet.swift (Direct, Scan QR, Paste link only) |
| GT59 | Desktop-only: open in external editor or file manager. | missing | N/A | app/src/workspace/open-in-editor/button.tsx; app/src/workspace/open-in-file-manager/menu-item.tsx; app/src/workspace/desktop-open-targets.ts | none |
| DV10 | Paused dictation state (capture_paused). Upstream emits it only from Android; the iOS module never sends it. | missing | N/A | app/src/audio/native-audio-engine.ts:110-116; app/src/components/dictation-controls.tsx:91, 215-219; expo-audio/android/src/main/java/expo/modules/twowayaudio/AudioEngine.kt:362 | none |

---

## 3. Voice and dictation: wait and timer constants

Classes:
- Parity: upstream has the same behavior, and we match it.
- Leftover: we add a wait or timer upstream does not have.
- Inert: the constant exists, but the path that uses it does not run.
- Daemon: enforced in the daemon. The client inherits it.
- Off path: not on the dictation or voice path.

### 3.1 Our client (re-read on this host)

| # | Constant | Value | Ours (file:line) | Upstream counterpart | Class | Note |
|---|---|---|---|---|---|---|
| 1 | Wait for first word | 8 s | UI/Voice/DictationController.swift:197-199 | none. Upstream dictation has no silence stop (audit). | Leftover | Auto-stops dictation after 8 s with no recognized word. Remove. |
| 2 | Silence after speech | 2.5 s | UI/Voice/DictationController.swift:198-199 | none (audit) | Leftover, the 2 s wait | Auto-stops 2.5 s after the last recognized word. This is most likely the wait the request asks to remove. The header at :11 says "about 2 s"; the code says 2.5 s. |
| 3 | Silence check tick | 500 ms | UI/Voice/DictationController.swift:188-190 | app/src/hooks/use-dictation.shared.ts:36 DURATION_TICK_MS 1000 (audit, the clock tick only) | Leftover with rows 1 and 2 | The loop only drives the silence check and the mm:ss clock. After rows 1 and 2 go, keep a 1 s clock tick. |
| 4 | Whole-second duration | 1 s resolution | UI/Voice/DictationController.swift:45-46, 195 | app/src/hooks/use-dictation.shared.ts:36 (1000 ms, audit) | Parity | Same visible result. |
| 5 | Stop, tear down, cancel | no wait | UI/Voice/DictationController.swift:216-239, 248-260 (request.endAudio at :257, recognition.cancel at :258) | app/src/dictation/dictation-stream-sender.ts:6 drain of 30 s applies to the daemon path only (audit) | Parity (no wait); unverified | Recognition is cancelled straight after endAudio. Words not yet delivered as partials may be lost. Verify on device. |
| 6 | Deactivate before a new start | no fixed delay | UI/Voice/DictationController.swift:135, 147, 237; UI/Voice/VoiceAudioEngine.swift:121, 127 | none | Parity | Awaits the pending deactivation. No fixed sleep. |
| 7 | AEC warm-up discard | 2.0 s | UI/Voice/VoiceCapturePipeline.swift:15 (warmupDiscardSeconds). Armed at UI/Voice/VoiceAudioEngine.swift:541-548, called from :504 (reply) and :647 (cue). | expo-audio/ios/AudioEngine.swift:28-30 (discardFirstInputMillis 2000), armed on first playPCMData at :243-254 (audit) | Parity constant, inert in practice | Arming needs isCapturing (VoiceAudioEngine.swift:542). Capture stops on waiting and playing (ComposerVoiceWiring.swift:70-74), so the arm rarely happens. Decide with DV23. |
| 8 | AEC discard check | per buffer | UI/Voice/VoiceCapturePipeline.swift:55-62, 84-86 | as row 7 | Parity (same mechanism) | One timestamp compare per buffer. No timer. |
| 9 | Thinking tone first delay | 1.5 s (1_500 ms) | UI/Voice/VoiceAudioEngine.swift:581, used at :618 | app/src/voice/voice-runtime.ts:20 THINKING_TONE_MIN_SILENCE_MS 1500 (audit) | Parity | Same value. |
| 10 | Thinking tone repeat gap | 350 ms | UI/Voice/VoiceAudioEngine.swift:583, used at :622-624 | app/src/voice/voice-runtime.ts:13 THINKING_TONE_REPEAT_GAP_MS 350 (audit) | Parity | The tone repeats after its length plus 350 ms. |
| 11 | Thinking tone cancel | n/a | UI/Voice/VoiceAudioEngine.swift:465-468 (stopPlayback calls stopThinkingTone at :468), :634-638. stopCapture reaches it through stopPlayback at :339. Start and stop from UI/Conversation/Composer/ComposerVoiceWiring.swift:98-105. | app/src/voice/voice-runtime.ts:455-490 (audit) | Parity intent; unverified | The waiting phase starts the tone and also runs stopCapture, which cancels it. Whether the tone survives depends on event order. Verify on device. |
| 12 | Preview tone guard | tone length plus 1 s | UI/Voice/VoiceAudioEngine.swift:566 | none. file-playback.ts:50 is a 15 s load timeout (audit). | Ours-only guard | Harmless. Keeps the preview from hanging. |
| 13 | Mic upload coalescing | 30 deliveries per second (about 33 ms) | Store/VoiceLevel.swift:223, 237, 252; comment at UI/Voice/VoiceCapturePipeline.swift:27 | none. Upstream sends PCM as it arrives (voice-runtime.ts:634-639, audit). | Ours-only rate | Not a wait. Batches PCM before upload. |
| 14 | Upload backlog cap | 1.5 s of audio | Store/VoiceLevel.swift:225, 236, 248-249 | none | Ours-only safety | When upload stalls, the oldest audio is dropped. This can lose speech during a stall. |
| 15 | Meter publish | at most every 120 ms, or on a 0.02 change | Store/VoiceModeSession.swift:88, 271 | app/src/voice/voice-runtime.ts:21-24 (audit) | Parity | Same values. |
| 16 | Meter smoothing, store stage | attack 0.35, release 0.18 | Store/VoiceModeSession.swift:262, 268 | app/src/voice/voice-runtime.ts:21-24 (audit) | Parity | Same values. |
| 17 | Meter smoothing, meter stage | attack 0.6, release 0.15 | Store/VoiceLevel.swift:53-55, applied at :192 | none | Ours-only extra stage | Two smoothing stages run in series. Consider keeping one. |
| 18 | Composer warm-up sleeps | 2 s, then 300 ms | UI/Conversation/Composer/ComposerWarmup.swift:18, 20 | none | Off path | Render pre-warm on composer appearance. Not dictation or voice. |
| 19 | Send long-press | 0.45 s | UI/Conversation/Composer/ComposerPrimaryButton.swift:77, 82 | none | Off path | Queue and send-alternate gesture. Not a voice wait. |
| 20 | Keep-awake | no timer. On at start (:142), off on any non-listening phase (:74), off on disappear (:110). | UI/Conversation/Composer/ComposerVoiceWiring.swift:74, 110, 142 | app/src/voice/voice-runtime.ts:12, 751-752, 805 (keep-awake tag for the whole session, audit) | Parity requirement; broken | Auto-lock returns during waiting and playback. See DV28. |
| 21 | Scene exit stops voice | no timer | UI/Conversation/Screen/UserActivityWiring.swift:31-39 (audit) | app/src/contexts/voice-context.tsx:139-144 (keep-awake only, audit) | Ours-only behavior | Dictation and voice stop when the scene leaves the active state. Auto-lock during a long turn backgrounds the app and ends voice (audit). |

### 3.2 Upstream and daemon constants (from the audits, not re-read here)

| Constant | Value | Upstream location | Class | Note |
|---|---|---|---|---|
| Daemon dictation final timeout | 10 s, plus 15 s per pending segment, plus 1.5 s per pending audio second, plus 250 ms per missing sequence, 5 min cap, auto-commit at 15 s | srv/server/dictation/dictation-stream-manager.ts:19-24 | Daemon; parity only if DV2 is built | Our client does not use this path. |
| Local sherpa decode interval | 350 ms | srv/server/speech/providers/local/sherpa/sherpa-parakeet-realtime-session.ts:30 | Daemon; only with DV2 | |
| Local worker request timeout | 30 s | srv/server/speech/providers/local/worker-client.ts:28 | Daemon; only with DV2 | |
| Dictation drain idle timeout | 30 s | app/src/dictation/dictation-stream-sender.ts:6 | Client; daemon path only | Ours stops at once (row 5). |
| Dictation clock tick | 1 s | app/src/hooks/use-dictation.shared.ts:36 | Parity | Ours uses a 500 ms tick for the silence check (rows 3 and 4). |
| Thinking tone first delay | 1.5 s | app/src/voice/voice-runtime.ts:20 | Parity | Row 9. |
| Thinking tone repeat gap | 350 ms | app/src/voice/voice-runtime.ts:13 | Parity | Row 10. |
| Mic meter publish and smoothing | 120 ms; 0.02 change; attack 0.35, release 0.18 | app/src/voice/voice-runtime.ts:21-24 | Parity | Rows 15 and 16. |
| Meter telemetry | 100 ms segments, not drawn | app/src/voice/voice-runtime.ts:423-429 | Not needed | Telemetry only. |
| Keep-awake tag | whole session | app/src/voice/voice-runtime.ts:12, 751-752, 805 | Parity requirement | Row 20. |
| AEC warm-up discard | 2000 ms | expo-audio/ios/AudioEngine.swift:28-30, 243-254 | Parity | Row 7. |
| Realtime silence duration | 2000 ms | app/src/voice/realtime-voice-config.ts:4-13 (silenceDurationMs) | Upstream leftover | No consumer upstream. Not a parity requirement. |
| Realtime interrupt grace | 1000 ms | app/src/voice/realtime-voice-config.ts:4-13 (interruptGracePeriodMs) | Upstream leftover | No consumer upstream. |
| Realtime detection grace | 700 ms | app/src/voice/realtime-voice-config.ts:4-13 (detectionGracePeriodMs) | Upstream leftover | No consumer upstream. |
| Web audio warm-up | 2000 ms | app/src/audio/audio-engine.web.ts:89-91 | N/A | Web only. |
| File playback load timeout | 15 s | app/src/audio/file-playback.ts:50 | Parity-adjacent | Ours decodes mp3 and wav synchronously (UI/Voice/VoiceAudioEngine.swift:731-741, audit), so there is no timeout. Low risk. |
| Endpointing: minimum silence | 0.2 s | srv/server/speech/providers/local/sherpa/silero-vad-session.ts:15 | Daemon; inherited | Shared by both clients. |
| Endpointing: confirm and end silence | 800 ms; 1000 ms | srv/server/speech/providers/local/sherpa/silero-vad-session.ts:19-20 | Daemon; inherited | The 1000 ms end-of-speech silence is the realtime turn-end delay. Change it in the daemon. |
| Final transcript timeout | 10 s | srv/server/session/voice/voice-turn-controller.ts:14 | Daemon; inherited | |
| Voice buffer | 10 s | srv/server/session/voice/voice-session.ts:1248 | Daemon; inherited | |
| Streaming segment minimum | 1 s | srv/server/session/voice/voice-session.ts:29 | Daemon; non-voice mode only | |
| Local model download poll | 1000 ms | app/src/screens/settings/voice/use-local-speech-models.ts:8, 36-37 | Parity | Ours polls at 1 s too (Store/VoiceSettingsStore.swift:206-228, audit). |

### 3.3 The 2 s wait

- The wait the request asks to remove is most likely row 2 (2.5 s of quiet after speech), with row 1 (8 s before the first word) on the same timer. Both live in UI/Voice/DictationController.swift:197-199, polled every 500 ms at :188-190. Upstream dictation has no silence stop (audit), so both are leftovers. Keep a 1 s clock tick for the mm:ss display.
- Update the stale header at UI/Voice/DictationController.swift:11 ("after about 2 s of silence") when the timer goes.
- Row 7 (2.0 s AEC discard) matches an upstream constant, but it is inert in the current flow. It does not drive the dictation wait. Decide it together with barge-in (DV23).
- Row 9 (1.5 s thinking-tone delay) matches upstream. It is parity, not a leftover.
- Rows 18 and 19 are off the voice path.

---

## 4. What we have that upstream lacks

Rich content and artifacts:
- Sandboxed HTML, SVG and diagram artifact pages (UI/Conversation/Prose/Rich/ArtifactPage.swift, SandboxedHTMLView.swift, ArtifactDocument.swift; Store/Rich/ArtifactTitle.swift).
- Rich link cards with Open Graph title and hero image (Rich/RichLinkCard.swift, RichLinkMetadataCache.swift, RichLinkHeroCache.swift).
- GitHub PR and issue cards (Rich/GitHubPRCard.swift, Rich/RichGitHubCard.swift; Store/Rich/GitHubURL.swift).
- YouTube card with inline player (Rich/YouTubeRichCard.swift, InlineYouTubePlayer.swift).
- Map card from MapKit snapshots (Rich/RichMapCard.swift, RichMapSnapshotCache.swift).
- Gallery and file cards with Quick Look (Rich/RichGalleryCard.swift, Rich/RichFileCard.swift, Rich/QuickLookPreview.swift).
- Web page snapshot cards (Rich/RichWebCard.swift, Rich/RichWebSnapshotRenderer.swift).
- Inline SVG from workspace files (Rich/RichLocalImage.swift, Rich/RichSVGCard.swift, Rich/RichSVGImageRender.swift).
- Animated GIF frame decoding (UI/Conversation/Prose/Media/AnimatedImageDecoder.swift). Native playback is unverified.
- Inline video and audio players with waveform and tap-to-download (Media/VideoCard.swift, AudioRow.swift, AudioWaveform.swift, MediaAudioSession.swift, InlineAVPlayer.swift).
- Retry for failed media loads (Rich/MediaFailureContent.swift, Media/VideoLoadFailureBox.swift).
- Save image to Photos, and copy image (Media/MediaViewerView.swift:118, 133; DesignSystem/Components/RichActions.swift:90).
- Live preview of closed html and svg fences (Prose/MarkdownCodeBlock.swift:61; UI/Conversation/Screen/ChatController.swift:1157-1158).
- Notification thumbnails for rich media (Media/NotificationThumbnails.swift).
- Image grouping and a per-conversation media index (Store/Rich/RichImageGrouping.swift, ConversationMediaIndex.swift; UI/Conversation/Screen/ChatMediaSheet.swift).
- Entity decoding for escaped artifact bodies (Store/Rich/RichArtifactEntities.swift).
- Expand-code sheet with a line cap (Prose/ExpandedCode.swift, Prose/MarkdownCodeBlock.swift:55).

Transcript and chat:
- Turn change summary card with per-file stats (Turn/TurnChangesCard.swift, TurnChangesHeader.swift, TurnChangedFileRow.swift; wired in Transcript/ClaudeTurnView.swift).
- Quiet resolution lines after an answer (Transcript/ResolvedPermissionLines.swift, Turn/ResolutionLine.swift).
- Turn failed and canceled labels (Transcript/ClaudeTurnView.swift, Turn/TurnOutcomeLine.swift).
- Live reasoning clause in the running status line (Turn/ClaudeReasoningClause.swift).
- Mascot states (Conversation/Mascot/ClaudeCrabView.swift, ComposerCrab.swift; Store/Rich/MascotState.swift).
- In-chat find with match stepping (Transcript/ChatFindBarView.swift, ClaudeFindBar.swift). Upstream's native build has no find.

Composer:
- Camera capture (Composer/CameraCaptureView.swift; ComposerAddMenu.swift:28-30).
- A "Mention a file" add-menu item that inserts a literal @ (ComposerAddMenu.swift:40; ComposerView.swift:832-841). Low value; an extra.
- New agent and Copy agent ID in the add menu (ComposerAddMenu.swift:42-43).
- Composer mascot crab (ComposerView.swift:394-395, 940-946).
- One-time touch-and-hold queue tip (ComposerView.swift:692-698).

Dictation and voice:
- On-device dictation with SFSpeechRecognizer, using on-device recognition when the locale supports it (UI/Voice/DictationController.swift:113-131). A deliberate alternative to the daemon path (DV2).
- Live partial text written into the composer while you speak (DictationController.swift:278-302). Upstream computes partials but does not render them (app/src/composer/input/input.tsx:1636).
- Denied banner with an Open Settings action (Composer/ComposerDictationDeniedBanner.swift:9-24).
- Voice start toast naming models to download (ComposerView.swift:916-922; Store/VoiceModeSession.swift:175). Upstream ignores missingModelIds.
- Mic upload coalescing at 30 per second with a 1.5 s backlog cap (Store/VoiceLevel.swift:223-225).
- Level mapping per mode (Store/VoiceLevel.swift:13-51, audit).
- OSLog level and capture diagnostics (UI/Voice/VoiceLog.swift:7-12; LevelLog.swift:7-31; VoiceCapturePipeline.swift:103-111).

Home, system and widgets:
- Home hero with greeting and new-session composer (UI/Draft/ClaudeHomeHero.swift, ClaudeGreeting.swift).
- Home and lock-screen widgets for agents, new agent and voice (App/PaseoWidgets/AgentsWidget.swift, NewAgentControl.swift, VoiceControl.swift).
- App Shortcuts, Siri and Spotlight entities (App/Sources/PaseoShortcuts.swift, OpenAgentIntent.swift, NewAgentIntent.swift, AgentEntity.swift, AgentQuery.swift, AgentDirectory.swift).
- Allow and Deny buttons on permission notifications, with an Open fallback (App/Sources/NotificationCoordinator.swift:43-57, 249-291; App/Sources/PendingPermissionAction.swift).
- Attention sound cues with off, soft and clear levels (UI/Notifications/SoundCuePlayer.swift, SoundCueLevel.swift; App/Sources/AttentionDelivery.swift:17-30).

Sidebar, history and settings:
- Name sort (UI/Sidebar/SidebarSort.swift).
- Permanent delete from History (UI/History/ClaudeHistoryView.swift). Upstream has the delete_agent_request protocol but no UI calls it.
- Disconnect from host, with a confirmation (UI/Settings/SettingsRoot.swift:69-93).
- Accent colour: Claude or Paseo (DesignSystem/ClaudeAccent.swift:6-9; UI/Settings/GeneralAppearanceSection.swift:7-36).
- Haptic feedback and show-mascot toggles (UI/Settings/GeneralFeedbackSection.swift:6-23).
- Name for the home greeting and avatar (UI/Settings/GeneralYouSection.swift:6-30).
- Hide agent names on the Lock Screen (UI/Settings/GeneralPrivacySection.swift:6-23).
- Test notification row (UI/Settings/GeneralNotificationsSection.swift:58-92).
- About page host block (UI/Settings/AboutPage.swift:27-49).
- Schedule run history with each run's output or error (UI/Schedules/ScheduleDetailPage.swift:66; ScheduleRunsSection.swift; ScheduleRunRow.swift:37-40).

Git and terminal:
- Create-PR sheet with an editable title and description (Workspace/WorkspaceCreatePRSheet.swift). Upstream's createPr sends neither (app/src/git/actions-store.ts:271).
- Full-screen terminal session with a switcher dock (Workspace/TerminalFullScreenDock.swift, TerminalFullScreenButton.swift).

---

## 5. Unverified items

Rows whose status is unverified (4):
- CH27 Non-image attachments on sent prompts. Upstream draws files and forge references on the user message, but the protocol user_message item carries images only (proto/messages.ts). Ours shows attachments only in the composer tray. Check whether files survive send.
- CP17 Browser element attachments (Element pills). Creation path not traced; likely desktop-only. Wire/Attachments.swift:32-44 has no element case.
- GT52 Copy and paste with a text selection in the terminal (high). Relies on SwiftTerm defaults. No custom copy or paste code in UI/Workspace/PaseoTerminalSurface.swift or PaseoTerminalView.swift.
- SN11 Interval (every-N) cadence editing. Upstream edit path not traced. Ours is read-only for interval schedules (UI/Schedules/ScheduleCadenceSection.swift:10-18).

Merged rows with an unverified part:
- CH26 (absorbs RC16) Tap a sent image to open it full screen. No tap handler in UI/Conversation/Turn/ClaudeUserBubble.swift. Trace on device.
- DV16 (absorbs CP39) Realtime voice start from the composer. The composer entry was read, the voice path was traced, and nothing was run on device.
- CP41 Full-screen composer: whether the mic is visible in full screen. Verify on device.
- CP3 Stop button hidden while the field holds text. Whether upstream shows it then is unverified (composer audit).

Voice and dictation, on device (highest risk first):
- Stop cancels recognition straight after endAudio (UI/Voice/DictationController.swift:257-258). Words not yet delivered as partials may be lost. Test by speaking and stopping at once.
- Barge-in and the AEC warm-up (rows 7 and 8; DV23, DV24). Whether the daemon hears speech during reply playback once capture stays on, and whether the warm-up window ever arms (VoiceAudioEngine.swift:541-548).
- Thinking tone survival across the waiting phase change (section 3, row 11).
- Session category: deactivate sets .ambient at UI/Voice/VoiceAudioEngine.swift:152. Confirm replies are audible with the silent switch on.
- Keep-awake during a long agent turn (ComposerVoiceWiring.swift:74; DV28).
- Dictation switch has no effect (DV3). Confirm.
- Interruption and route-change resume behavior (DV11, DV27; audit).
- Failed send-now restore (CP34; Store/HostSession.swift:1314-1319).
- Speaking indicator: no view reads isSpeaking (DV21).

Device checks on rows marked have, from the audits:
- CH4 live streaming: the streaming path was read but not exercised on device.
- CH7 follow-the-tail feel and edge cases.
- CH8 reading-position anchoring at runtime.
- CH22 admonition literal marker display.
- CH23 code block language coverage (grammar by grammar), and trailing blank-line trim on copy.
- GT44 syntax highlighting depth in the read-only source viewer.
- GT53 virtual key bar hide and show keyboard toggle.
- ST2 QR retry after a failed scan attempt.
- ST5 where the host password is saved.
- ST31 browser-tools copy, compared line by line.
- ST58 diagnostics refresh control.
- SA51 per-agent reconnecting placeholders in the agent screen.
- GT19 stash-and-switch path (traced at summary level only).
- SN22 and SN34 notification tap routing (not traced in detail).
- Animated GIF native playback (RC ours-only note).

---

## 6. Duplicates folded (kept row, then folded rows)

- CH5 absorbs RC5 (streaming-safe Markdown).
- CH10 absorbs RC26 (find in conversation).
- CH11 absorbs RC28 (chat outline rail).
- CH12 absorbs RC24 (copy a user message).
- CH15 absorbs CP37 (restore rewound text into an empty composer).
- CH16 absorbs SA36 (fork target menu) and RC25 (fork from an assistant turn).
- CH18 absorbs RC23 (copy the whole turn).
- CH21 absorbs RC1 and RC2 (core Markdown blocks; GFM tables).
- CH22 absorbs RC4 (admonitions).
- CH23 absorbs RC7 and RC9 (syntax-highlighted code; copy code block).
- CH24 absorbs RC10 and RC12 (Mermaid inline; Mermaid fullscreen).
- CH25 absorbs RC13 and RC14 (images in Markdown; full-screen image viewer).
- CH26 absorbs RC16 (sent-image tap; unverified note).
- CH28 absorbs RC21 (clickable file paths).
- CH29 absorbs RC19 and RC20 (forge shorthand; agent command references).
- CH30 absorbs RC18 (long-press on links; impact taken as medium).
- CH44 and CH46 absorb SA53 (subagent sheets; background work).
- CH49 absorbs RC6 (select and copy text).
- DV1 absorbs CP38 (dictation umbrella: mic, overlay, accept and send, banners; impact high).
- DV16 absorbs CP39 (realtime voice from the composer).
- DV32 absorbs ST37 (voice settings page).
- CP5 absorbs DV15 and ST54 (hardware chords; shortcuts reference page).
- CP20 absorbs SA37 (archive slash command).
- CP25 absorbs the profile part of SA43.
- CP28 absorbs SA42 (new agent pickers; impact high).
- CP30 absorbs ST45 (default send; impact medium).
- CP41 absorbs DV14 (full-screen dictation and voice).
- SN28 absorbs CP44 (plugin pills and client slash commands).
- GT15, GT16, GT17 absorb the existing-branch, PR and worktree choices of SA28. SA28 is narrowed to terminal launch.
- GT19 absorbs SA29 (stash and switch; impact medium).
- GT46 absorbs RC29, RC31, RC32 and RC33 (Markdown, HTML, image and SVG previews).
- GT44 absorbs RC34 (read-only syntax-highlighted source).
- GT48 absorbs ST39 (terminal profiles).
- GT54 absorbs ST40 (terminal scrollback and service URL).
- SA17 absorbs ST36 (project settings).
- SA18 absorbs GT36 (copy workspace path and branch).
- SA19 absorbs GT33 (undo archive toast).
- SA27 absorbs GT35 (new worktree from a base branch; impact high).
- SA46 absorbs ST8 and ST9 (saved hosts).
- SA50 absorbs SN31 (remote SSH on the welcome screen).
- SN22 and SN34 absorb SA44 (deep links and notification taps).
- SN18, SN23, SN24, SN25 and SN26 absorb ST41 (plugins aggregate).
- ST1 to ST6 absorb SA49 (pairing umbrella).
- ST33 absorbs the skills part of SA43.
- ST42 absorbs SN16 (master notifications switch).
- ST43 absorbs SN17 and GT58 (per-event notifications; terminal attention).
- ST51 absorbs RC8 (syntax theme).
- ST53 absorbs SA45 (onboarding steps).

Folded row count by audit: chat 0, composer 4, voice 2, sessions 9, git 4, settings 9, schedules 3, rich 27. Total 58.

---

## 7. Conflicts between audits, and how they were resolved

1. Prompt outline rail. Chat audit: partial, with the rail disabled (ChatOutlineRail.swift:20). Rich audit: have, with a native rail ported. Kept partial. The upstream evidence also disagrees: the chat audit says native rail.tsx returns null, while the rich audit cites a native rail. Check upstream before acting.
2. Copy the turn's response. Chat audit: partial, plain text only, and upstream writes Markdown to the rich clipboard (message.tsx ~967). Rich audit: have, and says upstream's rich copy is web-only. Kept partial. Check upstream's clipboard path.
3. Long-press on inline links. Chat: low. Rich: medium. Kept medium.
4. Syntax highlight theme. Settings: missing, low. Rich: partial, medium. Kept partial, medium.
5. Default send while running. Composer: low. Settings: medium. Kept medium.
6. New-agent draft controls. Composer: low. Sessions: high. Kept high.
7. Profiles in pickers. Composer: missing, low, and a documented design choice (Store/DraftSession.swift:73). Sessions: partial, medium. Kept missing, medium, flagged as a product call.
8. Plugin UI contributions. Schedules: medium. Composer pills: low. Kept medium.
9. Per-event notifications. Settings: partial. Schedules: missing. Kept partial.
10. Full-screen composer. Composer: have (Done and Send). Voice: missing (no mic or voice entry). Kept partial, medium.
11. Dictation failure banner. Composer: have (banners with retry). Voice: partial (no Discard). Kept partial, low.
12. Realtime voice from the composer. Composer: unverified. Voice: have, with the voice path traced. Kept have.
13. Sent-image tap. Chat: have. Rich: unverified. Kept have, with the unverified note in section 5.
14. Remote SSH. Schedules: medium. Settings and sessions: low. Upstream gates it to Electron (welcome-screen.tsx:244). Kept N/A.
15. First-run setup. Sessions: partial, low. Settings: partial, medium. Schedules scope note: the upstream modal never opens on native phones. Kept N/A.
16. Sidebar shortcuts. Sessions: says there are no bindings for new workspace, archive, pin or search. Composer audit: ShellContainerController.swift:540-556 binds Cmd-K, Cmd-N, Cmd-backslash, Shift-Cmd-backslash and Escape. Kept missing, low, with the existing bindings noted.
17. Branch switch with stash. Sessions: low. Git: medium. Kept git's medium, as have.
18. Dictation silence timer. The header at DictationController.swift:11 says about 2 s. The code says 8 s before the first word and 2.5 s after speech (:197-199). The code wins, and the header is stale.
19. Thinking-tone cancel. The voice audit cites stopCapture reaching stopThinkingTone at VoiceAudioEngine.swift:339 and 466-468. Re-read: stopCapture calls stopPlayback at :339, and stopPlayback calls stopThinkingTone at :468. Both steps are confirmed. Device behavior is unverified.
20. Pull from upstream. Git audit: have, with a gap (dirty-tree and up-to-date guards missing). Kept have.
