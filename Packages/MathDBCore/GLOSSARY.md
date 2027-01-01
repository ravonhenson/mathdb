# Glossary

The words mathdb's code uses, each with one meaning.

| Term | Meaning | Type |
|---|---|---|
| **Page** | A note's writing surface: fixed width (US Letter), growing height. Ink is stored in page points (1/72 in). | `PageGeometry` |
| **Stroke** | One pen-down to pen-up. | `PKStroke` (app) |
| **Mode** | What the user *chose* for a stroke with the pen: Auto, Math, or Text. | `InkMode` |
| **Kind** | What ink was *read as*: math or text. A mode is a request; a kind is a result. | `InkKind` |
| **Line** | Strokes read together: one row of writing within one column. | `NoteLine` |
| **Layout** | How lines are arranged: stacked, or in side-by-side columns. | `LayoutNode` |
| **Chunk** | A word-sized piece of a line, split at gaps; the unit for finding inline math. | `InlineChunker.Chunk` |
| **Run** | A stretch of a line read as one kind. A line is one or more runs. | `NoteRun`, `RunReading` |
| **Composition** | What a read line contains: only math, only text, or text with inline math. | `LineComposition` |
| **Candidate** | One recognizer's reading of some ink, with its confidence. | `Candidate` |
| **Reading** | A line's result, independent of where the line sits: runs, or a failure. Cached and saved. | `LineReading` |
| **Line key** | A fingerprint of a line's ink, modes, and the recognizer version: the cache key for its reading. | `LineKey` |
| **Document** | The LaTeX layer: paragraphs, display equations, columns. Derived from lines; never edited directly. | `NoteDocument` |
| **Part** | One element of the document: paragraph, equations, columns, gap, or a placeholder. | `NoteDocument.Part` |
| **Set** | A deck of cards studied together, with its own study and grading options. | `ProblemSet` (app) |
| **Card** | A front and a back to study, each card text plus optional ink. Stored as `Problem` for compatibility. | `Problem` (app) |
| **Card text** | A face's text: prose with `$inline$` and `$$display$$` math, one paragraph per line. Same shape as a document. | `CardText` |
| **Accepted answer** | LaTeX a written answer is checked against, with how to compare (exact, equivalent, tolerance). | `AcceptedAnswer`, `AnswerChecker` |
| **Rating** | How well a card was remembered: Again, Hard, Good, Easy. Chosen by the user; may be suggested. | `Rating` |
| **Schedule** | A card's phase (new, learning, review, relearning), FSRS memory (stability, difficulty), and due date. | `CardSchedule` |
| **Step** | A short wait, in minutes, while a card is learned or relearned, before intervals of days. | `StudySettings.learningSteps` |
| **Study day** | A day that starts at 4 AM; due dates and daily limits count in study days. | `StudyDay` |
| **Queue** | One session's cards in order: due learning steps, then reviews mixed with new cards. | `StudyQueue` |
| **Review log** | One rating of one card, with time spent and the schedule before, for undo and history. | `ReviewLog` (app) |
| **Mark** | A highlight kept on a PDF page. Not the outlines of the card being made or of the part Claude is asked about. | `PDFMark` (app) |
| **Postil** | A little note linked to some text in a PDF or to a whole page of it. Typed, handwritten, or both. | `Postil` (app) |
| **Workspace** | Which of the book, its postils and Claude show, and how they're arranged. | `Workspace` |
| **Reader tools** | What Claude can do with the reader's cards and postils. | `ReaderTools`, `ReaderToolbox` (app) |

Ink is the single source of truth. Readings, the document, and a note's summary are
derived from it and can always be rebuilt.
