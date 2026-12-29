import Foundation

public enum PowerIntentSourceProviderError: Error, Sendable, Hashable, Codable, LocalizedError {
    case invalidPath(String)
    case readFailed(path: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let path): return "Power intent path is outside the configured project root: \(path)"
        case .readFailed(let path, let message): return "Could not read power intent source \(path): \(message)"
        }
    }
    /// The correction of the supplied artifact reference that this error names.
    public var inputCorrection: String {
        switch self {
        case .invalidPath: return "correct_project_relative_path"
        case .readFailed: return "provide_readable_input_artifact"
        }
    }
}
