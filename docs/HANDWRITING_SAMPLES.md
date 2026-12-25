# Handwriting samples

Status: **phase 1 built**: on-device collection with consent, export, and delete.
Phase 2 (upload) is not built; see the checklist at the end.

## What a sample is

One line of the user's handwriting with the text it really says
(`HandwritingSample` in MathDBCore):

| Field | |
|---|---|
| strokes | points `x y t`, in points relative to the ink's top-left, `t` in seconds from the first stroke; the same points the recognizer reads (`stroke.path` with the stroke's transform) |
| label | what the ink says: LaTeX for math, plain text, or text with `$…$` inline math |
| kind | `math`, `text`, or `mixed` |
| source | `correction`, `confirmation`, or `studyAnswer` |
| recognized | what the app read, if anything |
| recognizerVersion | model hash, reader version, and OS (Vision) version |
| id, createdAt | |

Nothing else: no note title, no other lines, no card, no device or account details.

## Where labels come from

Only from the user, never from a guess:

1. **Fix a reading.** Tray → Lines → pencil button on a line → type what it says → Save.
   Fixing works whether or not samples are on. A fix replaces the line's reading on
   the page and in exports.
2. **Confirm a reading.** Same sheet, leave the text unchanged → Reading Is Right.
3. **Study answer checked correct.** When the user rates a card whose written answer
   matched an accepted answer, the answer's ink is saved with the LaTeX that was read
   and matched. This is the weakest label: the model already read it right (but it
   still tells us how this user writes).

There is no "the checker was wrong, it was correct" override in study yet, so a
misread study answer doesn't make a sample. Adding that override would make the most
valuable study samples.

## Fixes (`NoteEditorModel.correct`)

- Parsed by `LineCorrection` (MathDBCore): `$…$` marks inline math, `$$…$$` or no `$` on
  a math line is a display equation. Runs keep their strokes when the kinds stay the
  same; otherwise strokes are shared out left to right by text length.
- Stored per note in Application Support (`LineCorrections/<note>.json`, via
  `ReadingStore`), not the Caches readings, because they can't be rebuilt from the ink.
  They win over the recognizer and survive Read All Lines Again.
- Keyed by `LineKey`, which includes the recognizer version: **a new model drops old
  fixes** (the line is read again by the new model). That's deliberate for now; the
  samples themselves are kept.

## Consent and storage

- Settings → Improve Handwriting Reading → **Save Handwriting Samples**. Off by
  default. Turning it on shows `SampleConsentView` (what's saved, what isn't, where it
  goes, how to stop); nothing is saved until the user agrees. Turning it off doesn't ask.
- Recorded: `handwritingSamples.enabled`, `.consentedAt` (seconds since 1970), and
  `.consentVersion` (`HandwritingSamples.consentVersion`; bump it when the consent text
  changes, and ask again).
- Samples: one JSON file each in Application Support/`HandwritingSamples/`, excluded from
  iCloud backup. Settings shows the count, **Export Samples…**, and **Delete All Samples**
  (confirmed). Deleting doesn't turn saving off.

## Export → training

Export makes `handwriting-samples-<date>.zip`:

```
handwriting-samples-20261224-175347/
  manifest.json            format, count, and each file's kind, source, points
  samples/<id>.inkml       MathWriting layout: label + normalizedLabel annotations,
                           one <trace> per stroke as "x y t,x y t,..."
```

`ml/import_samples.py` copies them into `$MW/<split>/` (default split `own`, math only;
`--kinds math,mixed`, `--dest`, `--dry-run`). Files are named by sample id, so importing
the same export twice copies nothing new. Standard library only. Then
`prepare("own")` in `data.py` reads them like any other split.

Checked: a zip exported on the iPad imports, and `read_inkml` / `ink_to_features` read
every sample.

## Privacy

Phase 1 sends nothing anywhere, so the App Store privacy label stays **Data Not
Collected**. `MyApp/PrivacyInfo.xcprivacy` declares no tracking, no collected data, and
the UserDefaults reason (CA92.1). The user sending their own export somewhere (AirDrop,
Mail) isn't collection by the app.

## Tests

- Package (`SampleTests.swift`): InkML parsed the way `ml/inkml.py` does (labels,
  traces, empty strokes dropped), XML escaping, number format, normalization, Codable;
  `LineCorrection` parsing, keeping strokes, sharing strokes, problems.
- Device scenarios (`samples-*`): off saves nothing (and fixes still update the page,
  including a mixed line); consent Not Now leaves it off and records nothing; agreeing
  records the consent time and version; a fix saves one correct sample (label, source,
  recognized, strokes, version, InkML); an unchanged reading offers Reading Is Right
  and Cancel saves nothing; confirm saves one; a correct study answer saves one, a wrong
  one none; turning off stops saving; Delete All; export zip holds exactly the samples;
  fixes survive the editor being rebuilt.

## Phase 2 checklist (upload)

- Backend: authenticated upload endpoint (anonymous install ID or Sign in with Apple),
  storage keyed by that ID, server-side delete by ID, retention policy.
- App: upload queue with retry, upload only on consent, a "Delete my uploaded samples"
  action that calls the server, and a new consent text (bump `consentVersion`, ask again
  before the first upload).
- `PrivacyInfo.xcprivacy`: add `NSPrivacyCollectedDataTypeOtherUserContent` (not linked
  unless there's an account, not tracking, purpose App Functionality or Product
  Personalization). App Store Connect privacy answers to match.
- Privacy policy URL describing what's collected, why, retention, and deletion.
