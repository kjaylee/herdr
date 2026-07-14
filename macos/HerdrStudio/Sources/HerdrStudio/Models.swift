import Foundation

enum AgentStatus: String, Codable, CaseIterable, Sendable {
    case idle
    case working
    case blocked
    case done
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = AgentStatus(rawValue: rawValue) ?? .unknown
    }
}

struct HerdrStatus: Decodable, Sendable {
    let client: ClientStatus
    let server: ServerStatus
    let update: UpdateStatus
}

struct ClientStatus: Decodable, Sendable {
    let version: String
    let channel: String
    let `protocol`: Int
    let binary: String
    let session: String?
}

struct ServerStatus: Decodable, Sendable {
    let status: String
    let running: Bool
    let version: String?
    let `protocol`: Int?
    let compatible: Bool?
    let socket: String
    let session: String?
    let restartNeeded: Bool?

    private enum CodingKeys: String, CodingKey {
        case status, running, version, `protocol`, compatible, socket, session
        case restartNeeded = "restart_needed"
    }
}

struct UpdateStatus: Decodable, Sendable {
    let restartNeeded: Bool?

    private enum CodingKeys: String, CodingKey {
        case restartNeeded = "restart_needed"
    }
}

struct HerdrResponse<Result: Decodable & Sendable>: Decodable, Sendable {
    let id: String
    let result: Result?
    let error: HerdrAPIError?
}

struct HerdrAPIError: Decodable, Error, Sendable {
    let code: String
    let message: String
}

struct SnapshotResult: Decodable, Sendable {
    let type: String
    let snapshot: SessionSnapshot
}

struct SessionSnapshot: Decodable, Sendable {
    let version: String
    let `protocol`: Int
    let focusedWorkspaceID: String?
    let focusedTabID: String?
    let focusedPaneID: String?
    let workspaces: [WorkspaceInfo]
    let panes: [PaneInfo]
    let agents: [AgentInfo]

    var focusedAgent: AgentInfo? {
        guard let focusedPaneID else { return nil }
        return agents.first { $0.paneID == focusedPaneID }
    }

    private enum CodingKeys: String, CodingKey {
        case version, `protocol`, workspaces, panes, agents
        case focusedWorkspaceID = "focused_workspace_id"
        case focusedTabID = "focused_tab_id"
        case focusedPaneID = "focused_pane_id"
    }
}

struct PaneInfo: Decodable, Sendable {
    let paneID: String
    let terminalID: String
    let workspaceID: String
    let tabID: String
    let focused: Bool
    let cwd: String?
    let foregroundCWD: String?

    private enum CodingKeys: String, CodingKey {
        case focused, cwd
        case paneID = "pane_id"
        case terminalID = "terminal_id"
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
        case foregroundCWD = "foreground_cwd"
    }
}

struct WorkspaceInfo: Decodable, Identifiable, Sendable {
    let workspaceID: String
    let number: Int
    let label: String
    let focused: Bool
    let paneCount: Int
    let tabCount: Int
    let activeTabID: String
    let status: AgentStatus

    var id: String { workspaceID }

    private enum CodingKeys: String, CodingKey {
        case label, focused, number
        case workspaceID = "workspace_id"
        case paneCount = "pane_count"
        case tabCount = "tab_count"
        case activeTabID = "active_tab_id"
        case status = "agent_status"
    }
}

struct AgentInfo: Decodable, Identifiable, Sendable {
    let terminalID: String
    let name: String?
    let agent: String?
    let displayAgent: String?
    let status: AgentStatus
    let workspaceID: String
    let tabID: String
    let paneID: String
    let focused: Bool
    let cwd: String?
    let revision: UInt64

    var id: String { terminalID }
    var displayName: String { name ?? displayAgent ?? agent ?? terminalID }

    private enum CodingKeys: String, CodingKey {
        case name, agent, focused, cwd, revision
        case terminalID = "terminal_id"
        case displayAgent = "display_agent"
        case status = "agent_status"
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
        case paneID = "pane_id"
    }
}

struct AgentListResult: Decodable, Sendable {
    let type: String
    let agents: [AgentInfo]
}

struct AgentReadResult: Decodable, Sendable {
    let type: String
    let read: TerminalRead
}

struct TerminalRead: Decodable, Sendable {
    let paneID: String
    let workspaceID: String
    let tabID: String
    let source: String
    let format: String
    let text: String
    let revision: UInt64
    let truncated: Bool

    private enum CodingKeys: String, CodingKey {
        case source, format, text, revision, truncated
        case paneID = "pane_id"
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
    }
}

struct WorkspaceCreatedResult: Decodable, Sendable {
    let type: String
    let workspace: WorkspaceInfo
}

struct AgentStartedResult: Decodable, Sendable {
    let type: String
    let agent: AgentInfo
    let argv: [String]
}

struct OKResult: Decodable, Sendable {
    let type: String
}
