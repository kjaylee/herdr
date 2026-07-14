import AppKit
import SwiftUI

struct StudioView: View {
  @ObservedObject var store: StudioStore
  @State private var terminalAgentID: String?
  @State private var conversationAgentID: String?
  @State private var terminalFontChoice: TerminalFontChoice = .systemMono
  @State private var terminalFontSize: CGFloat = 13
  @State private var terminalTheme: TerminalThemeChoice = .system

  var body: some View {
    NavigationSplitView {
      sidebar
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
    } detail: {
      mainContent
    }
    .frame(minWidth: 900, minHeight: 620)
    .task { await store.refreshContinuously() }
    .toolbar {
      Button(action: chooseProjectFolder) {
        Label("Add Project", systemImage: "folder.badge.plus")
      }
      .disabled(store.isPerformingAction)
    }
  }

  private var sidebar: some View {
    List {
      ForEach(store.workspaces) { workspace in
        Section {
          Button {
            selectWorkspace(workspace)
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "folder")
              Text(workspace.label)
                .lineLimit(1)
              Spacer()
              StatusBadge(status: workspace.status)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .listRowBackground(
            store.selectedWorkspaceID == workspace.id && terminalAgentID == nil
              ? Color.accentColor.opacity(0.15)
              : Color.clear
          )

          ForEach(agents(in: workspace)) { agent in
            Button {
              selectAgent(agent)
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "terminal")
                Text(agent.displayName)
                  .lineLimit(1)
                Spacer()
                StatusBadge(status: agent.status)
              }
              .contentShape(Rectangle())
              .padding(.leading, 18)
            }
            .buttonStyle(.plain)
            .listRowBackground(
              terminalAgentID == agent.id
                ? Color.accentColor.opacity(0.15)
                : Color.clear
            )
          }
        }
      }
    }
    .listStyle(.sidebar)
    .navigationTitle("Herdr Studio")
  }

  private var mainContent: some View {
    VStack(spacing: 0) {
      if let message = store.manualConfirmationMessage {
        ManualConfirmationBanner(message: message)
      }
      if let agent = terminalAgent {
        terminalPane(agent: agent)
      } else {
        chatPane
      }
    }
    .overlay(alignment: .top) {
      if let errorMessage = store.errorMessage {
        Text(errorMessage)
          .font(.callout)
          .foregroundStyle(.white)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(.red, in: Capsule())
          .padding(10)
      }
    }
  }

  private var chatPane: some View {
    VStack(spacing: 0) {
      if let agent = conversationAgent {
        HStack(spacing: 10) {
          StatusBadge(status: agent.status)
          Text(agent.displayName)
            .font(.headline)
          Spacer()
          Button("Interrupt") {
            Task { await store.interruptSelectedAgent() }
          }
          .disabled(store.isPerformingAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)

        Divider()
      }

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          ForEach(store.messages) { message in
            ChatBubble(message: message)
          }
        }
        .padding(14)
      }

      Divider()

      composer
    }
  }

  private var composer: some View {
    HStack(alignment: .bottom, spacing: 10) {
      TextField(composerPlaceholder, text: composerText, axis: .vertical)
        .textFieldStyle(.roundedBorder)
        .lineLimit(1...5)
        .onSubmit { Task { await submitComposer() } }

      if conversationAgentID == nil {
        Picker("Provider", selection: $store.orchestratorTool) {
          ForEach(AgentTool.allCases) { tool in
            Text(tool.displayName).tag(tool)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
      }

      Button(conversationAgentID == nil ? "Start" : "Send") {
        Task { await submitComposer() }
      }
      .keyboardShortcut(.return, modifiers: .command)
      .buttonStyle(.borderedProminent)
      .disabled(composerActionDisabled)
    }
    .padding(12)
  }

  private func terminalPane(agent: AgentInfo) -> some View {
    VStack(spacing: 0) {
      HStack {
        Button {
          terminalAgentID = nil
        } label: {
          Label("Back to Chat", systemImage: "chevron.left")
        }
        .buttonStyle(.borderless)

        Text(agent.displayName)
          .font(.headline)
        StatusBadge(status: agent.status)
        Spacer()
        terminalAppearanceMenu
        Button("Interrupt") {
          Task { await store.interruptSelectedAgent() }
        }
        .disabled(store.isPerformingAction)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)

      Divider()

      InteractiveTerminalView(
        paneID: agent.paneID,
        snapshot: store.terminalSnapshot,
        fontChoice: terminalFontChoice,
        fontSize: terminalFontSize,
        theme: terminalTheme
      ) { paneID, data in
        Task { await store.sendTerminalInput(data, toPaneID: paneID) }
      }
      .task(id: agent.paneID) {
        await store.pollTerminal(paneID: agent.paneID)
      }
    }
  }

  private var terminalAppearanceMenu: some View {
    Menu {
      Picker("Font", selection: $terminalFontChoice) {
        ForEach(TerminalFontChoice.allCases) { choice in
          Text(choice.rawValue).tag(choice)
        }
      }

      Picker("Size", selection: $terminalFontSize) {
        ForEach([11, 13, 15, 17], id: \.self) { size in
          Text("\(size) pt").tag(CGFloat(size))
        }
      }

      Picker("Theme", selection: $terminalTheme) {
        ForEach(TerminalThemeChoice.allCases) { theme in
          Text(theme.rawValue).tag(theme)
        }
      }
    } label: {
      Label("Terminal Appearance", systemImage: "textformat")
    }
    .labelStyle(.iconOnly)
    .menuStyle(.borderlessButton)
    .help("Terminal appearance")
  }

  private var terminalAgent: AgentInfo? {
    guard let terminalAgentID else { return nil }
    return store.agents.first { $0.id == terminalAgentID }
  }

  private var conversationAgent: AgentInfo? {
    guard let conversationAgentID else { return nil }
    return store.agents.first { $0.id == conversationAgentID }
  }

  private var composerText: Binding<String> {
    conversationAgentID == nil ? $store.goalDraft : $store.draft
  }

  private var composerPlaceholder: String {
    conversationAgentID == nil
      ? "Describe the goal"
      : "Message \(conversationAgent?.displayName ?? "agent")"
  }

  private var composerActionDisabled: Bool {
    if let conversationAgentID {
      return store.selectedAgent?.id != conversationAgentID
        || store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || store.isPerformingAction
    }
    return !store.canLaunchAgent
  }

  private func agents(in workspace: WorkspaceInfo) -> [AgentInfo] {
    store.agents.filter { $0.workspaceID == workspace.id }
  }

  private func selectWorkspace(_ workspace: WorkspaceInfo) {
    terminalAgentID = nil
    conversationAgentID = nil
    store.selectWorkspace(workspace)
  }

  private func selectAgent(_ agent: AgentInfo) {
    store.selectAgent(agent)
    conversationAgentID = agent.id
    terminalAgentID = agent.id
  }

  @MainActor
  private func submitComposer() async {
    if conversationAgentID != nil {
      await store.sendDraft()
      return
    }

    let previousAgentID = store.selectedAgentID
    await store.startAgent(tool: store.orchestratorTool)
    if let selectedAgentID = store.selectedAgentID,
      selectedAgentID != previousAgentID
    {
      conversationAgentID = selectedAgentID
    }
  }

  @MainActor
  private func chooseProjectFolder() {
    let panel = NSOpenPanel()
    panel.title = "Add a Herdr project"
    panel.prompt = "Add Project"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true

    guard panel.runModal() == .OK, let folder = panel.url else { return }
    Task { await store.addProject(folder: folder) }
  }
}

private struct ManualConfirmationBanner: View {
  let message: String

  var body: some View {
    Label(message, systemImage: "hand.raised.fill")
      .font(.callout.weight(.medium))
      .foregroundStyle(.primary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 9)
      .background(Color.orange.opacity(0.2))
      .accessibilityLabel("Manual confirmation required. \(message)")
  }
}

private struct ChatBubble: View {
  let message: ChatMessage

  var body: some View {
    HStack {
      if message.role == .user { Spacer(minLength: 80) }
      Text(message.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 12))
      if message.role == .system { Spacer(minLength: 80) }
    }
  }

  private var backgroundColor: Color {
    message.role == .user
      ? Color.accentColor.opacity(0.18)
      : Color.secondary.opacity(0.14)
  }
}

private struct StatusBadge: View {
  let status: AgentStatus

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: 8, height: 8)
      .accessibilityLabel("Status: \(status.rawValue)")
  }

  private var color: Color {
    switch status {
    case .idle: .green
    case .working: .blue
    case .blocked: .red
    case .done: .purple
    case .unknown: .gray
    }
  }
}
