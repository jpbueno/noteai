# NoteAI

NoteAI 7 focuses the macOS app on meeting transcription and the live AI Solutions Architect.

The SwiftUI menu bar app captures microphone and system audio, transcribes with on-device WhisperKit, and stores meetings locally with GRDB.

Standalone notes, T5T reports, tasks, to dos, and the general AI assistant are retired from the macOS app. Existing records remain in their original database tables; this update neither deletes them nor runs the old todo-to-task migration. Meeting history, the primary app identity, and Keychain credentials are preserved.

The web version was permanently retired in JPB-191. NoteAI is a macOS application; there is no supported web client, web API, web deployment, or Turso migration workflow. Reintroducing a web product requires a new explicit product decision and security review.

## Features

- Record and transcribe meetings (mic + system audio capture)
- Structured AI summaries with decisions, action items, topics, and open questions
- Live AI Solutions Architect insights and interactive questions during recording
- Automatic meeting detection, transcript import, and post-meeting speaker context
- Meeting history, search, summary editing, and Markdown/PDF export
- Learn with narrated diagrams, sentence-by-sentence playback and nested follow-ups
- Read to Me: paste text and listen with an AI voice, plus meeting read-aloud
- Configurable LLM backends (OpenRouter, Anthropic, OpenAI, NVIDIA)

## Project Layout

```
NoteAI/                   macOS app source (SwiftUI + GRDB + WhisperKit)
  App/                    App entry, MeetingManager, meeting capture workflow
  Storage/                GRDB store, typed repositories, library operations
  Summarization/          Meeting summary parsing, LLM clients, and session-safe AI SA
NoteAITests/              macOS unit tests
NoteAI.xcodeproj/         Xcode project
Package.swift             Swift Package manifest
docs/                     Architecture, CI, release, storage, and security runbooks
SharedTests/              Fixtures used by native tests
tools/work_activity/      Work activity tooling and approval automation
scripts/                  Repository CI and hygiene checks
```

### Architecture Notes

The app keeps UI orchestration thin by pushing reusable behavior into deeper domain modules:

- **macOS**: `MeetingCaptureWorkflow` owns transcript formatting and meeting completion helpers; `LibraryOperations` owns meeting search/range behavior; `AITasks` owns structured summary parsing; `LiveCoachSession` owns recording-scoped AI SA work. `MeetingStore` and `MeetingRepository` expose only meeting persistence and leave archived tables untouched.

## Tech Stack

### macOS App
- Swift 5.9 + SwiftUI (macOS 14.2+)
- GRDB (SQLite persistence)
- WhisperKit (on-device transcription via Apple Neural Engine)
- ProcessTap / ScreenCaptureKit for system audio capture

---

## macOS App

Live recording shows speaker labels without asking you to identify speakers. After the meeting, edit speaker details in the transcript and regenerate the summary to use the updated context.

Text AI defaults to GPT-6.1 Sol through NVIDIA Inference Hub. Settings > AI uses one provider/model selection for transcript summaries, section regeneration, follow-up drafts, Learn lessons, and AI Solutions Architect insights and questions. Existing saved selections are preserved. Audio transcription uses on-device WhisperKit, and read-aloud uses its separate speech model.

### Learn

Open **Learn** in the sidebar. Choose **Play demo** for a short lesson about caching, or enter a question and select **Create lesson**. To discuss a meeting, choose **Use meeting excerpt**, review or edit the text, then create the lesson. The initial excerpt contains up to 6,000 characters from the summary and first 100 transcript segments.

The selected text model generates a script and diagram labels. NoteAI draws each scene in SwiftUI and narrates with the AI voice selected in Learn or Read to Me. NVIDIA uses Gemini 3.8 Flash TTS with Sulafat by default. Direct OpenAI uses GPT-4o mini TTS. Use **Space** to pause or play, the arrows to step between sentences, or **Script** to jump to a sentence. **Pause & ask** starts a follow-up. **Back** (⌘[) returns to the sentence you asked about. Choose **New lesson** to see saved lessons and their nested follow-ups.

Creating a lesson contacts the configured text provider. The first request includes the question and any excerpt you left in the editor. A follow-up includes your new question, the parent question, the current scene and the paused sentence. Playback, including the demo, sends scripted sentences to the displayed speech provider and prepares one sentence ahead. Speech requests may incur charges. Audio stays in memory. Without a speech connection you can read the script and step through the diagram manually. Lessons are generated explanations and may contain mistakes.

Questions, generated scripts, branch links and playback positions are stored locally in `~/Library/Application Support/NoteAI/Learn/lessons.json`. The original excerpt is excluded, although explanations may repeat meeting details. Lesson history is independent of meeting history. Use the trash button on a lesson to delete it and its follow-ups.

### Read to Me

Open **Read to Me** in the sidebar, paste or type text, choose a voice, and press **Read to Me**. Playback supports pause, resume, and stop. Long text is read in consecutive parts without discarding the rest of the draft.

Speech uses your selected NVIDIA or OpenAI connection when available, otherwise a saved NVIDIA or OpenAI speech connection. Leave **OpenAI speech key override (optional)** in **Settings > AI** empty to use your NVIDIA connection. Entering an OpenAI key there selects direct OpenAI speech. The reader displays the speech connection and its dedicated speech model.

NVIDIA speech uses Gemini 3.8 Flash TTS with WAV audio and defaults to the Sulafat voice. Voice choices follow the active speech connection; an older saved voice that is unavailable uses that connection's default. Direct OpenAI speech keeps its own voices and MP3 audio.

Clipboard access happens when you press **Paste**. The draft stays in memory for the app session, including when you switch pages. Text is sent to the displayed speech provider only when you start reading, and returned audio is played from memory.

### Build & Run

```bash
xcodebuild -project NoteAI.xcodeproj -scheme NoteAI -configuration Debug -derivedDataPath .xcode-build build
open .xcode-build/Build/Products/Debug/NoteAI.app
```

### Deploy to /Applications

```bash
xcodebuild -project NoteAI.xcodeproj -scheme NoteAI -configuration Debug -derivedDataPath .xcode-build build
ditto ".xcode-build/Build/Products/Debug/NoteAI.app" "/Applications/NoteAI.app"
```

### Requirements
- macOS 14.2+
- Screen Recording permission (for system audio capture)
- Microphone permission

---

## Security Notes

- **macOS**: LLM API keys stored in macOS Keychain, never UserDefaults
- Do not commit `.env*` files or build artifacts

## Repository Hygiene

This repository should contain source, tests, docs, and reviewed configuration only. Keep local exports and experiments outside Git:

- `output/` is for generated reports, decks, QR cards, and other throwaway exports.
- `scratch/` is for local investigation artifacts, screenshots, previews, and temporary analysis output.
- `.xcode-build/`, `.build/`, `DerivedData/`, logs, local databases, and `.env*` files are ignored.

Run the lightweight hygiene check before sharing a cleanup PR:

```bash
node --test scripts/repository-hygiene.test.mjs
```

## Validation

```bash
swift test
node --test scripts/ci-coverage-parity.test.mjs scripts/repository-hygiene.test.mjs
```

See [docs/release-checklist.md](docs/release-checklist.md) for the full pre-release checklist and release notes template.
