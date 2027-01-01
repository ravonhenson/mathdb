# mathdb architecture

Handwritten notes on iPad become a typeset LaTeX document. Ink is the single source of
truth; everything else is derived from it and can be rebuilt.

## Layers

Dependencies point down only.

| Layer | Where | Rules |
|---|---|---|
| **Presentation** | `MyApp/Notes/*View.swift`, `PageCanvasView`, `DocumentPanel` | Main actor. Shows state, forwards user intents to the model. No recognition or storage logic. |
| **Editor model** | `MyApp/Notes/NoteEditorModel.swift`, `MyApp/Sets/StudySession.swift` | Main actor, `@Observable`. Coordinate the layers below; implement none of their decisions. |
| **Domain** | `Packages/MathDBCore` | Pure, `Sendable`, no UIKit/PencilKit/SwiftData/WebKit. Layout, line reading decisions, the document and its LaTeX; study scheduling (FSRS), queues, card text, answer checking; looking things up in a book (`BookLookup`); messages to Claude and its streamed replies (`ClaudeReply`). Unit-tested on the Mac. |
| **Services** | `MyApp/Recognition`, `MyApp/Rendering` | Recognizers (Core ML, Vision, spell checker) behind `LineRecognizing`; `RecognitionPipeline`; KaTeX rendering and export. `MyApp/Chat`: Claude with the user's own key (see PDF_READER.md). All CPU/ML work off the main actor. |
| **Persistence** | `MyApp/Persistence` | `NoteRepository` (SwiftData, versioned schema), `ReadingStore` (cached readings in Caches). |

Vocabulary: see `Packages/MathDBCore/GLOSSARY.md`.

## Data flow

```
PKDrawing ─▶ InkIndex.snapshot ─▶ LayoutAnalyzer ─▶ lines + LineKey per line
                                                     │ pending lines, on-screen first
                                                     ▼
          NoteDocument ◀── readings ◀── RecognitionPipeline ── LineReader + recognizers
              │                              ▲
              ├─▶ preview (KaTeX)            └── ReadingStore (cache across launches)
              ├─▶ PDF export
              └─▶ .tex export
```

One direction only: nothing downstream writes back to the ink.

Studying a set:

```
ProblemSet.studyQueue() ─▶ StudyQueue (due learning ▸ reviews + new ▸ learn ahead)
                               │ next card
                               ▼
StudySession ── front ▸ work + answer ink ▸ reveal ──▶ MathRecognizer ▸ AnswerChecker
     │                                                     └▶ suggested Rating
     └─ rate ─▶ Scheduler (FSRS-5 + steps) ─▶ card.schedule, ReviewLog (undo = restore + delete)
```

## Rules

- **Concurrency.** The project defaults to main-actor isolation with approachable
  concurrency, under which a plain `nonisolated async` function runs *on the caller's
  actor*. Anything slow (Vision, Core ML, rendering ink, file I/O) must be in an
  `actor` or marked `@concurrent`. Check with Instruments if unsure.
- **Errors.** Recognition fails with a typed `RecognitionError`. Cancellation is never a
  result: `LineReader` throws `CancellationError`, the pipeline drops the job, nothing is
  cached.
- **Caching.** A reading is keyed by `LineKey`: a stable (FNV-1a) fingerprint of the
  line's ink relative to the line, each stroke's mode, and the recognizer version (a
  hash of the model's bytes + `NoteEditorModel.readerVersion` + the OS version). Bump
  `readerVersion` whenever `LineReader`'s logic changes.
- **Undo.** Every change to the page goes through the canvas's undo manager: strokes
  (PencilKit), moving lines, switching a line's kind.
- **Schema.** All SwiftData models are listed in `MathDBSchemaV1`. See the comment there
  before changing a model. Adding a property with a default is a lightweight change, but
  a new *struct* property must be optional (SwiftData won't fill its columns into
  existing rows). Test against a store written by the previous build.
- **Scheduling.** FSRS-5 with its published default parameters (`FSRS.swift`), Anki-style
  learning steps, 4 AM day rollover. The user always chooses the rating; a checked
  answer and the timer only *suggest* one, because recognition can misread.
- **Observability.** Use `Log` (`os.Logger` categories and signposts), not `print`.
  Signposted intervals: `snapshot`, `segment`, `document`, `read line`, `preview`,
  `save`, `export`. View them in Instruments ▸ Points of Interest.

## Performance budgets

| Stage | Budget | Measured |
|---|---|---|
| Layout of a 2,000-stroke page | < 4 ms | ~1 ms (Mac, release; `swift test -c release --filter Benchmarks`) |
| Line keys for a 2,000-stroke page | < 1 ms | < 1 ms |
| Stroke fingerprints, 2,000 strokes (only new strokes pay this) | — | ~2 ms |
| Read one line, median | < 300 ms | 0.1–0.5 s on iPad mini (A17 Pro); Auto prose lines are slowest |
| Preview update | < 100 ms | debounced 120 ms; measure with the `preview` signpost |
| Reopen a 50-line note until every box is read | < 1 s | instant from `ReadingStore` when the model is unchanged |
| Scrolling | 120 fps | paper layers skip work unless lines, zoom, or size change |

Known costs to watch: `PKDrawing.bounds` on every ink change (O(strokes), once per
change); the KaTeX preview re-typesets the whole document; memory of the Core ML model
plus two web views during export.

## Testing

- `cd Packages/MathDBCore && swift test`: domain unit tests (Swift Testing), with fake
  recognizers for `LineReader`. A fixed `LineKey` value guards against keys changing
  between releases, which would silently invalidate every saved reading.
- `swift test -c release --filter Benchmarks`: timing for per-stroke work.
- `tools/run_scenarios.sh [name …]`: study scenarios on the connected iPad. Debug builds
  launched with `-uiScenario <name>` open an in-memory store, write real handwriting
  (MathWriting glyphs stitched by `tools/make_test_ink.py`, each line verified to read
  correctly with the trained model) on the page and in the answer box, reveal, and print
  `SCENARIO RESULT … PASS|FAIL`. The script captures a screenshot of each into
  `build/scenario-results/`. Add a case in `MyApp/Support/StudyScenarios.swift`; add a
  handwriting line in `tools/make_test_ink.py` and rerun it with `ml/venv/bin/python`.
- UI scenarios (`MyApp/Support/UIScenarios.swift`) run the real app (tabs, note editor,
  card mode, sets, study) on a seeded in-memory store. `ScenarioDriver` taps line boxes
  through the canvas's own tap handling, writes and erases ink undoably, and presses
  controls by label: a control opts in with `.scenarioControl("Label") { action }`
  (`Support/ScenarioControls.swift`; a no-op outside scenarios). Each check prints
  `SCENARIO CHECK`; each `snap` gets its own screenshot `<scenario>-NN-label.png`.
  Not covered: real finger/Pencil touches, PencilKit drawing feel, menus and sheets
  opened by gesture.
- Gestures and Pencil feel are still checked by hand on device.
