# MeetingNoteTaker components

## Component map

This map groups responsibilities rather than listing every type. Links point to representative implementation entry points; follow their dependencies for details.

| Component | Responsibility | Source entry points |
| --- | --- | --- |
| Application and coordination | Menu bar scenes, notebook, settings, recording/job lifecycle | [AppModel.swift](../Sources/MeetingNoteTaker/AppModel.swift) · [MeetingNoteTakerApp.swift](../Sources/MeetingNoteTaker/MeetingNoteTakerApp.swift) |
| Menu and shortcuts | Status, meters, global recording actions and shortcut reference | [MenuPanel.swift](../Sources/MeetingNoteTaker/MenuPanel.swift) · [GlobalHotkey.swift](../Sources/MeetingNoteTaker/GlobalHotkey.swift) |
| Settings and model UI | Provider configuration, installed/active models and authentication forms | [SettingsView.swift](../Sources/MeetingNoteTaker/SettingsView.swift) · [ModelsView.swift](../Sources/MeetingNoteTaker/ModelsView.swift) |
| Profiles and prompts | Profile persistence, revisions, snapshots and analysis instructions | [MeetingProfiles.swift](../Sources/MeetingCore/MeetingProfiles.swift) · [Prompts.swift](../Sources/MeetingCore/Prompts.swift) |
| Domain and persistence | Session/settings structures, atomic stores, filename reservation and retention | [Domain.swift](../Sources/MeetingCore/Domain.swift) · [Storage.swift](../Sources/MeetingCore/Storage.swift) |
| Capture and buffering | Microphone/process-tap capture, cached device discovery, visibility-gated meters, bounded batched writes and C++ audio buffering | [CaptureControl.swift](../Sources/MeetingCore/CaptureControl.swift) · [AudioCapture.swift](../Sources/MeetingCore/AudioCapture.swift) · [CaptureWriter.swift](../Sources/MeetingCore/CaptureWriter.swift) · [AudioDSP.cpp](../Sources/AudioDSP/AudioDSP.cpp) |
| Audio finalization | Timeline alignment, source channels, echo reduction and audio files | [AudioFiles.swift](../Sources/MeetingCore/AudioFiles.swift) · [CaptureHealth.swift](../Sources/MeetingCore/CaptureHealth.swift) |
| Processing orchestration | Transcription/analysis sequencing, cancellation ownership and progress | [Pipeline.swift](../Sources/MeetingCore/Pipeline.swift) · [Processing.swift](../Sources/MeetingCore/Processing.swift) |
| Transcription engines | Whisper, Parakeet/FluidAudio, Apple Speech and remote providers | [Transcription.swift](../Sources/MeetingCore/Transcription.swift) · [WhisperWorker.swift](../Sources/MeetingCore/WhisperWorker.swift) |
| Analysis engines | Built-in llama.cpp, Ollama and OpenAI-compatible generation; validation and chunking | [Analysis.swift](../Sources/MeetingCore/Analysis.swift) · [AnalysisModelCatalog.swift](../Sources/MeetingCore/AnalysisModelCatalog.swift) |
| Models and networking | Model validation/downloads plus endpoint authentication | [Models.swift](../Sources/MeetingCore/Models.swift) · [ServerAuthentication.swift](../Sources/MeetingCore/ServerAuthentication.swift) |
| Markdown and viewing | Generated sections, evidence links, parsing, snapshots and native display | [Markdown.swift](../Sources/MeetingCore/Markdown.swift) · [MeetingDocumentReader.swift](../Sources/MeetingCore/MeetingDocumentReader.swift) |

## Dependency boundaries

The UI depends on MeetingCore; MeetingCore depends on AudioDSP, FluidAudio and Swift Markdown. Whisper and llama.cpp are separate bundled native processes built by the native-helper script. Apple frameworks supply capture, speech assets, playback, Keychain and UI integration. The package and helper build script pin third-party versions; do not duplicate version decisions in UI code.

TranscriptionProvider and AnalysisProvider are the main inference extension points. Session snapshots, prompt provenance and exporter validation connect their output to durable files. The viewer consumes saved Markdown rather than requiring audio or a loaded model.

During recording, a 30 ms drain keeps packets and visible meters moving independently of storage. When automatic stopping is enabled, the drain also measures each mono packet’s RMS level. Either channel reaching −50 dBFS resets the silence timer. The menu can remain closed throughout detection. The first sound arms the timer, device changes have no effect, and an explicit pause suspends it. A serial disk queue writes batches of 256 KiB or 250 ms per source and flushes both streams before publishing each five-second recovery heartbeat. An 8 MiB pending-audio limit triggers a recoverable stop if storage falls behind. Stop waits asynchronously for the final writes. During transcription, one decoder reads each pending stereo window once, including the computer reference when microphone echo reduction needs it.

Parakeet additionally implements `InMemoryTranscriptionProvider`, accepting mono 16 kHz floating-point samples with source, meeting offset and chunk duration. Its file entry point delegates to the same decoder-state and result-conversion path. Model preparation remains offline through `AsrModels.loadLocal`; downloads remain explicit model-management actions.

FluidAudio is pinned to **0.18.6** (`c95fd7a2b744a70d6c58631093d5b6f8eabc81cd`) with `traits: []`. This excludes optional TTS, Diarizer and NeMo text-normalization code/resources while retaining ASR/VAD. Swift tools 6.2+ are required for dependency traits; the app retains Swift 5 language mode, Xcode 27 and the macOS 26 deployment target.

Parakeet's v3 decoder preallocates buffers for the joint model's top-K token IDs and scores when the model exposes those outputs. The existing sample-based transcription call picks this up automatically, including for compatible Ultra models. MeetingNoteTaker decodes independent 25-second source windows once and skips completed checkpoints, so it leaves the optional cache for repeated decoding of growing recordings disabled. Local model loading uses `loadLocal`; model downloads remain explicit. [FluidAudio 0.18.5 decoder changes](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.5) · [FluidAudio 0.18.6 release](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.6)

The Meetings document actions include an icon-only **Copy Markdown path** button between Open Markdown and Show in Finder. It copies the selected document’s full filesystem path as plain text, with a tooltip and accessibility label.

## Change and validation guide

| Change | Review alongside the implementation |
| --- | --- |
| New user action or shortcut | Menu availability, command routing, Settings/reference text and cancellation behavior |
| Persisted model or file format | Decoding of existing data, atomic writes, recovery and documentation |
| Background processing | Ownership, cancellation, bounded resources and late-result protection |
| New output or integration | Permissions, data leaving the app, failure reporting and source validation |
| Toolchain or packaging | Deployment target, architecture, signatures, helper/resource inclusion and CI |

Use [Architecture](Architecture.md) for the end-to-end flows and [Development](Development.md) for commands. Existing tests are behavior checks, not a substitute for live hardware and permission testing.

Meeting management additionally uses `SessionStore.trashMeeting` for resumable Trash operations and [MeetingSearch.swift](../Sources/MeetingCore/MeetingSearch.swift) for background content filtering. `MeetingSession.deletionRequestedAt` is optional for compatibility with existing history. The document reader can clear its snapshot and invalidate pending reads after a selected meeting is deleted.


Meeting playback uses [MeetingPlaybackController.swift](../Sources/MeetingCore/MeetingPlaybackController.swift) for isolated state and serialized player operations, and [MeetingPlaybackView.swift](../Sources/MeetingCore/MeetingPlaybackView.swift) for the native buttons and seek slider. The Meetings view supplies selection/file identity and window lifecycle events; AppModel coordinates release before file removal or replacement.


[SourceRecovery.swift](../Sources/MeetingCore/SourceRecovery.swift) defines per-source retry budgets, configuration coalescing, buffer liveness and persisted capture diagnostics. The capture worker applies these policies to actual device lifecycle operations; the DSP ring reports accepted frames independently of rejected callbacks. Finalization checks durable packet streams before exporting audio.


Analysis prepares one transcript snapshot per job. Each enabled analysis uses its own prompt and output contract. Requests prefer turn and sentence boundaries and keep evidence IDs when splitting a turn. Token fitting checks the largest candidate first and reserves space for the output and a bounded correction. The first chunk produces findings; later chunks add, revise, resolve or withdraw findings using stable numeric IDs. A malformed response gets one budget-checked correction before the job fails. Version 3 checkpoints retain the active findings and ID counter. Older pending checkpoints restart that analysis, while completed Markdown sections retain their original content.
