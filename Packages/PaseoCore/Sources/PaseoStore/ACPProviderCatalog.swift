import PaseoProtocol

// Source: paseo/main `packages/app/src/data/acp-provider-catalog.ts`. The catalogue is
// client-side data: the daemon has no catalog RPC, so every client vendors the same list and
// adds an entry by writing it into `config.providers` (see `configPatch` below).

/// One provider the app can offer in Settings → Providers → Add provider.
public struct ACPProviderCatalogEntry: Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var description: String
    public var version: String
    public var installLink: String
    public var command: [String]
    public var env: [String: String]?
    public var params: JSONValue?
    /// The host feature that ships this provider’s adapter. A host that has it needs only
    /// `enabled: true`; an older host falls back to an ACP command entry, or is told to update.
    public var bundledProviderFeature: String?
}

/// The ACP provider catalogue, in upstream’s order (which is roughly alphabetical by title).
public enum ACPProviderCatalog {
    public static let all: [ACPProviderCatalogEntry] = [
        ACPProviderCatalogEntry(
            id: "agoragentic-acp",
            title: "Agoragentic",
            description: "Agent marketplace with 174+ AI capabilities. Browse, invoke, and pay for agent services settled in USDC on Base L2.",
            version: "1.3.6",
            installLink: "https://agoragentic.com",
            command: ["npx", "-y", "agoragentic-mcp@1.3.6", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "amp-acp",
            title: "Amp",
            description: "ACP wrapper for Amp - the frontier coding agent",
            version: "0.7.0",
            installLink: "https://github.com/tao12345666333/amp-acp",
            command: ["amp-acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "auggie",
            title: "Auggie CLI",
            description: "Augment Code's powerful software agent, backed by industry-leading context engine",
            version: "0.36.0",
            installLink: "https://www.augmentcode.com/",
            command: ["npx", "-y", "@augmentcode/auggie@0.36.0", "--acp"],
            env: ["AUGMENT_DISABLE_AUTO_UPDATE": "1"],
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "autohand",
            title: "Autohand Code",
            description: "Autohand Code - AI coding agent powered by Autohand AI",
            version: "0.2.1",
            installLink: "https://www.autohand.ai/cli/",
            command: ["npx", "-y", "@autohandai/autohand-acp@0.2.1"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "cline",
            title: "Cline",
            description: "Autonomous coding agent CLI - capable of creating/editing files, running commands, using the browser, and more",
            version: "3.0.73",
            installLink: "https://cline.bot/cli",
            command: ["npx", "-y", "cline@3.0.73", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "codebuddy-code",
            title: "Codebuddy Code",
            description: "Tencent Cloud's official intelligent coding tool",
            version: "manual",
            installLink: "https://www.codebuddy.cn/cli/",
            command: ["codebuddy", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "codewhale",
            title: "CodeWhale",
            description: "Terminal coding agent for DeepSeek V4 and open models",
            version: "0.8.55",
            installLink: "https://codewhale.net/",
            command: ["codewhale", "serve", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "cortex-code",
            title: "Cortex Code",
            description: "Snowflake's Cortex Code coding agent",
            version: "1.0.73",
            installLink: "https://docs.snowflake.com/en/user-guide/cortex-code/cortex-code-cli",
            command: ["cortex", "acp", "serve"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "corust-agent",
            title: "Corust Agent",
            description: "Co-building with a seasoned Rust partner.",
            version: "0.5.1",
            installLink: "https://github.com/Corust-ai/corust-agent-release/releases",
            command: ["corust-agent-acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "crow-cli",
            title: "crow-cli",
            description: "Minimal ACP Native Coding Agent",
            version: "0.1.23",
            installLink: "https://crow-ai.dev/",
            command: ["crow-cli", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "cursor",
            title: "Cursor",
            description: "Cursor's coding agent",
            version: "2026.03.30",
            installLink: "https://docs.cursor.com/en/cli/overview",
            command: ["cursor-agent", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "deepagents",
            title: "DeepAgents",
            description: "Batteries-included AI coding and general purpose agent powered by LangChain.",
            version: "0.1.36",
            installLink: "https://docs.langchain.com/oss/javascript/deepagents/overview",
            command: ["npx", "-y", "deepagents-acp@0.1.36"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "devin",
            title: "Devin CLI",
            description: "Cognition's Devin for Terminal via Agent Client Protocol",
            version: "manual",
            installLink: "https://cli.devin.ai/docs",
            command: ["devin", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "dimcode",
            title: "DimCode",
            description: "A coding agent that puts leading models at your command.",
            version: "0.5.21",
            installLink: "https://dimcode.dev/docs/acp.html",
            command: ["npx", "-y", "dimcode@0.5.21", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "dirac",
            title: "Dirac",
            description: "Reduces API costs by more than 50%, produces better and faster work. Uses Hash anchored parallel edits, AST manipulation and a whole lot of neat optimizations. Fully Open Source.",
            version: "0.5.23",
            installLink: "https://dirac.run",
            command: ["npx", "-y", "dirac-cli@0.5.23", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "factory-droid",
            title: "Factory Droid",
            description: "Factory Droid - AI coding agent powered by Factory AI",
            version: "1.20.0",
            installLink: "https://factory.ai/product/cli",
            command: ["npx", "-y", "droid@1.20.0", "exec", "--output-format", "acp-daemon"],
            env: ["DROID_DISABLE_AUTO_UPDATE": "true", "FACTORY_DROID_AUTO_UPDATE_ENABLED": "false"],
            params: .object(["supportsMcpServers": .bool(false)]),
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "fast-agent",
            title: "fast-agent",
            description: "Code and build agents with comprehensive multi-provider support",
            version: "0.10.47",
            installLink: "https://fast-agent.ai/acp/",
            command: ["uvx", "--from", "fast-agent-acp==0.10.47", "fast-agent-acp", "-x"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "fx",
            title: "fx",
            description: "Vercel Labs' tiny, open, native coding agent",
            version: "manual",
            installLink: "https://fx.sh/docs/getting-started/installation",
            command: ["fx", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: "fxProvider"
        ),
        ACPProviderCatalogEntry(
            id: "gemini",
            title: "Gemini CLI",
            description: "Google's official CLI for Gemini",
            version: "0.65.0",
            installLink: "https://geminicli.com",
            command: ["npx", "-y", "@google/gemini-cli@0.65.0", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "gjc",
            title: "Gajae Code",
            description: "Runs on the Claude/Codex/Gemini subscription you already pay for. Plan-before-mutation workflows, evidence-gated execution, and approval prompts for shell and destructive edits.",
            version: "manual",
            installLink: "https://gajae-code.com",
            command: ["gjc", "acp"],
            env: ["GJC_ACP_PERMISSION_MODE": "prompt"],
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "glm-acp-agent",
            title: "GLM Agent",
            description: "ACP agent powered by Zhipu AI's GLM Coding Plan models (glm-5.3, glm-5.3-flash, glm-5-turbo, glm-4.7). Supports streaming, tool calls, mid-session model switching, image input via Z.AI Coding Plan Vision MCP, and session load/fork/resume with on-disk persistence.",
            version: "1.15.0",
            installLink: "https://github.com/stefandevo/glm-acp-agent",
            command: ["npx", "-y", "glm-acp-agent@1.15.0"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "goose",
            title: "goose",
            description: "A local, extensible, open source AI agent that automates engineering tasks",
            version: "1.33.1",
            installLink: "https://block.github.io/goose/",
            command: ["goose", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: "gooseProvider"
        ),
        ACPProviderCatalogEntry(
            id: "grok",
            title: "Grok",
            description: "xAI's Grok Build agentic coding CLI with plan mode and parallel subagents. Requires a SuperGrok or X Premium+ subscription.",
            version: "0.2.11",
            installLink: "https://docs.x.ai/build/overview",
            command: ["grok", "agent", "stdio"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "hermes",
            title: "Hermes",
            description: "Nous Research self-improving AI agent",
            version: "manual",
            installLink: "https://hermes-agent.nousresearch.com/docs/user-guide/features/acp",
            command: ["hermes", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: "hermesProvider"
        ),
        ACPProviderCatalogEntry(
            id: "hoplite",
            title: "Hoplite",
            description: "Cloud coding agent through the local hoplite acp bridge",
            version: "manual",
            installLink: "https://hoplite.sh/docs/cli#install",
            command: ["hoplite", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: "hopliteProvider"
        ),
        ACPProviderCatalogEntry(
            id: "junie",
            title: "Junie",
            description: "AI Coding Agent by JetBrains",
            version: "1468.30.0",
            installLink: "https://junie.jetbrains.com/docs/junie-cli-acp.html",
            command: ["junie", "--acp", "true"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "kilo",
            title: "Kilo",
            description: "The open source coding agent",
            version: "7.2.40",
            installLink: "https://kilo.ai/docs/code-with-ai/platforms/cli",
            command: ["kilo", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "kiro",
            title: "Kiro CLI",
            description: "Amazon's AI coding agent with native ACP support",
            version: "manual",
            installLink: "https://kiro.dev/docs/cli/acp/",
            command: ["kiro-cli", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "kimi",
            title: "Kimi Code CLI",
            description: "Moonshot AI's open-source terminal coding agent",
            version: "0.11.0",
            installLink: "https://github.com/MoonshotAI/kimi-code",
            command: ["kimi", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "minimax-code",
            title: "MiniMax Code",
            description: "MiniMax's coding agent for the terminal",
            version: "0.6.13",
            installLink: "https://agent.minimax.io",
            command: ["npx", "-y", "-p", "@minimax-ai/code@0.6.13", "mcode", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "minion-code",
            title: "Minion Code",
            description: "An enhanced AI code assistant built on the Minion framework with rich development tools",
            version: "0.1.45",
            installLink: "https://github.com/femto/minion-code",
            command: ["uvx", "--from", "minion-code==0.1.45", "minion-code", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "mistral-vibe",
            title: "Mistral Vibe",
            description: "Mistral's open-source coding assistant",
            version: "2.9.3",
            installLink: "https://github.com/mistralai/mistral-vibe",
            command: ["vibe-acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "nova",
            title: "Nova",
            description: "Nova by Compass AI - a fully-fledged software engineer at your command",
            version: "1.1.59",
            installLink: "https://www.compassap.ai/portfolio/nova.html",
            command: ["npx", "-y", "@compass-ai/nova@1.1.59", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "poolside",
            title: "Poolside",
            description: "Poolside's coding agent",
            version: "1.0.0",
            installLink: "https://docs.poolside.ai/cli/pool",
            command: ["pool", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "qoder",
            title: "Qoder CLI",
            description: "AI coding assistant with agentic capabilities",
            version: "1.1.78",
            installLink: "https://qoder.com",
            command: ["npx", "-y", "@qoder-ai/qodercli@1.1.78", "--acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "qwen-code",
            title: "Qwen Code",
            description: "Alibaba's Qwen coding assistant",
            version: "0.26.0",
            installLink: "https://qwenlm.github.io/qwen-code-docs/en/users/overview",
            command: ["npx", "-y", "@qwen-code/qwen-code@0.26.0", "--acp", "--experimental-skills"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "sigit",
            title: "siGit Code",
            description: "Local-first coding agent. Runs entirely on your machine with optional on-device LLM inference via Onde.",
            version: "1.0.3",
            installLink: "https://github.com/getsigit/sigit",
            command: ["sigit"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "stakpak",
            title: "Stakpak",
            description: "Open-source DevOps agent in Rust with enterprise-grade security",
            version: "0.3.80",
            installLink: "https://stakpak.dev/",
            command: ["stakpak", "acp"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "traecli",
            title: "TRAE CLI",
            description: "ByteDance's official TRAE coding agent with native ACP support",
            version: "manual",
            installLink: "https://docs.trae.cn/cli_get-started-with-trae-cli",
            command: ["traecli", "acp", "serve"],
            env: nil,
            params: nil,
            bundledProviderFeature: nil
        ),
        ACPProviderCatalogEntry(
            id: "vtcode",
            title: "VT Code",
            description: "An open-source coding agent with LLM-native code understanding and robust shell safety. Supports multiple LLM providers with automatic failover and efficient context management.",
            version: "0.96.14",
            installLink: "https://github.com/vinhnx/VTCode/blob/main/docs/guides/zed-acp.md",
            command: ["vtcode", "acp"],
            env: ["VT_ACP_ENABLED": "1", "VT_ACP_ZED_ENABLED": "1"],
            params: nil,
            bundledProviderFeature: nil
        ),
    ]
}
