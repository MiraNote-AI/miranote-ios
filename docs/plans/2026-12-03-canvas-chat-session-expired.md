# Canvas Mira chat survives an expired server session

Refs #289. Stacked on #287 (#281): merge #287 first.

**Goal:** After the chat server forgets the session (idle TTL or a
restart), the next canvas Mira turn gets its answer instead of a
failure, with one resend and no loop, as #287 does for the Home chat.

## Acceptance criteria

1. Kit: MiraCanvasSessionTests -- a 404 `unknown session_id` then the
   answer (fails on dev), one resend only, another 404 not resent, and
   an edit after the resend leaves the dead session behind.
2. Kit suite, MiraNoteTests and the canvas Mira UI tests still pass.

## Decisions

- #287's check moves to `BackendError.isUnknownSession` (next to
  `LiveChatService`), shared by the Home chat and the canvas.
- The resend is `MiraIntent.performRenewingSession`, inside the turn's
  one timeout: a 404 comes back at once, and the turn keeps one clock.
  It sends the same turn with no session id, as a first turn does.
- Only a reply outcome carries a session id on (unchanged). So after a
  resend the coordinator drops the dead id: a turn that edited the page
  starts the next turn fresh, never in the dead session again.
- The class body sits at 344 of swiftlint's 350-line hard limit, so the
  resend lives in a `MiraIntent` extension, not the coordinator.

## Iterations
1. Resend in `MiraIntent.performRenewingSession`, dead id dropped --
   criteria 1/2. MiraCanvasSessionTests 4 run, 0 failed; with dev's
   coordinator 3 fail; without the `sessionID = nil` line the edit test
   fails. Kit: 1272 run, 0 failed, 2 skipped. swiftlint: the changed
   files keep dev's violations only.
2. Fresh-context review: DONE. Its scope note taken: only a canvas turn
   is resent (a guard), so no image or text work runs twice; related
   Kit classes 63 run, 0 failed.
3. App level, once the simulator was free: MiraNoteTests 222 run, 0
   failed, 12 skipped; CanvasMiraFidelity + MiraChatComposer UI tests
   25 run, 24 passed, 1 failed. The failure,
   testTheQuestionBoxSitsAtTheBottomWithItsMic ("the keyboard is up":
   keyboard top 952 vs screen 874), fails 3 of 3 alone here and the same
   way on a dev build: this simulator's software keyboard, not this
   change.
