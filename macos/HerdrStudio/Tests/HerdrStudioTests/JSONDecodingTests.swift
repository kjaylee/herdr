import Foundation
import Testing
@testable import HerdrStudio

@Suite("Herdr JSON decoding")
struct JSONDecodingTests {
    private let decoder = JSONDecoder()

    @Test("Decodes status --json")
    func status() throws {
        let data = Data(
            #"{"client":{"version":"0.9.0","channel":"preview","protocol":19,"binary":"/opt/homebrew/bin/herdr","session":null},"server":{"status":"running","running":true,"version":"0.9.0","protocol":19,"compatible":true,"socket":"/tmp/herdr.sock","session":null,"restart_needed":false},"update":{"restart_needed":false}}"#.utf8
        )

        let status = try decoder.decode(HerdrStatus.self, from: data)

        #expect(status.server.running)
        #expect(status.server.status == "running")
        #expect(status.client.protocol == 19)
        #expect(status.update.restartNeeded == false)
    }

    @Test("Decodes snapshot resources and unknown future agent states")
    func snapshot() throws {
        let data = Data(
            #"{"id":"cli:api:snapshot","result":{"type":"session_snapshot","snapshot":{"version":"0.9.0","protocol":19,"focused_workspace_id":"workspace_1","focused_tab_id":"tab_1","focused_pane_id":"pane_1","workspaces":[{"workspace_id":"workspace_1","number":1,"label":"Herdr","focused":true,"pane_count":1,"tab_count":1,"active_tab_id":"tab_1","agent_status":"working"}],"tabs":[],"panes":[{"pane_id":"pane_1","terminal_id":"terminal_1","workspace_id":"workspace_1","tab_id":"tab_1","focused":true,"cwd":"/projects/herdr","foreground_cwd":null,"agent_status":"working","revision":7}],"layouts":[],"agents":[{"terminal_id":"terminal_1","name":"builder","agent":"codex","agent_status":"waiting_for_human","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_1","focused":true,"revision":7}]}}}"#.utf8
        )

        let response = try decoder.decode(
            HerdrResponse<SnapshotResult>.self,
            from: data
        )
        let snapshot = try #require(response.result?.snapshot)

        #expect(snapshot.workspaces.first?.label == "Herdr")
        #expect(snapshot.panes.first?.cwd == "/projects/herdr")
        #expect(snapshot.agents.first?.status == .unknown)
        #expect(snapshot.focusedAgent?.id == "terminal_1")
    }

    @Test("Decodes agent list and recent output")
    func agentsAndRead() throws {
        let listData = Data(
            #"{"id":"cli:agent:list","result":{"type":"agent_list","agents":[{"terminal_id":"terminal_1","name":"builder","display_agent":"Codex","agent_status":"blocked","workspace_id":"workspace_1","tab_id":"tab_1","pane_id":"pane_1","focused":false,"revision":4}]}}"#.utf8
        )
        let readData = Data(
            #"{"id":"cli:agent:read","result":{"type":"pane_read","read":{"pane_id":"pane_1","workspace_id":"workspace_1","tab_id":"tab_1","source":"recent","format":"text","text":"latest output\n","revision":4,"truncated":false}}}"#.utf8
        )

        let list = try decoder.decode(HerdrResponse<AgentListResult>.self, from: listData)
        let read = try decoder.decode(HerdrResponse<AgentReadResult>.self, from: readData)

        #expect(list.result?.agents.first?.status == .blocked)
        #expect(read.result?.read.text == "latest output\n")
    }
}
