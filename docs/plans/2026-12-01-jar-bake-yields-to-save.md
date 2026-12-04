# Home's jar waits to bake dresses while a cover is up

Refs #264 (QA pass 2026-12-01, item 3).

**Goal:** A crowded jar's missing star dresses are not baked while the
editor (or any cover) is over Home, so a Save's fold is not kept
waiting behind them; Home goes on baking once the cover closes.

## Acceptance criteria

1. With `-JAR_STARS 300`, no in-turn bake happens while the editor is
   up, and baking resumes on Home (StarJarUITests
   testHomeBakesNoDressesUnderTheEditor).
2. Save-to-fold delay with `-JAR_STARS 300` measured before and after
   (recorded below; a measurement, not a gate).
3. Existing jar and fold tests still pass (StarJarUITests,
   SaveFoldUITests and the other fold/jar classes; MiraNoteTests).

## Decisions

- Pause, not yield per frame: `HomeView` gets `covered` (HomeFlow's
  `route != nil`), part of `DressRound`, so the bake task is cancelled
  when a cover opens and starts again when it closes.
- Baking off the main actor is not feasible: each bake renders the page
  with SwiftUI's `ImageRenderer`, which is main-actor only. The pixel
  cut after it already runs detached.
- The jar screen (a navigation push, not a cover) still bakes its own
  stars as before; Home's loop and it already take turns
  (`bakeInTurn`).
- DEBUG: the probe counts in-turn bakes (`turnBakes`).

## Iterations
1. `covered` in `DressRound` and the `dressTheJar` guard -- criteria
   3/3. New test passes; without the `!covered` guard it fails ("Home
   baked 9 dresses under the editor"). Affected classes (StarJar,
   StarJarSave, DraftPages, SwipeBack, PageTapReturns, OnboardingAndHome)
   + MiraNoteTests: 272 run, 260 passed, 0 failed, 12 skipped.
   Save tap to editor gone, -JAR_STARS 300, 5 runs: before (guard
   removed) median 1665 ms; after median 1344 ms (10 runs); default
   seed 426 ms. What is left, from temporary timing logs: the page cut
   (`StarFace.paper`) takes 430-450 ms against 160 ms with the default
   seed, cause not isolated; and Home under the cover redraws after the
   Save, building `JarPile` for 307 stars (~35 ms) about 5 times.
   Follow-up, not this PR. Fresh-context review: DONE.
