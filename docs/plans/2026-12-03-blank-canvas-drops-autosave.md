# A canvas left blank after a background autosave files nothing

Refs #282.

**Goal:** A canvas the background autosave filed, emptied since and then
left (Home, Done, Back) or backgrounded again, leaves no page with the
content the writer removed. The autosave still files a canvas with
anything on it when the app leaves.

## Acceptance criteria

1. Voice revert case: record, Home press, Revert, Home -- Daily Log
   keeps its seeded 2 notes (RecorderAndDeleteUITests
   testARevertedTakeLeavesNoAutosavedPage, fails on dev).
2. Text case: MiraNoteUITests testBackgroundingFilesTheCanvas, which
   pinned the old behavior, becomes
   testACanvasEmptiedAfterBackgroundingFilesNothing (fails on dev).
3. Kit: HomeViewModelTests testUnfilingTakesThePageOffTheShelfWithoutTheBin.
4. Crash safety still holds: PhotoTriggerDraftSaveUITests R4 (an edited
   draft backgrounded and killed is filed) and the other editor and
   background classes pass; MiraNoteTests; Kit.

## Decisions

- Product call: discard (team lead approved fixing #282 that way,
  2026-12-03).
- "Discard" takes the autosave back rather than deleting a page: a page
  the autosave made (a new canvas, a chat or push draft) is taken off
  the shelf without the bin; a page that was on the shelf before the
  editor opened is filed back as it opened. Without an autosave,
  leaving a blank canvas already kept an existing page as it was, so
  both paths now end the same way.
- A background reached with the canvas blank after an autosave takes it
  back too, so an app death then cannot bring the removed content back.
  Nothing is lost: the canvas is blank.
- Not the bin: the writer never chose to keep the autosaved page.

## Iterations
1. Undo the autosave on a blank exit or a blank background; Kit
   `unfile` -- criteria 4/4. The two UI tests pass; with dev's
   EditorFlowView both fail (Daily Log holds 3, not 2: the autosave
   fired and stayed). Kit: 1266 run, 0 failed, 2 skipped.
   MiraNoteTests: 222 run, 0 failed, 12 skipped. MiraNote,
   RecorderAndDelete, PhotoTriggerDraftSave (R4 crash safety),
   CanvasEditor, DictationTakeOrder, StarJarSave UI tests: 59 run, 0
   failed. swiftlint: only the length violations these files have on dev.
2. Fresh-context review: DONE. Its notes: no UI test for a page opened
   from the shelf, a second blank background or a push draft (code
   review only); a late Voice take after an earlier autosave can miss
   the next autosave (Home still files it; not a regression).
