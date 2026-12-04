# Mira chat: Go waits for a take still being written down

Refs #261 (QA pass 2026-12-01, item 1).

**Goal:** In the canvas Mira chat, a take let go of and still being
written down ("Writing it down...") keeps Go from sending; its words
join the box when they land, and Go then sends the whole question.

## Acceptance criteria

1. While a take is out, Go is disabled and dimmed, Return does not send,
   and Go's VoiceOver value says "Writing it down..."
   (CanvasMiraFidelityUITests testGoWaitsForATakeStillBeingWrittenDown).
2. The take lands in the box after the typed words, Go comes back and
   sends (same test).
3. Existing chat, dictation and writing-box tests still pass
   (CanvasMiraFidelity, DictationTakeOrder, DictationOwnership,
   AIConsent, Paywall, TextComposerRefine, TextChatBox; MiraNoteTests).

## Decisions

- Wait, not drop or fold in: Go is disabled while `miraTakesOut > 0`
  and `sendMiraPrompt` refuses then too (it also serves Return). The
  take is never lost, and nothing lands after a send.
- The writing box (`WritingChatBox`) gains an optional `goNote`, Go's
  VoiceOver value; only the chat passes it. The writing box is
  unchanged.
- The double `closeMiraChat()` named in the QA report is not on dev
  b9a4165: `sendMiraPrompt` calls it once. Nothing to remove.

## Iterations
1. Go disabled while `miraTakesOut > 0`, `sendMiraPrompt` refuses
   then, Go's VoiceOver value says "Writing it down..." -- criteria 3/3.
   New test passes; with the app change reverted it fails ("Go sends
   before the take's words land"). Affected classes + MiraNoteTests:
   293 run, 275 passed, 14 skipped, 4 failed. All 4 also fail or flake
   on dev b9a4165 on this simulator: testTheQuestionBoxSitsAtTheBottom
   WithItsMic and testTheGoKeySendsWithAnAutocorrectionPending fail on
   dev (keyboard layout); PaywallUITests testGoInTheChatBox... and
   TextChatBoxUITests testGoRewritesABlockOpenedStraightFromAnother
   pass 2/3 and 1/3 on dev over 3 iterations.
2. Fresh-context review: DONE (no defects). Took its flake note: the
   test's transcribe delay 4000 -> 6000 ms; passes 2/2 iterations.
