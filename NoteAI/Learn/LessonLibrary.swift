import Foundation

/// Parents always precede their children. A branch remembers its own return
/// sentence even if the parent is later replayed or scrubbed independently.
struct LessonLibrary: Codable, Equatable {
    private(set) var lessons: [Lesson] = []
    private(set) var selectedID: UUID?

    var current: Lesson? { lessons.first { $0.id == selectedID } }

    mutating func add(question: String, script: LessonScript) {
        let lesson = Lesson(id: UUID(), question: question, script: script, parent: current?.bookmark)
        lessons.append(lesson)
        selectedID = lesson.id
    }

    mutating func select(_ id: UUID?) {
        selectedID = lessons.first { $0.id == id }?.id
    }

    mutating func seek(_ index: Int) {
        guard let i = lessons.firstIndex(where: { $0.id == selectedID }),
              lessons[i].script.steps.indices.contains(index) else { return }
        lessons[i].index = index
    }

    mutating func back() {
        guard let parent = current?.parent else { return }
        select(parent.id)
        seek(parent.index)
    }

    mutating func deleteCurrentBranch() {
        guard let id = selectedID else { return }
        back()
        var deleted: Set<UUID> = [id]
        for lesson in lessons {
            if let parent = lesson.parent, deleted.contains(parent.id) { deleted.insert(lesson.id) }
        }
        lessons.removeAll { deleted.contains($0.id) }
        if selectedID == id { selectedID = nil }
    }

    var outline: [(lesson: Lesson, depth: Int)] {
        let groups = Dictionary(grouping: lessons, by: { $0.parent?.id })
        var stack = (groups[nil] ?? []).map { ($0, 0) }
        var rows: [(Lesson, Int)] = []
        while let (item, depth) = stack.popLast() {
            rows.append((item, depth))
            stack.append(contentsOf: (groups[item.id] ?? []).map { ($0, depth + 1) })
        }
        return rows
    }

    static func load(from url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let library = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        var lengths: [UUID: Int] = [:]
        for lesson in library.lessons {
            let count = lesson.script.steps.count
            guard lengths[lesson.id] == nil, lesson.script.isValid,
                  (0..<count).contains(lesson.index) else { throw CocoaError(.fileReadCorruptFile) }
            if let parent = lesson.parent {
                guard let length = lengths[parent.id], (0..<length).contains(parent.index)
                else { throw CocoaError(.fileReadCorruptFile) }
            }
            lengths[lesson.id] = count
        }
        if let id = library.selectedID, lengths[id] == nil { throw CocoaError(.fileReadCorruptFile) }
        return library
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
