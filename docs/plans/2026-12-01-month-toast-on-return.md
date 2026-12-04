# Month toast waits for the app to come back

Refs #265 (QA pass 2026-12-01, item 4; QA #5, new with #260).

**Goal:** A Home toast due while the app is not active (a fold cut short
by leaving) shows, and VoiceOver hears it once, when the app is back.

## Acceptance criteria

1. Save a push of last month's photos, leave mid-fold, come back: the
   toast names the month and VoiceOver hears it once
   (PhotoTriggerUITests testAPastMonthToastWaitsForTheAppToComeBack).
2. Existing month-toast and draft-toast tests still pass
   (PhotoTriggerUITests, DraftPagesUITests, StarJarUITests;
   MiraNoteTests).

## Decisions

- In `HomeFlow.show(_:)`, the one place both Home toasts go through:
  with the scene not active the message waits in `toastOnReturn` and
  shows on the next `.active`. The toast's own `onAppear` announcement
  then speaks it once, in the app.
- Only the toast waits; the generic "Saved to your star jar" line (a
  same-month save) is out of scope.

## Iterations
1. `show(_:)` waits for `.active` (`toastOnReturn`) -- criteria 2/2.
   New test fails on dev ("the save says where the star went", 1 run)
   and passes with the change (4 of 4 runs). Affected classes
   (PhotoTriggerUITests and its extensions, DraftPages, StarJarSave) +
   MiraNoteTests: 271 run, 259 passed, 0 failed, 12 skipped.
   Fresh-context review: DONE; it asked for repeated runs (above).
