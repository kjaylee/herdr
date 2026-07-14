import Foundation

struct ChatMessage: Identifiable, Sendable {
  enum Role: Sendable {
    case user
    case system
  }

  let id = UUID()
  let role: Role
  let text: String
}

@MainActor
final class StudioStore: ObservableObject {
  @Published private(set) var status: HerdrStatus?
  @Published private(set) var workspaces: [WorkspaceInfo] = []
  @Published private(set) var agents: [AgentInfo] = []
  @Published var selectedWorkspaceID: String?
  @Published var selectedAgentID: String?
  @Published private(set) var terminalSnapshot: TerminalRead?
  @Published private(set) var messages: [ChatMessage] = []
  @Published var draft = ""
  @Published var goalDraft = ""
  @Published var orchestratorTool: AgentTool = .codex
  @Published private(set) var errorMessage: String?
  @Published private(set) var isLoading = false
  @Published private(set) var isPerformingAction = false

  private let client: HerdrCLIClient
  private var projectURLsByWorkspaceID: [String: URL] = [:]
  private var isRefreshLoopActive = false
  private var refreshPending = false
  private var terminalPollingGeneration = 0
  private var terminalInputTail: Task<String?, Never>?

  init(client: HerdrCLIClient = HerdrCLIClient()) {
    self.client = client
  }

  var selectedAgent: AgentInfo? {
    agents.first { $0.id == selectedAgentID }
  }

  var selectedWorkspace: WorkspaceInfo? {
    workspaces.first { $0.id == selectedWorkspaceID }
  }

  var selectedProjectURL: URL? {
    guard let selectedWorkspaceID else { return nil }
    return projectURLsByWorkspaceID[selectedWorkspaceID]
  }

  var canLaunchAgent: Bool {
    selectedWorkspace != nil
      && selectedProjectURL != nil
      && !goalDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !isPerformingAction
      && manualConfirmationMessage == nil
  }

  var manualConfirmationMessage: String? {
    guard selectedAgent?.status == .blocked || selectedWorkspace?.status == .blocked else {
      return nil
    }
    return
      "Manual confirmation required. Review the blocked request in the agent terminal; Studio never approves it automatically."
  }

  func refreshContinuously() async {
    guard !isRefreshLoopActive else { return }
    isRefreshLoopActive = true
    defer { isRefreshLoopActive = false }

    while !Task.isCancelled {
      await refresh()
      do {
        try await ContinuousClock().sleep(for: .seconds(1))
      } catch {
        return
      }
    }
  }

  func refresh() async {
    guard !isLoading else {
      refreshPending = true
      return
    }

    repeat {
      refreshPending = false
      isLoading = true
      await performRefresh()
      isLoading = false
    } while refreshPending && !Task.isCancelled
  }

  private func performRefresh() async {
    do {
      let newStatus = try await client.status()
      status = newStatus
      guard newStatus.server.running else {
        workspaces = []
        agents = []
        terminalSnapshot = nil
        return
      }

      async let snapshotRequest = client.snapshot()
      async let agentsRequest = client.listAgents()
      let (snapshot, listedAgents) = try await (snapshotRequest, agentsRequest)
      workspaces = snapshot.workspaces
      agents = listedAgents
      errorMessage = nil

      for pane in snapshot.panes {
        guard let cwd = pane.cwd else { continue }
        if projectURLsByWorkspaceID[pane.workspaceID] == nil || pane.focused {
          projectURLsByWorkspaceID[pane.workspaceID] =
            URL(
              fileURLWithPath: cwd,
              isDirectory: true
            ).standardizedFileURL
        }
      }

      for agent in listedAgents {
        if projectURLsByWorkspaceID[agent.workspaceID] == nil,
          let cwd = agent.cwd
        {
          projectURLsByWorkspaceID[agent.workspaceID] =
            URL(
              fileURLWithPath: cwd,
              isDirectory: true
            ).standardizedFileURL
        }
      }

      if selectedWorkspaceID == nil || selectedWorkspace == nil {
        selectedWorkspaceID =
          snapshot.workspaces.first(where: \.focused)?.id
          ?? snapshot.workspaces.first?.id
      }

      if selectedAgentID == nil || selectedAgent == nil {
        selectedAgentID = snapshot.focusedAgent?.id ?? agents.first?.id
      }
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func addProject(folder: URL) async {
    guard !isPerformingAction else { return }
    isPerformingAction = true
    errorMessage = nil
    defer { isPerformingAction = false }

    do {
      let projectURL = folder.standardizedFileURL.resolvingSymlinksInPath()
      let workspace = try await client.createWorkspace(
        cwd: projectURL,
        label: projectURL.lastPathComponent
      )
      projectURLsByWorkspaceID[workspace.id] = projectURL
      selectedWorkspaceID = workspace.id
      if !workspaces.contains(where: { $0.id == workspace.id }) {
        workspaces.append(workspace)
      }
      await refresh()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func selectWorkspace(_ workspace: WorkspaceInfo) {
    selectedWorkspaceID = workspace.id
    selectedAgentID = agents.first(where: { $0.workspaceID == workspace.id })?.id
  }

  func selectAgent(_ agent: AgentInfo) {
    selectedAgentID = agent.id
    selectedWorkspaceID = agent.workspaceID
  }

  func startAgent(tool: AgentTool) async {
    await startAgent(tool: tool, orchestrator: false)
  }

  func startOrchestrator() async {
    await startAgent(tool: orchestratorTool, orchestrator: true)
  }

  func interruptSelectedAgent() async {
    guard let selectedAgent, !isPerformingAction else { return }
    isPerformingAction = true
    errorMessage = nil
    defer { isPerformingAction = false }

    do {
      try await client.sendKeys(
        paneID: selectedAgent.paneID,
        keys: ["ctrl+c"]
      )
      messages.append(
        ChatMessage(role: .system, text: "Sent Ctrl+C to \(selectedAgent.displayName).")
      )
      await refresh()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func resumeSelectedAgent() async {
    guard let selectedAgent, !isPerformingAction else { return }
    isPerformingAction = true
    errorMessage = nil
    defer { isPerformingAction = false }

    let message =
      "Continue from the current project state. Re-check what is already complete, keep progressing toward the assigned goal, and provide verification evidence before reporting completion."
    do {
      try await client.submitAgent(
        target: selectedAgent.terminalID,
        paneID: selectedAgent.paneID,
        text: message
      )
      messages.append(ChatMessage(role: .system, text: "Resume message sent."))
      await refresh()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func pollTerminal(
    paneID: String,
    interval: Duration = .milliseconds(350)
  ) async {
    terminalPollingGeneration &+= 1
    let generation = terminalPollingGeneration
    if terminalSnapshot?.paneID != paneID {
      terminalSnapshot = nil
    }

    while !Task.isCancelled,
      terminalPollingGeneration == generation,
      selectedAgent?.paneID == paneID
    {
      await refreshTerminalSnapshot(paneID: paneID, generation: generation)
      guard terminalPollingGeneration == generation else { return }
      do {
        try await ContinuousClock().sleep(for: interval)
      } catch {
        return
      }
    }
  }

  func sendTerminalInput(_ data: Data, toPaneID paneID: String) async {
    let previousInput = terminalInputTail
    let operation = Task<String?, Never> { [weak self] in
      _ = await previousInput?.value
      guard let self, self.selectedAgent?.paneID == paneID else {
        return "Terminal selection changed; input was not sent."
      }
      do {
        try await self.client.sendPaneInput(paneID: paneID, data: data)
        return nil
      } catch {
        return error.localizedDescription
      }
    }
    terminalInputTail = operation
    errorMessage = await operation.value
  }

  private func refreshTerminalSnapshot(paneID: String, generation: Int) async {
    do {
      let snapshot = try await client.readPaneVisibleANSI(paneID: paneID)
      guard !Task.isCancelled,
        terminalPollingGeneration == generation,
        selectedAgent?.paneID == paneID
      else {
        return
      }
      guard
        terminalSnapshot?.paneID != snapshot.paneID
          || terminalSnapshot?.revision != snapshot.revision
      else {
        return
      }
      terminalSnapshot = snapshot
      errorMessage = nil
    } catch is CancellationError {
      return
    } catch {
      guard terminalPollingGeneration == generation,
        selectedAgent?.paneID == paneID
      else { return }
      errorMessage = error.localizedDescription
    }
  }

  func sendDraft() async {
    guard let selectedAgent else { return }
    let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !message.isEmpty else { return }

    draft = ""
    messages.append(ChatMessage(role: .user, text: message))
    do {
      try await client.submitAgent(
        target: selectedAgent.terminalID,
        paneID: selectedAgent.paneID,
        text: message
      )
    } catch {
      let detail = error.localizedDescription
      errorMessage = detail
      messages.append(ChatMessage(role: .system, text: detail))
    }
  }

  private func startAgent(tool: AgentTool, orchestrator: Bool) async {
    guard !isPerformingAction,
      let workspace = selectedWorkspace,
      let projectURL = selectedProjectURL
    else {
      return
    }
    let goal = goalDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !goal.isEmpty else { return }

    let prompt = orchestrator ? OrchestratorPrompt.make(goal: goal) : goal
    let policy = ApprovalPolicy(projectRoot: projectURL)
    let selection: ExecutionProfileSelection
    do {
      selection = try policy.executionProfile(
        for: tool,
        goal: prompt,
        agentStatus: workspace.status
      )
    } catch {
      errorMessage = error.localizedDescription
      return
    }
    guard case .guarded(let profile) = selection else {
      messages.append(
        ChatMessage(
          role: .system,
          text: "Launch paused because this project is blocked and requires manual confirmation."
        )
      )
      return
    }

    isPerformingAction = true
    errorMessage = nil
    defer { isPerformingAction = false }

    do {
      let agent = try await client.startAgent(
        name: orchestrator ? "orchestrator-\(tool.rawValue)" : tool.rawValue,
        command: profile.argv,
        cwd: projectURL,
        workspaceID: workspace.id,
        environment: ["PATH": AgentEnvironment.safePATH()]
      )
      selectedAgentID = agent.id
      selectedWorkspaceID = agent.workspaceID
      messages.append(
        ChatMessage(
          role: .system,
          text: "Started \(orchestrator ? "orchestrator" : tool.displayName) in \(workspace.label)."
        )
      )
      await refresh()
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
