# Voice tool: a recording ends when the app leaves or audio is interrupted

Refs #262 (QA pass 2026-12-01, item 2).

**Goal:** A live Voice tool recording ends as if Stop were pressed when
the app leaves the foreground or the audio session is interrupted, the
way text and Mira dictation already end their takes (#150, #218).

## Acceptance criteria

1. Home press mid-recording: back in the app the take is on the page
   with its Keep / Revert sheet, and no mock mic is live
   (RecorderAndDeleteUITests testLeavingTheAppEndsARecordingAndKeepsIt).
2. An audio interruption mid-recording does the same
   (testAnAudioInterruptionEndsARecordingAndKeepsIt).
3. Existing recorder, dictation and layout-wait tests still pass
   (RecorderAndDelete, CanvasEditor, CanvasLayoutWait,
   DictationOwnership, DictationTakeOrder, PageTapReturns,
   TextSession; MiraNoteTests).

## Decisions

- Keep, not discard: the scene's two handlers call the existing
  `stopRecording()` (a no-op unless recording), so the take lands
  exactly as Stop lands it.
- A mic still coming up is left alone: on first use the permission
  alert itself makes the scene inactive, and cancelling there would
  stop every first recording.
- No background-task assertion: stopping and saving a take is local and
  takes milliseconds, unlike dictation's transcription request.
- DEBUG: `-AUDIO_INTERRUPT_AFTER` now also fires for a Voice recording
  (`voiceRecording`, which the debug probe already reported).

## Iterations
1. `stopRecording()` in the scene-phase and interruption handlers;
   `-AUDIO_INTERRUPT_AFTER` fires for Voice too -- criteria 3/3. Both
   new tests pass; with only the two `stopRecording()` calls removed
   (hook kept) both fail ("the take was not ended"). Affected classes
   + MiraNoteTests: 284 run, 272 passed, 0 failed, 12 skipped.
   Fresh-context review: DONE. Its note: pulling down Control Center or
   Notification Center (scene inactive) also ends a take, as it does
   for dictation -- stated in the PR.
