import Foundation

/// A running program that macOS can't identify, because its file is gone.
public struct UnidentifiedProgram: Identifiable, Equatable, Sendable {
    /// The process identifier.
    public var id: Int32
    public var name: String
    public var launchPath: String?
    public var startedAt: Date?
    /// The app that started it. nil for an app itself, and when no app did.
    public var startedBy: String?

    public init(id: Int32, name: String, launchPath: String? = nil, startedAt: Date? = nil, startedBy: String? = nil) {
        self.id = id
        self.name = name
        self.launchPath = launchPath
        self.startedAt = startedAt
        self.startedBy = startedBy
    }
}
