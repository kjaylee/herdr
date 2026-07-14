import Foundation
import Testing

@testable import HerdrStudio

@Suite("Interactive terminal bridge")
struct InteractiveTerminalTests {
  @Test("Reads the visible pane as ANSI without stripping escape sequences")
  func readsVisibleANSI() async throws {
    let recorder = TerminalCallRecorder()
    let executor = ProcessExecutor { _, arguments in
      await recorder.record(arguments)
      return Data(Self.ansiReadJSON.utf8)
    }
    let client = HerdrCLIClient(
      executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
      executor: executor
    )

    let read = try await client.readPaneVisibleANSI(paneID: "pane_7")

    #expect(
      await recorder.calls == [
        [
          "pane", "read", "pane_7", "--source", "visible", "--format", "ansi",
        ]
      ])
    #expect(read.paneID == "pane_7")
    #expect(read.format == "ansi")
    #expect(read.text.contains("\u{001B}[31mred\u{001B}[0m"))
    #expect(read.text.contains("OPENAI_API_KEY=[REDACTED]"))
    #expect(!read.text.contains("sk-example123456"))
  }

  @Test("Forwards UTF-8 terminal bytes to the exact pane")
  func sendsInputToExactPane() async throws {
    let recorder = TerminalCallRecorder()
    let executor = ProcessExecutor { _, arguments in
      await recorder.record(arguments)
      return Data(Self.okJSON.utf8)
    }
    let client = HerdrCLIClient(
      executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
      executor: executor
    )

    try await client.sendPaneInput(
      paneID: "pane_7",
      data: Data("printf 'hello'\r".utf8)
    )

    #expect(
      await recorder.calls == [
        [
          "pane", "send-text", "pane_7", "printf 'hello'\r",
        ]
      ])
  }

  @Test("Rejects NUL and invalid UTF-8 before spawning Herdr")
  func rejectsInvalidInput() async {
    let recorder = TerminalCallRecorder()
    let client = HerdrCLIClient(
      executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
      executor: ProcessExecutor { _, arguments in
        await recorder.record(arguments)
        return Data(Self.okJSON.utf8)
      }
    )

    for input in [Data([0]), Data([0xC3, 0x28])] {
      do {
        try await client.sendPaneInput(paneID: "pane_7", data: input)
        Issue.record("Expected invalid terminal input to be rejected")
      } catch HerdrCLIError.invalidTerminalInput {
        // Expected.
      } catch {
        Issue.record("Unexpected error: \(error)")
      }
    }

    #expect(await recorder.calls.isEmpty)
  }

  @MainActor
  @Test("Input follows the current selection and rejects a stale pane")
  func inputUsesSelectedPane() async throws {
    let recorder = TerminalCallRecorder()
    let store = StudioStore(
      client: HerdrCLIClient(
        executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
        executor: ProcessExecutor { _, arguments in
          await recorder.record(arguments)
          return try Self.response(for: arguments)
        }
      )
    )
    await store.refresh()

    await store.sendTerminalInput(Data("wrong".utf8), toPaneID: "pane_2")
    #expect(store.errorMessage?.contains("selection changed") == true)

    let secondAgent = try #require(store.agents.first { $0.paneID == "pane_2" })
    store.selectAgent(secondAgent)
    await store.sendTerminalInput(Data("right".utf8), toPaneID: "pane_2")

    let inputCalls = await recorder.calls.filter { $0.prefix(2) == ["pane", "send-text"] }
    #expect(inputCalls == [["pane", "send-text", "pane_2", "right"]])
  }

  @MainActor
  @Test("A stale pane read cannot replace the newly selected pane")
  func rejectsStaleReadAfterPaneSwitch() async throws {
    let recorder = TerminalCallRecorder()
    let gate = TerminalReadGate()
    let store = StudioStore(
      client: HerdrCLIClient(
        executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
        executor: ProcessExecutor { _, arguments in
          await recorder.record(arguments)
          if arguments == HerdrCLIArguments.paneReadVisibleANSI(paneID: "pane_1") {
            await gate.blockFirstRead()
            return Data(Self.paneOneReadJSON.utf8)
          }
          return try Self.response(for: arguments)
        }
      )
    )
    await store.refresh()

    let oldPoll = Task {
      await store.pollTerminal(paneID: "pane_1", interval: .seconds(30))
    }
    await gate.waitUntilBlocked()

    let secondAgent = try #require(store.agents.first { $0.paneID == "pane_2" })
    store.selectAgent(secondAgent)
    let currentPoll = Task {
      await store.pollTerminal(paneID: "pane_2", interval: .seconds(30))
    }

    for _ in 0..<100 where store.terminalSnapshot?.paneID != "pane_2" {
      try await ContinuousClock().sleep(for: .milliseconds(5))
    }
    #expect(store.terminalSnapshot?.paneID == "pane_2")

    await gate.releaseFirstRead()
    try await ContinuousClock().sleep(for: .milliseconds(20))
    #expect(store.terminalSnapshot?.paneID == "pane_2")

    oldPoll.cancel()
    currentPoll.cancel()
  }

  private static func response(for arguments: [String]) throws -> Data {
    switch arguments {
    case ["status", "--json"]:
      Data(statusJSON.utf8)
    case ["api", "snapshot"]:
      Data(snapshotJSON.utf8)
    case ["agent", "list"]:
      Data(agentListJSON.utf8)
    case HerdrCLIArguments.paneReadVisibleANSI(paneID: "pane_2"):
      Data(paneTwoReadJSON.utf8)
    case ["pane", "send-text", "pane_2", "right"]:
      Data(okJSON.utf8)
    default:
      throw TerminalTestFailure.unexpectedArguments(arguments)
    }
  }

  private static let statusJSON =
    #"{"client":{"version":"0.9.0","channel":"preview","protocol":19,"binary":"/test/bin/herdr","session":null},"server":{"status":"running","running":true,"version":"0.9.0","protocol":19,"compatible":true,"socket":"/tmp/herdr.sock","session":null,"restart_needed":false},"update":{"restart_needed":false}}"#

  private static let snapshotJSON =
    #"{"id":"cli:api:snapshot","result":{"type":"session_snapshot","snapshot":{"version":"0.9.0","protocol":19,"focused_workspace_id":"workspace_1","focused_tab_id":"tab_1","focused_pane_id":"pane_1","workspaces":[{"workspace_id":"workspace_1","number":1,"label":"Terminal Test","focused":true,"pane_count":2,"tab_count":1,"active_tab_id":"tab_1","agent_status":"working"}],"tabs":[],"panes":[{"pane_id":"pane_1","terminal_id":"terminal_1","workspace_id":"workspace_1","tab_id":"tab_1","focused":true,"cwd":"/projects/test","agent_status":"working","revision":1},{"pane_id":"pane_2","terminal_id":"terminal_2","workspace_id":"workspace_1","tab_id":"tab_1","focused":false,"cwd":"/projects/test","agent_status":"idle","revision":2}],"layouts":[],"agents":[{"terminal_id":"terminal_1","name":"one","agent":"codex","agent_status":"working","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_1","focused":true,"revision":1},{"terminal_id":"terminal_2","name":"two","agent":"codex","agent_status":"idle","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_2","focused":false,"revision":2}]}}}"#

  private static let agentListJSON =
    #"{"id":"cli:agent:list","result":{"type":"agent_list","agents":[{"terminal_id":"terminal_1","name":"one","agent":"codex","agent_status":"working","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_1","focused":true,"revision":1},{"terminal_id":"terminal_2","name":"two","agent":"codex","agent_status":"idle","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_2","focused":false,"revision":2}]}}"#

  private static let ansiReadJSON =
    #"{"id":"cli:pane:read","result":{"type":"pane_read","read":{"pane_id":"pane_7","workspace_id":"workspace_1","tab_id":"tab_1","source":"visible","format":"ansi","text":"\u001b[31mred\u001b[0m\nOPENAI_API_KEY=sk-example123456\n","revision":7,"truncated":false}}}"#

  private static let paneOneReadJSON =
    #"{"id":"cli:pane:read","result":{"type":"pane_read","read":{"pane_id":"pane_1","workspace_id":"workspace_1","tab_id":"tab_1","source":"visible","format":"ansi","text":"old","revision":1,"truncated":false}}}"#

  private static let paneTwoReadJSON =
    #"{"id":"cli:pane:read","result":{"type":"pane_read","read":{"pane_id":"pane_2","workspace_id":"workspace_1","tab_id":"tab_1","source":"visible","format":"ansi","text":"current","revision":2,"truncated":false}}}"#

  private static let okJSON =
    #"{"id":"cli:pane:send-text","result":{"type":"ok"}}"#
}

private actor TerminalCallRecorder {
  private(set) var calls: [[String]] = []

  func record(_ arguments: [String]) {
    calls.append(arguments)
  }
}

private actor TerminalReadGate {
  private var didBlock = false
  private var isBlocked = false
  private var continuation: CheckedContinuation<Void, Never>?

  func blockFirstRead() async {
    guard !didBlock else { return }
    didBlock = true
    isBlocked = true
    await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func waitUntilBlocked() async {
    while !isBlocked {
      await Task.yield()
    }
  }

  func releaseFirstRead() {
    continuation?.resume()
    continuation = nil
  }
}

private enum TerminalTestFailure: Error {
  case unexpectedArguments([String])
}
