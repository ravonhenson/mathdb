# PDF reader and PDF notes

Status: **built**: import, read, write on pages, notes tied to portions, cards from
notes. Not built: "Open in mathdb" from other apps, exporting a PDF with ink and notes.

## Model

- `PDFItem`: an imported PDF. The file is copied to Application Support/`PDFs/<id>.pdf`
  (`PDFStore`), so it doesn't depend on where it came from. Keeps the title, page
  count, the last page read, and the ink on each page (`pageInk`: page index →
  `PKDrawing`, in page points with the origin at the page's top left).
- `PDFNote`: a note tied to a portion of a page, its own object. The portion is the page,
  the region (page points, top left), the printed text in it, and a PNG of it;
  `isTextSelection` says whether it was a text selection or a box. The note is typed
  text and/or handwriting, and may be empty. `cardID` is the card made from it.
- `Problem.frontImage` / `backImage`: a picture on a card face (`CardFaceView` shows it).
  `Problem.sourcePDFNoteID` points back to the note.

All new properties are optional or defaulted, and the two models are new, so stores
open without a migration.

## Reader (`PDFReaderController`, `PDFReaderView`)

PDFKit's `PDFView`, continuous vertical scroll, with three tools:

| Tool | What it does |
|---|---|
| Select | scroll, select text; a selection shows **Add Note**; tap a tinted portion to open its note |
| Pen | write with Apple Pencil (fingers scroll); ink is a `PKCanvasView` per page via `PDFPageOverlayViewProvider`, never recognized |
| Note Box | drag a box (finger or Pencil) over anything, e.g. printed math or a figure; two fingers scroll |

- Page ink is stored in page points and scaled to each overlay when shown. Undo/redo
  is the reader's own `UndoManager` (Undo and Redo in the toolbar).
- Noted portions are drawn as highlight annotations added to the in-memory document
  only (yellow, blue once there's a card); the file is never written.
- Page indicator, search (case-insensitive, previous/next), thumbnails, rename,
  delete, and it reopens on the last page.
- The reader is keyed by its controller: coming back to the tab builds a new
  controller with its own `PDFView`, and a representable never swaps its view.

## PDF notes and cards (`PDFNotesView`)

One view for all notes, opened from the reader (filtered to that PDF) or from the
Notes list (all PDFs). Filter by PDF or show only notes without cards; tap a note to
open its page; **Select** several and **Make Cards**:

- One card per note, into a chosen set (or a new one named after the PDF; the set is
  remembered, as in card mode).
- Default: the portion on the front, the note on the back; **Front: Your Note** swaps them.
- A text selection's portion goes on the card as text (`$` escaped); a box's goes on as
  its picture, since a box may hold math that extracted text would mangle.

## Tests

Scenarios `pdf-*` (run on a simulator with `SIM=<udid> tools/run_scenarios.sh`, or on
the iPad), using a generated 5-page PDF (`TestPDF`) with known text in known places:
import (copied, 5 pages, broken file refused), pages (go to page, remembered across
tab switches), search, rename and delete (file and notes removed, cards kept, confirm
first), ink (saved in page points, per page, undo/redo, survives reopening), note box
(tiny box ignored, cancel makes nothing, text and picture captured, region right,
marked), note from selection, tapping a mark (edit, Pen doesn't open, delete), the
notes view (filters, select, make cards both ways, set remembered, jump to page), and
studying a picture card.

## Math cards: picture front, handwritten back

A PDF card's front is the picture of the boxed portion. Its back is what you write in
the note. **Write Math** in the note editor reads your handwriting into LaTeX (the same
handwriting model as the rest of the app) and adds it as `$$…$$`. When a note is
just one piece of math, making a card also makes that LaTeX the card's accepted answer,
so study checks written answers against it (`PDFStore.answer(in:)`). Prose, mixed text,
or a card made with the note on the front isn't checked; you grade those yourself.

Reading *printed* math (the page itself) into LaTeX waits for the backend. An on-device
prototype with pix2tex (MIT) worked: about 4 s per equation and 58 MB of models. It was
dropped as too heavy and too inaccurate for the app. A PDF's own text layer can't
stand in for it, because it loses structure (`x²` comes out as `x2`).

Scenario: `pdf-write-math`.
