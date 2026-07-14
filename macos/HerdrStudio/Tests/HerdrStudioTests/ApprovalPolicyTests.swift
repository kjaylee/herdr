import Foundation
import Testing
@testable import HerdrStudio

@Suite("Approval policy")
struct ApprovalPolicyTests {
    private let root = URL(fileURLWithPath: "/tmp/herdr-project", isDirectory: true)

    @Test("Only safe project-local work is automatic")
    func safeOperations() {
        let policy = ApprovalPolicy(projectRoot: root)

        #expect(policy.decision(for: .read) == .automatic)
        #expect(policy.decision(for: .search) == .automatic)
        #expect(policy.decision(for: .edit(path: "Sources/App.swift")) == .automatic)
        #expect(policy.decision(for: .runTests) == .automatic)
    }

    @Test("Sensitive or destructive work requires confirmation")
    func sensitiveOperations() {
        let policy = ApprovalPolicy(projectRoot: root)
        let actions: [ProposedAction] = [
            .edit(path: "../outside.txt"),
            .edit(path: "/tmp/herdr-project-copy/file.txt"),
            .delete(path: "Sources/App.swift"),
            .writeOutsideProject(path: "/tmp/report.txt"),
            .gitPush,
            .deploy,
            .sendExternalMessage,
            .accessSecret,
            .elevatePrivileges,
            .unknown,
        ]

        for action in actions {
            #expect(policy.decision(for: action) == .requiresConfirmation)
        }
    }

    @Test("A blocked agent never gets an automatic decision")
    func blockedRequiresConfirmation() throws {
        let policy = ApprovalPolicy(projectRoot: root)

        #expect(
            policy.decision(for: .read, agentStatus: .blocked) == .requiresConfirmation
        )
        #expect(
            policy.decision(
                for: .edit(path: "Sources/App.swift"),
                agentStatus: .blocked
            ) == .requiresConfirmation
        )

        #expect(
            try policy.executionProfile(
                for: .codex,
                goal: "Finish the feature",
                agentStatus: .blocked
            ) == .requiresConfirmation
        )
    }
}
