import Foundation
import Combine

@MainActor
protocol LessonNarrating {
    func narrate(_ sentences: [String], started: @escaping (Int) -> Void, finished: @escaping (String?) -> Void)
    func stop()
}

@MainActor
final class LessonPlayer: ObservableObject {
    @Published private(set) var library = LessonLibrary()
    @Published private(set) var playing = false
    @Published private(set) var buffering = false
    @Published private(set) var ended = false
    @Published private(set) var generating = false
    @Published private(set) var error: String?
    @Published private(set) var storageError: String?
    @Published var question = ""
    @Published var context = ""

    private let narrator: LessonNarrating
    private let file: URL
    private var canSave = true
    private var task: Task<Void, Never>?
    private var operation = UUID()

    convenience init() {
        let directory = URL.applicationSupportDirectory.appending(path: AppEnvironment.storageNamespace)
        self.init(file: directory.appending(path: "Learn/lessons.json"), narrator: TextToSpeechService())
    }

    init(file: URL, narrator: LessonNarrating) {
        self.file = file
        self.narrator = narrator
        do {
            library = try LessonLibrary.load(from: file)
        } catch {
            canSave = false
            storageError = "Couldn’t open lesson history. Changes this session won’t be saved."
        }
    }

    private func save() {
        guard canSave else { return }
        do {
            try library.save(to: file)
            storageError = nil
        } catch {
            storageError = "Couldn’t save lesson history on this Mac."
        }
    }

    func pause() {
        operation = UUID()
        playing = false
        buffering = false
        narrator.stop()
    }

    func cancel() {
        pause()
        task?.cancel()
        task = nil
        generating = false
    }

    private func navigate(_ change: (inout LessonLibrary) -> Void) {
        cancel()
        ended = false
        error = nil
        question = ""
        context = ""
        change(&library)
        save()
    }

    func select(_ id: UUID?) { navigate { $0.select(id) } }
    func back() { navigate { $0.back() } }
    func deleteBranch() { navigate { $0.deleteCurrentBranch() } }

    func demo() {
        navigate { library in
            if let demo = library.lessons.first(where: { $0.script == .demo && $0.parent == nil }) {
                library.select(demo.id)
                library.seek(0)
            } else {
                library.select(nil)
                library.add(question: "What is a cache?", script: .demo)
            }
        }
        play()
    }

    func generate(using engine: SummarizationEngine = SummarizationEngine()) {
        let title = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !generating, !title.isEmpty, title.count <= 600 else { return }
        pause()
        let request = LessonRequest(question: title, context: library.current?.followUpContext ?? String(context.prefix(6000)))
        generating = true
        error = nil
        task = Task { [weak self] in
            do {
                let script = try await engine.lesson(request)
                guard !Task.isCancelled, let self else { return }
                self.navigate { $0.add(question: title, script: script) }
                self.play()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.generating = false
                if case SummarizationError.noAPIKey = error {
                    self.error = "Set an API key for your text model in Settings, or try the built-in demo."
                } else if case SummarizationError.parseError = error {
                    self.error = "The model returned an invalid lesson. Try again or choose another model."
                } else {
                    self.error = "Couldn’t generate a lesson. Check your connection and text model settings."
                }
            }
        }
    }

    func seek(_ index: Int) {
        guard !generating, let lesson = library.current, lesson.script.steps.indices.contains(index) else { return }
        let resume = playing
        pause()
        ended = false
        library.seek(index)
        save()
        if resume { play() }
    }

    func play() {
        guard !generating, !playing else { return }
        if ended { seek(0) }
        guard let lesson = library.current else { return }
        playing = true
        let token = UUID()
        operation = token
        buffering = true
        error = nil
        let sentences = lesson.script.steps.dropFirst(lesson.index).map(\.sentence)
        narrator.narrate(sentences) { [weak self] offset in
            guard let self, self.operation == token else { return }
            self.buffering = false
            self.library.seek(lesson.index + offset)
            self.save()
        } finished: { [weak self] message in
            guard let self, self.operation == token else { return }
            self.playing = false
            self.buffering = false
            self.ended = message == nil
            self.error = message
        }
    }
}
