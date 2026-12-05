# Home chat survives an expired server session

Refs #281.

**Goal:** After the chat server forgets the session (idle TTL or a
restart), the next message in the open Home chat gets a reply instead of
a failure, with one resend and no loop.

## Acceptance criteria

1. Kit: ChatRetryTests covers a 404 `unknown session_id` followed by a
   successful send (fails on dev), a second unknown-session answer
   (one resend only, then Try again) and another 404 (no resend).
2. Kit suite and the chat UI tests still pass.

## Decisions

- The resend lives in `ChatViewModel`, which owns the session id. It
  sends the same message and notes with no session id: exactly what a
  first message sends, so nothing new reaches the server.
- Only the api's own answer (`{"detail": "unknown session_id"}`,
  miranote-api `UnknownSession`) starts a new session; any other 404
  (a wrong route, the tunnel's page) is a failure as before.
- Mira is not told the history is gone; the phone keeps no transcript
  to resend (product question in the issue, left open).
- The canvas Mira chat (`MiraCanvasCoordinator`) keeps its own session
  id and has the same gap; out of this issue's scope.

## Iterations
1. One resend with no session id on a 404 `unknown session_id` --
   criteria 2/2. ChatRetryTests 9 run, 0 failed; with dev's
   ChatViewModel the two unknown-session tests fail (4 assertions).
   Kit: 1268 run, 0 failed, 2 skipped. MiraNoteTests: 222 run, 0
   failed, 12 skipped. MiraChatComposer, MiraChatStyle, QAPolish UI
   tests: 29 run, 0 failed. swiftlint: nothing in the changed files.
2. Fresh-context review: DONE. Its note (the once-only test did not
   check the resend's session) added; ChatRetryTests 9 run, 0 failed.
