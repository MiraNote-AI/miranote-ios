# A crowded jar's Save starts its fold at once

Refs #264 (QA pass 2026-12-01, item 3). Follow-up to #269, whose
branch this one starts from.

**Goal:** With `-JAR_STARS 300`, Save to fold start within about 100 ms
of the default seed's, with no visual change.

## Acceptance criteria

1. With `-JAR_STARS 300`, Home does not draw its header jar while the
   editor is over it, and the fold's first frame draws the pile from its
   still (StarJarUITests
   testACrowdedJarsFoldStartsWithoutDrawingItsStars, which fails with
   each of the three changes below undone).
2. The still and the live stars still look like the pile drawn star by
   star (JarPileStillTests).
3. Save to fold start with `-JAR_STARS 300` and with the default seed,
   before and after, at least 5 runs each (recorded below; the ~100 ms
   target is a measurement, not a gate).
4. Existing jar and fold tests still pass (StarJarUITests,
   StarJarSaveUITests, DraftPages, SwipeBack, PageTapReturns,
   OnboardingAndHome; MiraNoteTests).

## Causes (profiled: os_log marks and Time Profiler, simulator)

After #269, Save to the fold's first frame with 300 stars was about
1.2 s against 0.24 s with the default seed. The page cut itself took
the same ~230 ms either way. The rest, all on the main thread:

- (a) What #269 saw as a slow page cut was the time before the cut
  started: filing the page redraws Home under the editor. Building its
  `JarPile` took 65-130 ms, almost all of it `StarFace.cached` looking on
  disk, every time, for the dresses of 300 stars that have none. Then
  the header jar's Canvas drew 300 stars, each with its shadow, and the
  commit of that frame held the main thread about 255 ms.
- (b) Home rebuilt the pile and redrew the header jar on every change of
  its own (the Save, the cover closing, the fold's start and landing):
  JarPile is not Equatable, so SwiftUI could not tell the jar was the
  same.
- (c) Found on the way: the fold's first frames drew the pile star by
  star, because its still was made in a `.task` after the first frame;
  and `ImageRenderer`'s image is only drawn when first read, so the
  first frame that used the still waited about 200 ms for it.

## Decisions

- `StarFace.cached` remembers pages with no dress on disk until a dress
  is kept (`undressed`); only `keep` writes dress files.
- `JarPile` is Equatable (same star ids, same dress images); `HeaderJar`
  is Equatable on its pile and keeps what it drew while `covered`.
- The fold's still is drawn while the page is cut (`SaveFold.still`,
  started with `async let` next to `StarFace.paper`) and read off the
  main actor into a plain bitmap (`JarPile.still`); HomeFlow hands it to
  the fold through Home (`arrivingStill`), as it does the page. The fold
  draws it again only for another pile.
- Not done: rendering the still into a CPU bitmap (60 ms, but up to 29/255
  off the GPU drawing: a visual change); drawing fewer stars live during
  the fold (its smoothness, not its start).
- DEBUG probe: `coveredDraws` (header jar drawn under a cover) and
  `foldFirstStill`.

## Measured (iPhone 17 Pro simulator, iOS 26.3)

XCUITest: Save tap to the editor gone, polled (as in #269). In app: Save
to the fold taking over (`closeEditor`) and to its first frame committed
(temporary os_log marks, not committed). 5 runs each.

| Build | XCUITest median | Fold start | First frame |
|---|---|---|---|
| #269, 300 stars | 1330 | 477 | 1196 |
| #269, default seed | 455 | 170 | 242 |
| This, 300 stars | 578 | 251 | 358 |
| This, default seed | 412 | 134 | 186 |

300 stars now come within 120-170 ms of the default seed, not 100:
what is left is the simulator's GPU drawing the still of 300 shadowed
stars once (about 200 ms, mostly hidden behind the cut) and the stars
drawn live as the star lands.

## Iterations
1. Negative dress cache, Equatable pile and header jar frozen under a
   cover, still ready before the first frame and drawn off the main
   actor -- criteria 4/4 (criterion 3 recorded; the ~100 ms target is
   not fully met). Affected classes + MiraNoteTests: 273 run, 261
   passed, 0 failed, 12 skipped.
   New test passes; it fails with the cover freeze removed (2 covered
   draws), with the jar's equality removed (4) and without the ready
   still (first frame star by star).
