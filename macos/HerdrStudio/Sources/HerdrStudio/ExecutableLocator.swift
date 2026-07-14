import Foundation

enum ExecutableLocatorError: Error, LocalizedError, Sendable {
    case notFound(name: String, searchedPaths: [String])

    var errorDescription: String? {
        switch self {
        case let .notFound(name, searchedPaths):
            return "Could not find executable '\(name)'. Searched: \(searchedPaths.joined(separator: ", ")). Install it or add its directory to PATH."
        }
    }
}

enum AgentEnvironment {
    static func safePATH(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let required = [
            "/opt/homebrew/bin", "/usr/local/bin",
            homeDirectory.appendingPathComponent(".local/bin", isDirectory: true).path,
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
        let inherited = environment["PATH"]?
            .split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init) ?? []
        var seen = Set<String>()
        return (required + inherited)
            .filter { seen.insert($0).inserted }
            .joined(separator: ":")
    }
}

struct ExecutableLocator: Sendable {
    typealias ExecutableCheck = @Sendable (String) -> Bool

    private let environment: [String: String]
    private let homeDirectory: URL
    private let isExecutable: ExecutableCheck

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: @escaping ExecutableCheck = { path in
            FileManager.default.isExecutableFile(atPath: path)
        }
    ) {
        self.environment = environment
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.isExecutable = isExecutable
    }

    func locate(_ name: String) throws -> URL {
        var directories = environment["PATH"]?
            .split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init) ?? []
        directories += [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            homeDirectory.appendingPathComponent(".local/bin", isDirectory: true).path,
        ]

        var searchedPaths: [String] = []
        var seenPaths = Set<String>()
        for directory in directories {
            let path = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(name, isDirectory: false)
                .standardizedFileURL
                .path
            guard seenPaths.insert(path).inserted else { continue }
            searchedPaths.append(path)
            if isExecutable(path) {
                return URL(fileURLWithPath: path, isDirectory: false)
            }
        }

        throw ExecutableLocatorError.notFound(
            name: name,
            searchedPaths: searchedPaths
        )
    }
}
