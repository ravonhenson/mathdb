# PDF reader and cards from PDFs

Import a PDF into Notes, read and search it, write on its pages with Apple Pencil, and
make cards from it without leaving the page. Not built: "Open in mathdb" from other
apps, exporting a PDF with its ink.

## Model

- `PDFItem` (SwiftData): title, the copied file's name (`PDFStore.directory`), page
  count, last page read, and the free ink on its pages (`pageInk`, page points from
  each page's top left, so it stays put at any zoom).
- Cards made from a PDF are ordinary `Problem`s with `pdfSource` set: the PDF's id, the
  page, and the circled part of it. No picture is kept.
- Deleting a PDF deletes its file and ink. Its cards stay; their source then shows
  "PDF Not Found".

## Reader (`PDFReaderController`, `PDFReaderView`)

Tools: **Select** (scroll, select text), **Pen** (write on pages; undoable), **Circle**
(circle text to put it on the card being made). With "Only Draw with Apple Pencil"
on, the Pencil circles and a finger scrolls; otherwise one finger circles and two
scroll. Search, thumbnails, rename, and delete work throughout.

## Making cards (`CardComposer`, `CardComposerPanel`)

**Make Cards** opens the composer, docked at the bottom over the PDF. The PDF keeps
scrolling, searching, and taking circles underneath, so one card can collect text from
several pages. Drag its handle to resize it (up to three quarters of the reader's
height); it also collapses to one line.

Each side has a text field (circled or selected PDF text lands here, or type) and a
small note page to write on: the same reading as a note (Auto/Text/Math pen modes, line
boxes, tap a line to switch text and math, undo, eraser). The side's card text is the
field's text, then the page's reading (`CardComposer.cardText`), previewed above the page.

1. **Front.** Circle, select (Add to Front), type, or write. **Next** moves on (**Skip**
   if the front is empty).
2. **Back.** The same. When the back is just one piece of math, that LaTeX becomes the
   card's accepted answer, so study checks written answers. Prose backs are graded by
   the user.
3. **Add Card** (once the pages are read) saves it to the chosen set (or a new set named
   after the PDF; the choice is remembered) and starts the next card.

Circled text comes from the PDF's text layer (`PDFStore.text(in:on:)`, cleaned by
`CardText.printed`: lines joined, hyphenation undone, `$` escaped). Printed math loses
its structure there (`x²` comes out as `x2`), so a circle can instead be read as math:
a picture of it (`PDFStore.png(of:on:)`, 3x) goes to the math server
(`MathServerClient`, POST /v1/latex; see backend/) and its LaTeX goes on the side as
`$$…$$`. **Circle:** Auto (math when the text looks like math or there's none:
`CardText.looksLikeMath`), Text, or Math; remembered. Add Card waits while math is read.
If the server can't read it, the printed text goes on and the message says why. Without
`MyApp/MathServer.plist` (git-ignored; see docs/MathServer.example.plist) circles read
as text only. Settings → Reading Printed Math shows the server and tests the connection.

Marks on the page: orange for what the current card has taken, blue where cards came
from. In study, **Show in PDF** (after revealing) shows the card's page over study,
with the circled part highlighted (`PDFSourceSheet`); the card editor's **Open PDF**
opens the reader there.

## Tests

`CardText.answer(in:)`, `printed`, and `appending` are unit-tested in MathDBCore.
Scenarios: `pdf-import`, `pdf-pages`, `pdf-search`, `pdf-rename-delete`, `pdf-ink`,
`pdf-card-circle`, `pdf-card-write-math`, `pdf-card-selection`, `pdf-card-show-in-pdf`.
