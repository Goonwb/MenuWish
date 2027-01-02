/// Shared counter on disk. Older files may also contain per-day counts, which are ignored.
struct FinderUsage: Codable {
    var copyPathCount = 0

    mutating func recordCopy() {
        copyPathCount = max(0, copyPathCount) + 1
    }
}
