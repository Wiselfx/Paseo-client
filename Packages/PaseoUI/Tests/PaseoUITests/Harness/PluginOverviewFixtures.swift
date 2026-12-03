import Foundation

/// Shared README fixtures for the overview slot tests. The realistic one is deliberately many
/// screens tall at a phone width: a fixed placeholder can never match it, which is why the
/// overview is the listing page's last section (d131b54230 review).
enum PluginOverviewFixtures {
    static let shortReadme = "# Demo\n\nA small plugin that does one thing."

    static let realisticReadme = """
        # Demo

        Demo is a small plugin that does one thing well: it keeps a running note beside the agent
        and shows it in the workspace panel. It is built for people who want a scratchpad that
        follows the conversation without opening another app.

        ## Install

        Install from the plugin directory, or from a source:

        ```sh
        npm install -g demo-plugin
        ```

        The installer checks the host version first. A host older than the plugin's minimum shows
        an update prompt instead of installing a plugin it cannot run.

        ## Getting started

        Open a workspace, then choose Demo from the plugin menu. The first launch creates a note
        file next to the workspace and opens it beside the conversation. Changes are saved as you
        type; there is no save button.

        ### Configuration

        | Option | Default | Description |
        | --- | --- | --- |
        | `notePath` | `.paseo/demo.md` | Where the note lives, relative to the workspace. |
        | `autosave` | `true` | Save on every edit instead of on blur. |
        | `showInPanel` | `true` | Keep the note visible beside the transcript. |

        ### Commands

        - `Demo: Open note` shows the note in the panel.
        - `Demo: Clear note` empties the note after a confirmation.
        - `Demo: Copy note` copies the Markdown to the clipboard.

        ## How it works

        The plugin registers a small sidebar view and one workspace command. It reads and writes
        only the files it owns, so archiving a workspace leaves nothing behind. Everything else is
        handled by the host, which means the plugin behaves the same on a phone, a tablet and the
        desktop app.

        A note is plain Markdown. Links to files in the workspace open in the file viewer, and
        images render inline when the host can read them. The plugin never fetches a URL itself.

        ## Troubleshooting

        If the note does not appear, check that the workspace has finished loading and that the
        plugin is enabled for this host. A failed save keeps the text in memory and shows an error
        under the note instead of discarding it.

        ## Contributing

        Issues and pull requests are welcome. Run the test suite before sending a change, and keep
        the note format compatible with plain Markdown so other clients can read it too.
        """
}
