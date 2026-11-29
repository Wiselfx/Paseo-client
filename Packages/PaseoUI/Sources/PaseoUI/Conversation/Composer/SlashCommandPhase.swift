#if canImport(UIKit)
/// How far the slash-command list has got: idle (nothing asked yet), loading (the daemon is
/// answering) or ready (`commands` is the answer). Shared by a conversation's controller and a
/// draft's menus so both drive the same `SlashMenu`.
enum SlashCommandPhase {
    case idle, loading, ready
}
#endif
