import Foundation
import Testing
@testable import HerdrStudio

@Suite("Executable locator")
struct ExecutableLocatorTests {
    @Test("Searches PATH before standard package-manager and user locations")
    func searchOrder() throws {
        let executablePaths: Set<String> = [
            "/path/two/herdr",
            "/opt/homebrew/bin/herdr",
            "/home/test/.local/bin/claude",
        ]
        let locator = ExecutableLocator(
            environment: ["PATH": "/path/one:/path/two"],
            homeDirectory: URL(fileURLWithPath: "/home/test", isDirectory: true),
            isExecutable: { executablePaths.contains($0) }
        )

        #expect(try locator.locate("herdr").path == "/path/two/herdr")
        #expect(try locator.locate("claude").path == "/home/test/.local/bin/claude")
    }

    @Test("Reports the missing executable and every searched location")
    func missingExecutable() {
        let locator = ExecutableLocator(
            environment: ["PATH": "/path/one"],
            homeDirectory: URL(fileURLWithPath: "/home/test", isDirectory: true),
            isExecutable: { _ in false }
        )

        do {
            _ = try locator.locate("codex")
            Issue.record("Expected a missing executable error")
        } catch {
            let message = error.localizedDescription
            #expect(message.contains("codex"))
            #expect(message.contains("/path/one/codex"))
            #expect(message.contains("/opt/homebrew/bin/codex"))
            #expect(message.contains("/usr/local/bin/codex"))
            #expect(message.contains("/home/test/.local/bin/codex"))
        }
    }
}
