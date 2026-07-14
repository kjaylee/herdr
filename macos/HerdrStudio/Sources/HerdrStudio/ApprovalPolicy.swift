import Foundation

enum ApprovalDecision: Equatable, Sendable {
    case automatic
    case requiresConfirmation
}

enum ProposedAction: Equatable, Sendable {
    case read
    case search
    case edit(path: String)
    case runTests
    case startGuardedAgent
    case delete(path: String)
    case writeOutsideProject(path: String)
    case gitPush
    case deploy
    case sendExternalMessage
    case accessSecret
    case elevatePrivileges
    case unknown
}

struct ApprovalPolicy: Sendable {
    private let projectRoot: URL

    init(projectRoot: URL) {
        self.projectRoot = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
    }

    func decision(
        for action: ProposedAction,
        agentStatus: AgentStatus? = nil
    ) -> ApprovalDecision {
        guard agentStatus != .blocked else {
            return .requiresConfirmation
        }

        switch action {
        case .read, .search, .runTests, .startGuardedAgent:
            return .automatic
        case let .edit(path):
            return isInsideProject(path) ? .automatic : .requiresConfirmation
        case .delete,
             .writeOutsideProject,
             .gitPush,
             .deploy,
             .sendExternalMessage,
             .accessSecret,
             .elevatePrivileges,
             .unknown:
            return .requiresConfirmation
        }
    }

    func executionProfile(
        for tool: AgentTool,
        goal: String,
        agentStatus: AgentStatus?,
        locator: ExecutableLocator = ExecutableLocator()
    ) throws -> ExecutionProfileSelection {
        guard decision(for: .startGuardedAgent, agentStatus: agentStatus) == .automatic else {
            return .requiresConfirmation
        }
        return .guarded(try .guarded(tool: tool, goal: goal, locator: locator))
    }

    private func isInsideProject(_ path: String) -> Bool {
        let candidate: URL
        if path.hasPrefix("/") {
            candidate = URL(fileURLWithPath: path)
        } else {
            candidate = projectRoot.appendingPathComponent(path)
        }

        let rootParts = projectRoot.pathComponents
        let candidateParts = candidate
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .pathComponents
        return candidateParts.starts(with: rootParts)
    }
}
