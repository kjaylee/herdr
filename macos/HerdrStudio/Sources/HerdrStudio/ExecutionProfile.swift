import Foundation

enum AgentTool: String, CaseIterable, Identifiable, Sendable {
    case codex
    case claude

    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }
}

struct AgentExecutionProfile: Equatable, Sendable {
    let executableURL: URL
    let arguments: [String]

    var argv: [String] {
        [executableURL.path] + arguments
    }

    static func guarded(
        tool: AgentTool,
        goal: String,
        locator: ExecutableLocator = ExecutableLocator()
    ) throws -> Self {
        switch tool {
        case .codex:
            Self(
                executableURL: try locator.locate("codex"),
                arguments: ["-s", "workspace-write", "-a", "on-request", goal]
            )
        case .claude:
            Self(
                executableURL: try locator.locate("claude"),
                arguments: ["--permission-mode", "auto", goal]
            )
        }
    }
}

enum ExecutionProfileSelection: Equatable, Sendable {
    case guarded(AgentExecutionProfile)
    case requiresConfirmation
}

enum OrchestratorPrompt {
    static func make(goal: String) -> String {
        """
        Act as the orchestrator for this project goal:

        \(goal)

        Decompose the work into explicit planner, executor, and verifier tasks. Have the planner define the approach and acceptance checks, the executor implement the scoped work, and the verifier independently check the result. Stay inside the selected project, use guarded permissions, and do not approve destructive or external actions automatically. Do not report completion until the verifier provides concrete verification evidence, including the commands run and their outcomes.
        """
    }
}
