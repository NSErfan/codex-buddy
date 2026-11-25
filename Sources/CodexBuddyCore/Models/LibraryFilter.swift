public enum LibraryFilter: Hashable, Sendable {
    case all
    case recent
    case archived
    case tag(String)
    case collection(String)
}
