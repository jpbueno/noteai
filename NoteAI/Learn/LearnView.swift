import SwiftUI

struct LearnView: View {
    let meetings: [Meeting]
    let audioBusy: Bool
    @StateObject private var player = LessonPlayer()
    @AppStorage("ttsVoice") private var voice = "nova"
    @State private var voices: [String] = []
    @State private var speechModel = ""
    @State private var defaultVoice = ""
    @State private var confirmDelete = false
    @State private var showScript = false
    @FocusState private var asking: Bool
    @AppStorage("llmProvider") private var provider = LLMSelection.current().provider.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                navigation
                if let message = player.storageError { Text(message).foregroundStyle(Theme.warning) }
                if let lesson = player.library.current {
                    LessonStage(lesson: lesson)
                    controls(lesson)
                } else {
                    intro
                }
                voiceControls
                composer
                if let lesson = player.library.current {
                    script(lesson)
                } else {
                    history
                }
            }
            .frame(maxWidth: 880, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.notionWindowBG)
        .onAppear { refreshVoiceOptions() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if !player.playing { refreshVoiceOptions() }
        }
        .onDisappear { player.cancel() }
        .onChange(of: audioBusy) { _, busy in if busy { player.cancel() } }
        .onChange(of: asking) { _, focused in if focused { player.pause() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
            if (event.object as? NSWindow)?.title == AppEnvironment.displayName { player.cancel() }
        }
        .alert("Delete this lesson and its follow-ups?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { player.deleteBranch() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var navigation: some View {
        HStack {
            if let lesson = player.library.current {
                if lesson.parent != nil {
                    Button { player.back() } label: { Label("Back", systemImage: "chevron.left") }
                        .keyboardShortcut("[", modifiers: .command)
                }
                Text(lesson.question).font(.headline).lineLimit(1).help(lesson.question)
                Spacer()
                Button { player.select(nil) } label: { Label("New lesson", systemImage: "plus") }
                Button {
                    player.pause()
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                }.help("Delete this lesson and its follow-ups")
            } else {
                Label("Learn", systemImage: "play.rectangle").font(.headline)
                Spacer()
                Button("Play demo") { player.demo() }.disabled(audioBusy)
            }
        }
        .disabled(player.generating)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What would you like to understand?")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
            Text("Watch a narrated diagram. Pause at any sentence to ask a follow-up.")
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.top, 18)
    }

    private func refreshVoiceOptions() {
        let connection = SpeechConnection.current()
        voices = connection?.availableVoices ?? []
        defaultVoice = connection?.defaultVoice ?? ""
        speechModel = connection.map { "\($0.provider.displayName) · \($0.model)" } ?? ""
    }

    @ViewBuilder
    private var voiceControls: some View {
        if voices.isEmpty {
            Text("Add an NVIDIA or OpenAI speech key in Settings > AI for narration. You can still read the script.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        } else {
            HStack {
                Picker("AI voice", selection: Binding(
                    get: { voices.contains(voice) ? voice : defaultVoice },
                    set: { voice = $0 }
                )) {
                    ForEach(voices, id: \.self) { name in Text(name.capitalized).tag(name) }
                }
                .fixedSize().disabled(player.playing || player.generating)
                if player.buffering {
                    ProgressView().controlSize(.small)
                    Text("Generating speech…").font(.caption)
                } else {
                    Text("Playback sends narration to \(speechModel).")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = player.error { Text(message).foregroundStyle(Theme.danger) }
            if audioBusy { Text("Finish recording, processing or Read to Me playback to start a lesson.").foregroundStyle(Theme.warning) }
            if player.generating {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Creating scenes…")
                    Spacer()
                    Button("Cancel") { player.cancel() }
                }
            } else {
                HStack(alignment: .center) {
                    TextField(player.library.current == nil ? "How does a GPU run a language model?" : "Ask about this sentence…",
                              text: $player.question, axis: .vertical)
                        .textFieldStyle(.plain).font(.body).lineLimit(1...4).focused($asking)
                    Button(player.library.current == nil ? "Create lesson" : "Ask follow-up") {
                        asking = false
                        player.generate()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(audioBusy || player.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || player.question.count > 600)
                }
                .padding(12)
                .background(Theme.notionSurfaceBG, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(asking ? Theme.accent : Theme.border))
                if player.question.count > 600 { Text("Shorten your question to 600 characters.").foregroundStyle(Theme.warning) }
                if player.library.current == nil {
                    contextEditor
                }
                let destination = LLMProviderType(rawValue: provider)?.displayName ?? LLMSelection.current().provider.displayName
                let data = player.library.current != nil ? "both questions and the current scene" :
                    (player.context.isEmpty ? "your question" : "your question and the excerpt above")
                Text("Sends \(data) to \(destination). The lesson plays automatically.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var contextEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    ForEach(meetings) { meeting in
                        Button("\(meeting.title) · \(meeting.date.formatted(date: .abbreviated, time: .omitted))") {
                            player.context = LessonRequest.excerpt(from: meeting)
                        }
                    }
                } label: { Label("Use meeting excerpt", systemImage: "text.quote") }
                    .fixedSize().disabled(meetings.isEmpty)
                if !player.context.isEmpty {
                    Text("\(player.context.count) / 6000").font(.caption).foregroundStyle(.secondary)
                    Button("Remove") { player.context = "" }
                }
            }
            if !player.context.isEmpty {
                Text("Review or edit the summary and opening transcript before sending.").font(.caption)
                TextEditor(text: $player.context).frame(height: 110)
                    .onChange(of: player.context) { _, text in
                        if text.count > 6000 { player.context = String(text.prefix(6000)) }
                    }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !player.library.lessons.isEmpty {
                Divider().padding(.vertical, 8)
                Text("Saved on this Mac").font(.headline)
                ForEach(player.library.outline, id: \.lesson.id) { entry in
                    Button { player.select(entry.lesson.id) } label: {
                        HStack {
                            Image(systemName: entry.depth == 0 ? "play.rectangle" : "arrow.turn.down.right")
                                .foregroundStyle(Theme.accent)
                            Text(entry.lesson.question).lineLimit(1)
                            Spacer()
                            Text("\(entry.lesson.index + 1) / \(entry.lesson.script.steps.count)").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(10).background(Theme.notionTopBarBG, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, CGFloat(min(6, entry.depth)) * 16)
                }
            }
        }
        .disabled(player.generating)
    }

    private func controls(_ lesson: Lesson) -> some View {
        let count = lesson.script.steps.count
        return HStack(spacing: 12) {
            Button { player.seek(lesson.index - 1) } label: { Image(systemName: "backward.end.fill") }
                .disabled(lesson.index == 0).help("Previous sentence")
            Button {
                asking = false
                if player.playing { player.pause() } else { player.play() }
            } label: {
                Label(player.playing ? "Pause" : player.ended ? "Replay" : "Play",
                      systemImage: player.playing ? "pause.fill" : player.ended ? "arrow.clockwise" : "play.fill")
            }
            .buttonStyle(.borderedProminent).disabled(audioBusy)
            .keyboardShortcut(.space, modifiers: [])
            Button { player.seek(lesson.index + 1) } label: { Image(systemName: "forward.end.fill") }
                .disabled(lesson.index + 1 == count).help("Next sentence")
            ProgressView(value: Double(lesson.index + 1), total: Double(count))
            Text("\(lesson.index + 1) / \(count)").font(.caption.monospacedDigit())
            Button("Pause & ask") { player.pause(); asking = true }
        }
        .disabled(player.generating)
    }

    private func script(_ lesson: Lesson) -> some View {
        DisclosureGroup("Script", isExpanded: $showScript) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lesson.script.steps.enumerated()), id: \.offset) { i, step in
                    Button { player.seek(i) } label: {
                        Text(step.sentence).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(i == lesson.index ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }.disabled(player.generating)
        }
    }
}

private struct LessonStage: View {
    let lesson: Lesson
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let position = lesson.script.position(at: lesson.index)
        let scene = lesson.script.scenes[position.scene]
        return VStack(spacing: 18) {
            Text("SCENE \(position.scene + 1) OF \(lesson.script.scenes.count)")
                .font(.caption.bold()).tracking(2).foregroundStyle(.mint)
            Text(scene.heading).font(.title2.bold()).multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(scene.steps.enumerated()), id: \.offset) { i, step in
                    if i > 0 {
                        Image(systemName: "arrow.right")
                            .padding(.top, 18)
                            .foregroundStyle(i <= position.node ? Color.mint : .white.opacity(0.25))
                    }
                    VStack(spacing: 10) {
                        Image(systemName: NSImage(systemSymbolName: step.symbol, accessibilityDescription: nil) == nil ? "circle.fill" : step.symbol)
                            .font(.system(size: 24, weight: .medium))
                            .frame(width: 54, height: 54)
                            .foregroundStyle(i == position.node ? Color.black : .white)
                            .background(i == position.node ? Color.mint : .white.opacity(0.12), in: Circle())
                            .scaleEffect(i == position.node ? 1.12 : 0.92)
                        Text(step.label).font(.headline).multilineTextAlignment(.center)
                    }
                    .opacity(i <= position.node ? 1 : 0.28)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
            .id(position.scene)
            .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 10)))
            Text(scene.steps[position.node].sentence)
                .font(.system(size: 17, weight: .medium, design: .rounded))
                .multilineTextAlignment(.center).textSelection(.enabled)
                .frame(minHeight: 48).id(lesson.index)
        }
        .padding(26)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.08, green: 0.15, blue: 0.24),
                                             Color(red: 0.05, green: 0.09, blue: 0.14)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: lesson.index)
    }
}
