# A kept push opens the page it made

Refs #266 (QA pass 2026-12-01, suspected P2).

**Goal:** Opening a push that already made a page opens that page in
Reading, instead of its story offering Keep again (a second page).

## Acceptance criteria

1. The duplicate is real on dev: keep a push's page, relaunch with the
   library and ledger kept, open the push again: the story offers Keep
   and a second Keep + Save files a second page (one-off confirmation
   run, recorded below; not committed).
2. With the fix the push opens the page's Reading view and Daily Log
   holds one page for it (PhotoTriggerUITests
   testAKeptPushOpensThePageItMade).
3. The ledger keeps the latest page id made from a push
   (PushSchedulerMenuTests testAKeptPushRemembersTheLatestPageItMade;
   review fix, it replaced testAKeptPushKeepsTheFirstPageItMade).
4. Existing trigger tests still pass (PhotoTrigger* UI classes, Kit
   `swift test`, MiraNoteTests).

## Decisions

- The ledger entry records `madePageId` beside `madePageAt` (optional,
  so older ledgers decode). `markMadePage` takes the page id; the latest
  one is kept (review fix): autosave and Save of the same draft mark the
  same page, and a page kept again after the first was deleted replaces
  it. A push that made a page opens it even when too few of its photos
  are left for a story (review fix).
- `HomeFlow.openPendingPush` asks the ledger; if that page is still on
  the shelf it pushes Reading and clears the pending push. A page since
  deleted lets the story play again, as before.
- Reading, not the editor: the same place a page opens from Home.

## Iterations
1. Confirmed on dev: a one-off test (keep, Save, relaunch with
   -KEEP_SETTINGS, open the push, Keep, Save) found 2 pages for the
   push in Daily Log. Fix: `madePageId` in the ledger, Reading opens
   for a kept push -- criteria 4/4. testAKeptPushOpensThePageItMade
   fails on dev ("the page opens") and passes with the fix. Kit
   `swift test`: 1220 run, 0 failed, 2 skipped; then the ledger tests
   moved to an extension (type_body_length) plus a decode test for old
   rows: PushScheduler* 114 run, 0 failed. UI: PhotoTriggerUITests and
   its extensions, DraftPages + MiraNoteTests: 264 run, 252 passed,
   0 failed, 12 skipped. Fresh-context review: DONE.
