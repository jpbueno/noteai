import XCTest
@testable import NoteAI

@MainActor
final class LessonTests: XCTestCase {
    private func temporaryFile() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appending(path: "lessons.json")
    }

    func testScriptValidationAndSceneTransitions() throws {
        let demo = LessonScript.demo
        let json = String(decoding: try JSONEncoder().encode(demo), as: UTF8.self)
        XCTAssertEqual(try LessonScript.parse("```json\n" + json + "\n```"), demo)
        XCTAssertEqual(demo.position(at: 2).node, 2)
        XCTAssertEqual(demo.position(at: 3).node, 0)
        XCTAssertEqual(demo.position(at: 3).scene, 1)
        for invalid in ["", "{}", #"{"scenes":[]}"#, #"{"scenes":[{"heading":"x","steps":[]}]}"#,
                        json.replacingOccurrences(of: "Request", with: "   "),
                        String(repeating: " ", count: 64_001) + json] {
            XCTAssertThrowsError(try LessonScript.parse(invalid))
        }
    }

    func testNestedBookmarksSurviveReplayingParentAndRelaunch() throws {
        let file = temporaryFile()
        var library = LessonLibrary()
        library.add(question: "Root", script: .demo)
        let root = library.selectedID
        library.seek(4)
        library.add(question: "Child", script: .demo)
        library.seek(1)
        library.add(question: "Grandchild", script: .demo)
        let grandchild = library.selectedID
        library.select(root)
        library.seek(2)
        library.select(grandchild)
        try library.save(to: file)
        var restored = try LessonLibrary.load(from: file)
        XCTAssertEqual(restored, library)
        XCTAssertEqual(restored.outline.map(\.depth), [0, 1, 2])
        restored.back()
        XCTAssertEqual(restored.current?.question, "Child")
        XCTAssertEqual(restored.current?.index, 1)
        restored.deleteCurrentBranch()
        XCTAssertEqual(restored.lessons.count, 1)
        XCTAssertEqual(restored.selectedID, root)
        XCTAssertEqual(restored.current?.index, 4)
        restored.deleteCurrentBranch()
        XCTAssertNil(restored.current)
        XCTAssertTrue(restored.lessons.isEmpty)
    }

    func testInvalidHistoryCannotBeOpenedOrOverwritten() throws {
        let file = temporaryFile()
        var library = LessonLibrary()
        library.add(question: "Root", script: .demo)
        try library.save(to: file)
        let corrupted = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: #""index":0"#, with: #""index":-1"#)
        try corrupted.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LessonLibrary.load(from: file))
        let player = LessonPlayer(file: file, narrator: TestNarrator())
        XCTAssertNotNil(player.storageError)
        player.demo()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), corrupted)
    }

    func testNarrationDoesNotAdvanceAfterPauseSeekOrNavigation() {
        let voice = TestNarrator()
        let player = LessonPlayer(file: temporaryFile(), narrator: voice)
        player.demo()
        let stale = voice.started
        player.pause()
        stale?(1)
        XCTAssertEqual(player.library.current?.index, 0)
        player.play()
        voice.started?(1)
        XCTAssertEqual(player.library.current?.index, 1)
        let old = voice.started
        player.seek(5)
        old?(2)
        XCTAssertEqual(player.library.current?.index, 5)
        voice.finished?(nil)
        XCTAssertTrue(player.ended)
        XCTAssertFalse(player.playing)
        player.play()
        XCTAssertEqual(player.library.current?.index, 0)
        let beforeExit = voice.finished
        player.select(nil)
        beforeExit?(nil)
        XCTAssertNil(player.library.current)
        XCTAssertFalse(player.playing)
    }

    func testExplicitMeetingExcerptIsBounded() {
        let meeting = Meeting(id: UUID(), title: "Private title", date: Date(), duration: 5,
                              transcript: [TranscriptSegment(text: String(repeating: "t", count: 9000))],
                              summary: MeetingSummary(topics: ["Caching"]))
        let excerpt = LessonRequest.excerpt(from: meeting)
        XCTAssertTrue(excerpt.contains("Caching"))
        XCTAssertEqual(excerpt.count, 6000)
        XCTAssertFalse(excerpt.contains(meeting.title))
    }

    func testGenerationAndFollowUpUseOnlyChosenContext() async throws {
        let file = temporaryFile()
        let player = LessonPlayer(file: file, narrator: TestNarrator())
        let client = LessonClient()
        let engine = SummarizationEngine(client: client, provider: .anthropic, model: "test-model")
        player.question = "How does it work?"
        player.context = "Meeting-only marker"
        player.generate(using: engine)
        try await waitForGeneration(player)
        XCTAssertTrue(player.playing)
        let first = await client.lastPrompt
        XCTAssertTrue(first.contains("Meeting-only marker"))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("Meeting-only marker"))
        player.seek(3)
        player.question = "What does that mean?"
        player.generate(using: engine)
        try await waitForGeneration(player)
        let second = await client.lastPrompt
        XCTAssertFalse(second.contains("Meeting-only marker"))
        XCTAssertTrue(second.contains("Paused sentence: " + LessonScript.demo.steps[3].sentence))
        XCTAssertEqual(player.library.current?.parent?.index, 3)
        player.back()
        XCTAssertEqual(player.library.current?.index, 3)
        XCTAssertFalse(player.playing)
    }

    func testCancellationAndInvalidResponseKeepQuestionAndPosition() async throws {
        let player = LessonPlayer(file: temporaryFile(), narrator: TestNarrator())
        player.demo()
        player.seek(2)
        player.question = "Why?"
        let client = LessonClient()
        let engine = SummarizationEngine(client: client, provider: .anthropic, model: "test-model")
        player.generate(using: engine)
        player.cancel()
        await Task.yield()
        XCTAssertEqual(player.library.lessons.count, 1)
        let invalid = SummarizationEngine(client: LessonClient(invalid: true), provider: .anthropic, model: "test-model")
        player.generate(using: invalid)
        try await waitForGeneration(player)
        XCTAssertEqual(player.library.current?.index, 2)
        XCTAssertEqual(player.question, "Why?")
        XCTAssertNotNil(player.error)
        XCTAssertFalse(player.error?.contains("sensitive") ?? true)
    }

    private func waitForGeneration(_ player: LessonPlayer) async throws {
        for _ in 0..<100 where player.generating { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(player.generating)
    }
}

@MainActor
private final class TestNarrator: LessonNarrating {
    var started: ((Int) -> Void)?
    var finished: ((String?) -> Void)?
    func narrate(_ sentences: [String], started: @escaping (Int) -> Void, finished: @escaping (String?) -> Void) {
        self.started = started
        self.finished = finished
        started(0)
    }
    func stop() {
        started = nil
        finished = nil
    }
}

private actor LessonClient: LLMClient {
    let invalid: Bool
    private(set) var lastPrompt = ""
    init(invalid: Bool = false) { self.invalid = invalid }

    func complete(prompt: String, model: String) async throws -> String {
        lastPrompt = prompt
        if invalid { return "sensitive response" }
        return String(decoding: try JSONEncoder().encode(LessonScript.demo), as: UTF8.self)
    }
}
