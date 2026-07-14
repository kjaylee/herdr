import Foundation
import Testing
@testable import HerdrStudio

@Suite("Runtime behavior")
struct RuntimeBehaviorTests {
    @MainActor
    @Test("Restores a workspace cwd from snapshot panes without an agent")
    func restoresAgentlessWorkspace() async throws {
        let executor = ProcessExecutor { _, arguments in
            switch arguments {
            case ["status", "--json"]:
                Data(Self.statusJSON.utf8)
            case ["api", "snapshot"]:
                Data(Self.snapshotJSON.utf8)
            case ["agent", "list"]:
                Data(Self.emptyAgentListJSON.utf8)
            default:
                throw TestFailure.unexpectedArguments(arguments)
            }
        }
        let client = HerdrCLIClient(
            executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
            executor: executor
        )
        let store = StudioStore(client: client)

        await store.refresh()
        store.goalDraft = "Start after relaunch"

        #expect(store.selectedWorkspaceID == "workspace_1")
        #expect(store.selectedProjectURL?.path == "/projects/restored")
        #expect(store.agents.isEmpty)
        #expect(store.canLaunchAgent)
    }

    @MainActor
    @Test("A refresh requested during an in-flight refresh runs afterward")
    func coalescesRefresh() async throws {
        let gate = RefreshGate()
        let executor = ProcessExecutor { _, arguments in
            if arguments == ["status", "--json"] {
                await gate.beginStatusCall()
                return Data(Self.statusJSON.utf8)
            }
            if arguments == ["api", "snapshot"] {
                return Data(Self.snapshotJSON.utf8)
            }
            if arguments == ["agent", "list"] {
                return Data(Self.emptyAgentListJSON.utf8)
            }
            throw TestFailure.unexpectedArguments(arguments)
        }
        let store = StudioStore(
            client: HerdrCLIClient(
                executableURL: URL(fileURLWithPath: "/test/bin/herdr"),
                executor: executor
            )
        )

        let firstRefresh = Task { await store.refresh() }
        await gate.waitForFirstCall()
        await store.refresh()
        await gate.releaseFirstCall()
        await firstRefresh.value

        #expect(await gate.statusCallCount == 2)
    }

    @Test("Cancelling a process task terminates the child promptly")
    func processCancellation() async throws {
        let executor = ProcessExecutor()
        let task = Task {
            try await executor.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"]
            )
        }
        try await ContinuousClock().sleep(for: .milliseconds(100))
        let start = ContinuousClock().now
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected process cancellation")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }

        #expect(start.duration(to: .now) < .seconds(2))
    }

    private static let statusJSON =
        #"{"client":{"version":"0.9.0","channel":"preview","protocol":19,"binary":"/test/bin/herdr","session":null},"server":{"status":"running","running":true,"version":"0.9.0","protocol":19,"compatible":true,"socket":"/tmp/herdr.sock","session":null,"restart_needed":false},"update":{"restart_needed":false}}"#

    private static let snapshotJSON =
        #"{"id":"cli:api:snapshot","result":{"type":"session_snapshot","snapshot":{"version":"0.9.0","protocol":19,"focused_workspace_id":"workspace_1","focused_tab_id":"tab_1","focused_pane_id":"pane_1","workspaces":[{"workspace_id":"workspace_1","number":1,"label":"Restored","focused":true,"pane_count":1,"tab_count":1,"active_tab_id":"tab_1","agent_status":"idle"}],"tabs":[],"panes":[{"pane_id":"pane_1","terminal_id":"terminal_1","workspace_id":"workspace_1","tab_id":"tab_1","focused":true,"cwd":"/projects/restored","agent_status":"idle","revision":1}],"layouts":[],"agents":[]}}}"#

    private static let emptyAgentListJSON =
        #"{"id":"cli:agent:list","result":{"type":"agent_list","agents":[]}}"#
}

private enum TestFailure: Error {
    case unexpectedArguments([String])
}

private actor RefreshGate {
    private(set) var statusCallCount = 0
    private var firstCallContinuation: CheckedContinuation<Void, Never>?

    func beginStatusCall() async {
        statusCallCount += 1
        guard statusCallCount == 1 else { return }
        await withCheckedContinuation { continuation in
            firstCallContinuation = continuation
        }
    }

    func waitForFirstCall() async {
        while statusCallCount == 0 {
            await Task.yield()
        }
    }

    func releaseFirstCall() {
        firstCallContinuation?.resume()
        firstCallContinuation = nil
    }
}
