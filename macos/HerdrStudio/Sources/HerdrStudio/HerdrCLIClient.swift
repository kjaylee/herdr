import Dispatch
import Foundation

enum HerdrCLIError: Error, LocalizedError, Sendable {
  case commandFailed(exitCode: Int32, message: String)
  case invalidResponse
  case api(code: String, message: String)
  case missingAgentCommand
  case invalidTerminalInput

  var errorDescription: String? {
    switch self {
    case .commandFailed(let exitCode, let message):
      return "herdr exited with status \(exitCode): \(message)"
    case .invalidResponse:
      return "herdr returned an invalid JSON response"
    case .api(let code, let message):
      return "\(code): \(message)"
    case .missingAgentCommand:
      return "An agent command is required"
    case .invalidTerminalInput:
      return "Terminal input must be valid UTF-8 and cannot contain NUL bytes"
    }
  }
}

struct ProcessExecutor: Sendable {
  typealias Operation = @Sendable (URL, [String]) async throws -> Data

  private let operation: Operation

  init(operation: @escaping Operation = Self.execute) {
    self.operation = operation
  }

  func run(executableURL: URL, arguments: [String]) async throws -> Data {
    try await operation(executableURL, arguments)
  }

  private static func execute(
    executableURL: URL,
    arguments: [String]
  ) async throws -> Data {
    let cancellation = ProcessCancellation()
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            guard !cancellation.isCancelled else {
              throw CancellationError()
            }

            let process = Process()
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            try process.run()
            cancellation.register(process)

            let capture = ProcessOutputCapture()
            let readers = DispatchGroup()
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
              capture.setOutput(
                outputPipe.fileHandleForReading.readDataToEndOfFile()
              )
              readers.leave()
            }
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
              capture.setError(
                errorPipe.fileHandleForReading.readDataToEndOfFile()
              )
              readers.leave()
            }

            process.waitUntilExit()
            readers.wait()
            cancellation.clear(process)
            guard !cancellation.isCancelled else {
              throw CancellationError()
            }

            let (output, error) = capture.snapshot()
            guard process.terminationStatus == 0 else {
              let message = SecretMasker.mask(
                String(decoding: error, as: UTF8.self)
                  .trimmingCharacters(in: .whitespacesAndNewlines)
              )
              throw HerdrCLIError.commandFailed(
                exitCode: process.terminationStatus,
                message: message
              )
            }
            continuation.resume(returning: output)
          } catch {
            let reportedError: any Error =
              cancellation.isCancelled
              ? CancellationError()
              : error
            continuation.resume(throwing: reportedError)
          }
        }
      }
    } onCancel: {
      cancellation.cancel()
    }
  }
}

private final class ProcessCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var process: Process?
  private var cancelled = false

  var isCancelled: Bool {
    lock.withLock { cancelled }
  }

  func register(_ process: Process) {
    let shouldTerminate = lock.withLock {
      self.process = process
      return cancelled
    }
    if shouldTerminate, process.isRunning {
      process.terminate()
    }
  }

  func clear(_ process: Process) {
    lock.withLock {
      if self.process === process {
        self.process = nil
      }
    }
  }

  func cancel() {
    let runningProcess = lock.withLock {
      cancelled = true
      return process
    }
    if let runningProcess, runningProcess.isRunning {
      runningProcess.terminate()
    }
  }
}

private final class ProcessOutputCapture: @unchecked Sendable {
  private let lock = NSLock()
  private var output = Data()
  private var error = Data()

  func setOutput(_ data: Data) {
    lock.withLock { output = data }
  }

  func setError(_ data: Data) {
    lock.withLock { error = data }
  }

  func snapshot() -> (Data, Data) {
    lock.withLock { (output, error) }
  }
}

enum HerdrCLIArguments {
  static func paneSendKeys(paneID: String, keys: [String]) -> [String] {
    ["pane", "send-keys", paneID] + keys
  }

  static func paneReadVisibleANSI(paneID: String) -> [String] {
    ["pane", "read", paneID, "--source", "visible", "--format", "ansi"]
  }

  static func paneSendText(paneID: String, text: String) -> [String] {
    ["pane", "send-text", paneID, text]
  }

  static func agentSend(target: String, text: String) -> [String] {
    ["agent", "send", target, text]
  }

  static func agentSubmission(
    target: String,
    paneID: String,
    text: String
  ) -> [[String]] {
    [
      agentSend(target: target, text: text),
      paneSendKeys(paneID: paneID, keys: ["Enter"]),
    ]
  }
}

struct HerdrCLIClient: Sendable {
  private let executableURL: URL?
  private let locator: ExecutableLocator
  private let executor: ProcessExecutor
  private let decoder = JSONDecoder()

  init(
    executableURL: URL? = nil,
    locator: ExecutableLocator = ExecutableLocator(),
    executor: ProcessExecutor = ProcessExecutor()
  ) {
    self.executableURL = executableURL
    self.locator = locator
    self.executor = executor
  }

  func status() async throws -> HerdrStatus {
    try await decode(HerdrStatus.self, arguments: ["status", "--json"])
  }

  func snapshot() async throws -> SessionSnapshot {
    let response = try await decode(
      HerdrResponse<SnapshotResult>.self,
      arguments: ["api", "snapshot"]
    )
    return try unwrap(response).snapshot
  }

  func createWorkspace(
    cwd: URL,
    label: String? = nil,
    focus: Bool = true
  ) async throws -> WorkspaceInfo {
    var arguments = ["workspace", "create", "--cwd", cwd.path]
    if let label, !label.isEmpty {
      arguments += ["--label", label]
    }
    arguments.append(focus ? "--focus" : "--no-focus")
    let response = try await decode(
      HerdrResponse<WorkspaceCreatedResult>.self,
      arguments: arguments
    )
    return try unwrap(response).workspace
  }

  func startAgent(
    name: String,
    command: [String],
    cwd: URL? = nil,
    workspaceID: String? = nil,
    environment: [String: String] = [:],
    focus: Bool = true
  ) async throws -> AgentInfo {
    guard !command.isEmpty else { throw HerdrCLIError.missingAgentCommand }
    var arguments = ["agent", "start", name]
    if let cwd {
      arguments += ["--cwd", cwd.path]
    }
    if let workspaceID {
      arguments += ["--workspace", workspaceID]
    }
    for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
      arguments += ["--env", "\(key)=\(value)"]
    }
    arguments.append(focus ? "--focus" : "--no-focus")
    arguments.append("--")
    arguments.append(contentsOf: command)
    let response = try await decode(
      HerdrResponse<AgentStartedResult>.self,
      arguments: arguments
    )
    return try unwrap(response).agent
  }

  func listAgents() async throws -> [AgentInfo] {
    let response = try await decode(
      HerdrResponse<AgentListResult>.self,
      arguments: ["agent", "list"]
    )
    return try unwrap(response).agents
  }

  func readAgent(target: String, lines: Int = 120) async throws -> TerminalRead {
    let safeLines = min(max(lines, 1), 1_000)
    return try await readTerminal(
      arguments: [
        "agent", "read", target,
        "--source", "recent",
        "--lines", String(safeLines),
        "--format", "text",
      ]
    )
  }

  func readPaneVisibleANSI(paneID: String) async throws -> TerminalRead {
    try await readTerminal(
      arguments: HerdrCLIArguments.paneReadVisibleANSI(paneID: paneID)
    )
  }

  func sendPaneInput(paneID: String, data: Data) async throws {
    guard !data.isEmpty else { return }
    guard !data.contains(0), String(data: data, encoding: .utf8) != nil else {
      throw HerdrCLIError.invalidTerminalInput
    }
    let text = String(decoding: data, as: UTF8.self)
    let response = try await decode(
      HerdrResponse<OKResult>.self,
      arguments: HerdrCLIArguments.paneSendText(paneID: paneID, text: text)
    )
    _ = try unwrap(response)
  }

  private func readTerminal(arguments: [String]) async throws -> TerminalRead {
    let response = try await decode(
      HerdrResponse<AgentReadResult>.self,
      arguments: arguments
    )
    let read = try unwrap(response).read
    return TerminalRead(
      paneID: read.paneID,
      workspaceID: read.workspaceID,
      tabID: read.tabID,
      source: read.source,
      format: read.format,
      text: SecretMasker.mask(read.text),
      revision: read.revision,
      truncated: read.truncated
    )
  }

  func submitAgent(target: String, paneID: String, text: String) async throws {
    for arguments in HerdrCLIArguments.agentSubmission(
      target: target,
      paneID: paneID,
      text: text
    ) {
      let response = try await decode(
        HerdrResponse<OKResult>.self,
        arguments: arguments
      )
      _ = try unwrap(response)
    }
  }

  func sendKeys(paneID: String, keys: [String]) async throws {
    let response = try await decode(
      HerdrResponse<OKResult>.self,
      arguments: HerdrCLIArguments.paneSendKeys(paneID: paneID, keys: keys)
    )
    _ = try unwrap(response)
  }

  private func decode<Value: Decodable>(
    _ type: Value.Type,
    arguments: [String]
  ) async throws -> Value {
    let resolvedExecutableURL = try executableURL ?? locator.locate("herdr")
    let data = try await executor.run(
      executableURL: resolvedExecutableURL,
      arguments: arguments
    )
    do {
      return try decoder.decode(type, from: data)
    } catch {
      throw HerdrCLIError.invalidResponse
    }
  }

  private func unwrap<Value>(_ response: HerdrResponse<Value>) throws -> Value {
    if let error = response.error {
      throw HerdrCLIError.api(
        code: error.code,
        message: SecretMasker.mask(error.message)
      )
    }
    guard let result = response.result else {
      throw HerdrCLIError.invalidResponse
    }
    return result
  }
}
