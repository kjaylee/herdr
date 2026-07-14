import Foundation
import Testing
@testable import HerdrStudio

@Suite("Guarded agent execution")
struct ExecutionSafetyTests {
    private let root = URL(fileURLWithPath: "/tmp/herdr-project", isDirectory: true)

    @Test("Codex uses the guarded workspace-write argv profile")
    func codexProfile() throws {
        let policy = ApprovalPolicy(projectRoot: root)
        let locator = ExecutableLocator(
            environment: ["PATH": "/custom/bin"],
            homeDirectory: URL(fileURLWithPath: "/home/test", isDirectory: true),
            isExecutable: { $0 == "/custom/bin/codex" }
        )
        let selection = try policy.executionProfile(
            for: .codex,
            goal: "Implement the goal",
            agentStatus: .idle,
            locator: locator
        )
        guard case let .guarded(profile) = selection else {
            Issue.record("Expected a guarded Codex profile")
            return
        }

        #expect(profile.argv == [
            "/custom/bin/codex",
            "-s", "workspace-write",
            "-a", "on-request",
            "Implement the goal",
        ])
        #expect(!profile.argv.contains("danger-full-access"))
        #expect(!profile.argv.contains("bypassPermissions"))
    }

    @Test("Claude uses auto permission mode without bypass flags")
    func claudeProfile() throws {
        let policy = ApprovalPolicy(projectRoot: root)
        let locator = ExecutableLocator(
            environment: ["PATH": ""],
            homeDirectory: URL(fileURLWithPath: "/home/test", isDirectory: true),
            isExecutable: { $0 == "/home/test/.local/bin/claude" }
        )
        let selection = try policy.executionProfile(
            for: .claude,
            goal: "Verify the goal",
            agentStatus: nil,
            locator: locator
        )
        guard case let .guarded(profile) = selection else {
            Issue.record("Expected a guarded Claude profile")
            return
        }

        #expect(profile.argv == [
            "/home/test/.local/bin/claude",
            "--permission-mode", "auto",
            "Verify the goal",
        ])
        #expect(!profile.argv.contains("danger-full-access"))
        #expect(!profile.argv.contains("bypassPermissions"))
    }

    @Test("Orchestrator prompt requires role decomposition and evidence")
    func orchestratorPrompt() {
        let prompt = OrchestratorPrompt.make(goal: "Ship the macOS MVP")

        #expect(prompt.contains("Ship the macOS MVP"))
        #expect(prompt.localizedCaseInsensitiveContains("planner"))
        #expect(prompt.localizedCaseInsensitiveContains("executor"))
        #expect(prompt.localizedCaseInsensitiveContains("verifier"))
        #expect(prompt.localizedCaseInsensitiveContains("verification evidence"))
    }

    @Test("Interrupt and submission use literal Herdr argv")
    func controlArguments() {
        #expect(
            HerdrCLIArguments.paneSendKeys(paneID: "pane_7", keys: ["ctrl+c"])
                == ["pane", "send-keys", "pane_7", "ctrl+c"]
        )
        #expect(
            HerdrCLIArguments.agentSubmission(
                target: "terminal_7",
                paneID: "pane_7",
                text: "Continue."
            ) == [
                ["agent", "send", "terminal_7", "Continue."],
                ["pane", "send-keys", "pane_7", "Enter"],
            ]
        )
    }

    @Test("Agent PATH includes required tool and system directories without duplicates")
    func safeAgentPATH() {
        let path = AgentEnvironment.safePATH(
            environment: ["PATH": "/custom/bin:/usr/bin:/custom/bin"],
            homeDirectory: URL(fileURLWithPath: "/home/test", isDirectory: true)
        )

        #expect(path.split(separator: ":").map(String.init) == [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/home/test/.local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
            "/custom/bin",
        ])
    }
}

@Suite("Secret output masking")
struct SecretMaskerTests {
    @Test("Masks common credentials while preserving surrounding output")
    func masksCredentials() {
        let output = """
        starting build
        OPENAI_API_KEY=sk-example123456
        Authorization: Bearer bearer-token-123
        password: hunter2
        completed build
        """

        let masked = SecretMasker.mask(output)

        #expect(masked.contains("starting build"))
        #expect(masked.contains("completed build"))
        #expect(!masked.contains("sk-example123456"))
        #expect(!masked.contains("bearer-token-123"))
        #expect(!masked.contains("hunter2"))
        #expect(masked.contains("[REDACTED]"))
    }
}
