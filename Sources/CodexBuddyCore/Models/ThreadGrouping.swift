public enum ThreadGrouping: String, CaseIterable, Identifiable, Sendable {
    case none
    case folder
    case project
    case day

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "None"
        case .folder: return "Folder"
        case .project: return "Project"
        case .day: return "Day"
        }
    }
}
