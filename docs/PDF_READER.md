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
- `PDFMark` (SwiftData): a highlight: page, area (one rect per line of text, in page points
  from the top left), text, date. The app handles it by value, as `PDFMarkContent`.
- `Postil` (SwiftData): a little note: page, linked text (one rect per line, none for the
  whole page) and its words, typed text, handwriting and what it reads as. The reader uses
  its values, `PostilContent`.
- Deleting a PDF deletes its file, ink, highlights, postils, and conversations. Its cards stay; their source then shows
  "PDF Not Found".

## Reader (`PDFReaderController`, `PDFReaderView`)

Tools: **Select** (scroll, select text), **Pen** (write on pages; undoable),
**Eraser** (removes whole strokes of that writing, never the PDF or card marks; one drag
is one undo step), and **Circle**: what's circled goes with the next message to Claude, or on the card
while one is being made (`Tool.ask` and `Tool.circle`; one name, one place: a fifth
tool would push Make Cards out of the toolbar on an iPad mini in portrait. With "Only Draw with Apple Pencil"
on, the Pencil circles and a finger scrolls; otherwise one finger circles and two
scroll. An Apple Pencil double-tap or squeeze, when iPadOS has it set to switch tools,
goes to the eraser and back to the tool before it (`EraserSwitch`); while the composer's
writing page is open it belongs to that page. Search, thumbnails, rename, and delete work throughout.

## Looking things up (`BookLookup`, `PDFBook`)

`BookLookup` (MathDBCore) is the one way to look things up in a book, for the reader now
and an agent later:

- `outline()`: the PDF's own table of contents, as a flat list with depths; empty when it
  has none. `[BookSection].path(toPage:)` gives the chapter and section a page is in.
- `page(at:)`: the page's text and its picture (PNG, up to 2048 pixels tall), as printed:
  no marks, no ink. Text is nil for a scan, and `textOrNote` says so. Printed math is
  scrambled in the text, so the picture is what to trust for it.
- `search(_:limit:)`: places in page order with a snippet, the total, and how many pages
  had no text to search. Finds phrases over a line break and words hyphenated across
  one (`BookText`).

Pages count from 0; `BookPageNumber` adds the printed number from the PDF's page labels
where it differs, shown as "Page 24 (43 of 566)". A PDF without labels has only the one.

`PDFBook` is an actor with its own `PDFDocument`, so none of this runs on the main actor.
The first search reads every page's text (1.5 s for 566 pages on the simulator) and keeps it.

In the reader: ⋯ ▸ **Contents** opens at the section being read; the search field uses
`search` (500 results at most), with **Show All** for the list. Results are highlighted on
the page being read and the ones beside it.

## Highlights (`PDFMark`, `PDFMarkViews`)

Select text, then **Highlight** in the page pill. A highlight across pages becomes one mark
per page. ⋯ ▸ **Highlights** lists them in page order: tap to go there, swipe or touch and
hold to delete. Adding and deleting are undoable, on the same stack as the ink.

Marks are drawn as annotations that never go into the file, and are left out of pictures
of a page (`PDFStore.png`). `refreshMarks` compares what's wanted with what's drawn
(`PageChanges`) and touches only the pages that differ.

## Postils (`Postil`, `PostilsPanel`)

A postil is a little note linked to some text or to a whole page. **Make Postil** in the
toolbar links it to the selected text, or to the page being read when nothing is selected;
the selection's own **Postil** button does the same. Text across pages is linked where it
starts, with all of it quoted.

It opens in a panel beside the page (`PostilEditor`): type, with math between dollar signs,
or write by hand on a small note page that's read like a note's. It saves as you go; the
whole visit is one step to undo, and one left empty is never made. **Done** puts back what
was beside the page before.

Linked text is tinted and underlined, and each postil has a marker in the right margin
(`MarginPlaces` keeps markers apart); tapping a marker opens it. **Postils** in the page pill
lists the book's postils by page and section: tap to open one and go to its place, swipe or
touch and hold to delete. The library shows how many each PDF has.

Where there's room, as in full screen, the list and the open postil are side by side.

## The three views (`Workspace`, `WorkspaceView`)

The book, its postils and Claude show in any mix; with all three, the book has one side and
the other two share the other. **Layout** in the toolbar shows and hides them, arranges them
(Automatic by width, Side by Side, Stacked) and swaps sides. The lines between them drag;
a double tap evens them out. The arrangement is kept for next time (`WorkspaceModel`).

Each view has a full-screen button. It hides the tabs and the status bar, and the toolbar too
when the book isn't showing; the view's own bar then has Layout and Undo. Claude can be brought
in beside full-screen postils. Leaving full screen brings back what was open. While a
keyboard is up, the view being typed in takes the others' place if it would get too small.

## Talking to Claude (`MyApp/Chat`)

**Claude** in the page pill opens a conversation beside the page (under it in a narrow
window). The PDF stays usable, and the conversation is there next time.

- **Account.** The user's own Claude Console API key, checked with a free request and kept
  in the Keychain, on this iPad only (`ClaudeAccount`). Connect in the panel or Settings.
  Anthropic doesn't let other apps use claude.ai sign-in or plan usage; Max, Ultra and Team
  plans include API credits for the Console instead.
- **What's sent.** The iPad talks straight to Anthropic's Messages API (`ClaudeClient`);
  the math server isn't involved. Each message carries the page open when it's sent
  (`ReadingContext`): book, page, section, selected text, and the page's text and picture,
  unless that picture is already in the conversation. Handwriting goes only with **My
  Writing** on, per conversation.
- **Asking about a part.** Circle it, or select text and tap **Ask Claude** in the
  page pill (with the conversation open, a selection goes along without that) (`AskedPart`). That opens the conversation and goes with the next message: its
  picture and text, and its own page in place of the one open. It's outlined on the page
  until the message is sent or **Remove** is tapped. It works where the page has no text.
  The section goes by where its heading is printed, as books' contents often give the wrong
  height (`PDFBook.sections(atPage:y:)`).
- **History.** `ChatConversation` and `ChatMessage` (SwiftData) are deleted with the PDF.
  Messages and the instructions are kept and resent exactly as they were: Claude refuses
  its own earlier thinking if anything before it changed. So never edit or drop a message
  in the middle, and a change to `ReadingContext.instructions` reaches new conversations only.
- **Failures.** Busy or rate-limited is tried twice more before anything is shown. After
  that the message stays, with **Try Again**; half a reply is never kept as a whole one.
  **Stop** keeps what was said, or returns the message to the field if nothing was.
  Requests over 28 MB (the API takes 32) say the conversation is full.
- **Showing it.** One KaTeX page draws the whole conversation (`ChatScript`). Replies are
  escaped first, so nothing in one can run. A new question goes to the top and its answer
  grows under it; the view never follows the end of a reply. Wide equations shrink to
  three quarters, then scroll. Each reply has **Copy**.
- **Layout (`ChatPanel`).** The bar says which conversation this is (tap for all of them),
  with New and Close. One box holds everything about the next message: what it's about, the
  words, model, **My Writing** (only when the page has some), and Send or Stop. One-tap
  questions show in an empty conversation and when a part is attached. Drag the line beside
  the page to resize.

- **Postils.** They go only when attached, and with one message: from the open postil or the
  list (**Ask Claude**), or with the paperclip in the message box (at most 10). Each shows as
  a chip that can be taken off. They used to go along by themselves, and Claude answered about
  the postil instead of the question. Handwriting goes as a picture, once per conversation,
  without the app's own reading of it, which is often wrong. Claude can look up others with
  `find_postils`, and is told to only when asked about them.
- **Cards and postils by tool** (`ReaderTools` defines and checks, `ReaderToolbox` does).
  Claude can find, make, change and delete both. `ChatModel.answer` runs the loop, at most 12
  rounds. Math that KaTeX can't render is refused, and a call does all of its list or nothing.
  Changes are one step each in the reader's Undo, which leaves alone a card edited since.
  Deleting waits for the reader's yes; deleted cards can't be undone (their history goes).
  Handwriting is never changed. Conversations from before the tools don't have them: the
  tools are kept with each conversation, like its instructions.

Not built yet: Claude reading other pages, searching the book, and seeing highlights.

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

What the current card has taken is outlined in its side's color until the card is added. In study, **Show in PDF** (after revealing) shows the card's page over study,
with the circled part highlighted (`PDFSourceSheet`); the card editor's **Open PDF**
opens the reader there.

## Tests

`CardText.answer(in:)`, `printed`, `joinedLines`, `appending`, `EraserSwitch`, `PageChanges`, `BookText`,
`Workspace`, `ReaderTools`, `PostilNote`, `ClaudeReply`, `ReadingContext`, `ClaudeRequest`, `BookPageNumber`, and the outline's `path(toPage:)` are unit-tested in MathDBCore.
Scenarios: `pdf-import`, `pdf-pages`, `pdf-search`, `pdf-rename-delete`, `pdf-ink`, `pdf-erase`,
`pdf-highlight`, `pdf-postil`, `pdf-tools`, `pdf-workspace`, `pdf-ask`, `pdf-book`, `pdf-chat`,
`pdf-card-circle`, `pdf-card-write-math`, `pdf-card-selection`, `pdf-card-show-in-pdf`.
Real touches (`tools/touch`): `TouchTests` circles a card, `EraseTouchTests` writes and erases,
`WorkspaceTouchTests` drags, rearranges and turns the three views; `PostilTouchTests` writes postils and opens one from its marker;
`AskTouchTests` circles a part and asks Claude about it, then highlights a word and deletes it from the list,
`BookTouchTests` uses Contents and search, `ChatTouchTests` types to Claude. Scenarios and touch
tests use `StandInClaude` under the real client: no key, and nothing sent.
