# Plan: making cards from notes

Status: **built** (card mode: front/back, text + ink, linked to the note; two tools, Lines and Box; cloze not yet). Groundwork: `CardText.text(from:)` turns
document parts into card text losslessly, and `Problem.sourceNoteID` links a card to its
note.

## Goal

Turn what you already wrote in a note into cards without retyping or rewriting it.

## Recommended interaction: Card mode on the note page

A **Make Cards** button in the note editor's toolbar switches the page into card mode:

1. The pen still writes. **Finger taps on line boxes select lines** instead of toggling
   math/text. The first lines tapped are the **front** (tinted blue).
2. Tap **Back** in the tray (or the Pencil double-tap) and the next lines tapped are the
   **back** (tinted green).
3. A tray at the bottom previews both faces with `CardFaceView`, has a set picker (it
   remembers the last set), and an **Add** button. Add clears the selection for the next
   card, like the card editor's Add.
4. Lines already used in a card show a small card badge, so you can see what's covered.

Why lines: they're already the unit the app understands. Each has bounds, strokes, and a
reading, and the boxes are already tappable.

### Limitation: line cards ask the writer to adapt

Lines are found automatically from stroke positions and recomputed on every change; they
can't be joined or split by hand. So picking by line only works well if the note is
written the way the line finder expects:

- Leave clear vertical space between lines; lines written close together, or a tall
  exponent or fraction reaching into the line above, merge into one box.
- Put a card's front and back on separate lines; one line can't be split between faces.
- Write side-by-side material with a wide gutter, or it reads as one long line.
- A whole line is the smallest unit: a single term in a line can't be picked.

This must be said to users in the app as well (card tray hint and help), not only here.
The **Box tool** (below) is the way out for notes not written this way. Stored,
editable blocks would remove the limitation; see the line-logic discussion of
2026-12-24 (option B), deferred for now.

### What a card made this way contains

- **Text** from the selected lines' readings, in the layout's reading order
  (`CardText.text(from:)` over the document parts of those lines). Display equations
  stay displayed; inline math stays inline.
- **Ink**: the selected strokes, cropped and moved to the origin, saved as the face's
  handwriting. On by default while recognition is still being trained, so a misread line
  is never lost. A **Keep handwriting** switch in the tray turns it off.
- **Source**: `sourceNoteID`, plus each line's `LineKey`, so the card can offer **Open
  Note**, and later flag "the note changed since this card was made".

## Box tool (built)

The tray's **Lines | Box** picker chooses how ink is picked; Lines is the default.

- In Box mode, a drag with a finger or the Pencil draws a dashed box instead of ink;
  two fingers scroll. A box takes every stroke at least half inside it, and goes to the
  current face (Front blue, Back pink). Several boxes per face; tap a box to remove it.
  An empty or tiny box is ignored ("That box has no handwriting in it.").
- A face is a set of strokes from either tool, so a line can be the front and a box the
  back. Switching tools keeps every pick; leaving card mode clears them.
- **Text**: a face that is exactly some page lines uses their readings as before.
  Otherwise its strokes are laid out and read on their own
  (`NoteEditorModel.lines(of:)`, read via `readingRegions`), so a box over part of a
  line reads just that part. A box over exactly one line gets the line's `LineKey`, so
  its reading is reused with no wait.
- **Marks**: only page lines wholly on a card get the "▣ card" mark.
- Not yet: moving or resizing a box (remove and redraw), boxes that follow ink moved
  after they were drawn.

Tests: `box-*` UI scenarios in `MyApp/Support/UIScenarios.swift`.

## Other ways to select, for later

| Idea | Effort | Notes |
|---|---|---|
| **Cloze**: in card mode, tap a math run inside a line to blank it out ("Let $x>0$ then […]") | Medium | Needs a cloze card type: the front shows the line with the run hidden. Very good for definitions and formulas. |
| **Conventions**: lines starting with `Q:` / `Def.` / `Thm.`, or a drawn bracket in the margin, suggest cards | Medium–high | Depends on text recognition quality; better after training. |
| **A set per note**: "Study this note" creates or updates a set with the note's cards | Low, after card mode | |

## Work

1. **Domain** (`MathDBCore`, tested): `CardDraft`, which takes the note's lines, layout,
   and two selections and produces front and back card text. Handles columns, and
   selections that aren't contiguous.
2. **App**:
   - `NoteEditorModel` gains a card-mode state: selection, faces, and target set.
   - `PageCanvasView` gives taps to the selection in card mode and tints selected boxes.
   - An ink cropper builds a `PKDrawing` from a set of stroke indices.
3. **Persistence**: an optional `sourceLineKeys: [UInt64]?` property on `Problem`. This is
   a lightweight change; it must be optional (see `Schema.swift`).
4. **Card editor**: an **Open Note** button when `sourceNoteID` is set.

Estimate: one focused session for the core of steps 1–3; cloze is a second session.

## Questions to settle before building

- Should the default face content be **text + ink**, or text only once recognition is
  good?
- Which matters more first: **cloze**, or plain **front/back**?
- Should cards stay **linked** to the note, offering updates when the note changes, or
  be independent copies?
