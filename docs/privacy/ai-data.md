# What leaves the device for AI

Source for the in-app "How Mira uses AI" sheet (iOS #151, App Store Review
Guideline 5.1.2(i)) and the App Store privacy label, kept in line with the
privacy policy (miranote.app/privacy, miranote-web `site/privacy/index.html`).

Checked 2026-12-18 for voice dictation (api #190) against miranote-api `dev`
(50c374d: `poc/voice-to-text/main.py`, `funasr_client.py`, `user_context.py`
and `poc/stt-funasr/service.py`), miranote-ios `dev` (17db2e5a: the context
upload switch in `Config/App.xcconfig`, `TranscriptionContext`) and the
privacy policy as miranote-web #17, #18 (the recording only) and #19 (United
States, logs up to 90 days) change it. The beta moved to
`TRANSCRIBE_ENGINE=funasr` that day, with a 40 s timeout; both come from the
team, and the beta's `.env` files were not read. Where the speech-to-text
service runs and what its host keeps were confirmed by the host owner on
2026-12-19; that host was not inspected.

The other rows were checked 2026-12-16 (iOS #336) against the privacy policy
on miranote-web `dev` (a169cf1), miranote-ios `dev` (e76cd60) and
miranote-api `dev` (c486980): the services' code defaults and `.env.example`
files. The beta host then ran api 361b3a8 (on api `dev`, 2026-12-12); its own
`.env` files were not read. Which models the beta uses comes from its startup
log lines, quoted in the miranote-web #13 review. Where the policy at a169cf1
says more than the code (it calls a selection's context "a little of the text
around them"), this file follows the code. The photo memories rows were
checked 2026-12-05 against miranote-ios #294 (repeat themes) and
miranote-api `dev` (2cfc9e1, with api #146).

Every request goes from the app to our server first (`beta-*.miranote.app`,
a Cloudflare tunnel to the team Mac in the United States, bearer token), and
from there to the provider. The app asks for consent (`AIConsent`) before any
of the rows below except photo memories, which has its own switch (iOS #172).

## Data table

| Feature (app) | Sent from the phone | Server endpoint | Third party that receives it | Model | Region |
| --- | --- | --- | --- | --- | --- |
| Clean / Expand / Polish / Shorten / Rewrite (the Rewrite row, Mira, Go in the chat box while writing) | The block's words. With words selected (iOS #238; Clean, Expand and Rewrite), the selected words and the block's text before and after them, up to 4,000 characters on each side (`TextSurroundings.sideLimit`, api `SELECTION_SIDE_CAP`). For Rewrite, the instruction the writer typed (up to 500 characters) | text `/clean`, `/expand`, `/polish`, `/shorten`, `/rewrite` | DeepSeek | `deepseek-chat` (code default; env `LLM_MODEL`) | China |
| Mira chat (chat screen and canvas strip) | The message, up to 8 matching pages (600 characters each), the page being edited (element list, text, colors, and a rendered image of the page) | chat `/chat` | DeepSeek (text). The page image goes to Google Vertex AI `/describe` only when Mira looks at the page; picture tools call the image rows below | `deepseek-chat` (code default) | China |
| Voice dictation (canvas, chat, text) | The recording (m4a) alone. The `context` field (iOS #309, `TranscriptionContext`) is off in every configuration (`MIRANOTE_DICTATION_CONTEXT_UPLOAD = NO`, `Config/App.xcconfig`); switched on, it would add up to 500 hotwords (the words earlier dictations were corrected to, then words from the writer's own pages), up to 100 correction pairs, and up to 300 characters of the page before the caret | voice `/transcribe` | Our own speech-to-text service (`TRANSCRIBE_ENGINE=funasr` on the beta, api #155 and #190): `poc/stt-funasr`, an open model we run ourselves, reached at `beta-stt.miranote.app` (a Cloudflare tunnel). Our server sends it the recording as it arrived; its text is final, no correction pass. If it fails or does not answer within `STT_FUNASR_TIMEOUT` (code default 25 s, 40 s on the beta), Whisper `medium` on our server writes the recording down and that text alone goes to DeepSeek for the correction pass (voice `main.py`, `engine == "whisper"`). With the context upload on, our server would also forward up to 500 hotwords (correction targets first; the pairs stay on our server) and the 300 characters (`user_context.py`), and Whisper would take up to 40 of the hotwords as its prompt; the consent row and the policy would then have to say so | `Qwen/Qwen3-ASR-1.7B`. Fallback: Whisper `medium`, then `deepseek-flash` (`LLM_MODEL`, the beta's startup line) | Speech-to-text service: United States (a team member's Mac for now, moving to the cloud before external testing). Fallback: United States (Whisper on our server), then China (DeepSeek) |
| Stickers, backgrounds, pictures | The prompt | image `/generate` | Alibaba Cloud (DashScope) | `qwen3.8-flash` (prompt expansion), `z-image-turbo` (image) | China (Beijing) |
| Photo / sticker AI edits (restyle, "make it ...") | The image and the instruction | image `/stylize` | Google Vertex AI | `gemini-3.1-flash-lite-image` | Vertex `global` endpoint |
| Cutout of a named object | The image and the object's name | image `/cutout?prompt=` | Google Vertex AI (finds the box); GroundingDINO and SAM run on the Mac | `gemini-3.1-flash-lite` | Vertex `global` |
| Photo description (placing a photo on a page, photos in chat) | The photo | image `/describe` | Google Vertex AI | `gemini-2.5-flash` | Vertex `global` |
| Photo memories (beta, TestFlight opt-in, iOS #172): moments of the last two months | Up to 10 photos per moment, with time, rough place and on-device labels | collections `/collections/compose` | Alibaba Cloud (DashScope) | Calls A and C `qwen3.7-flash` (env `LLM_MODEL`), call B `qwen3.8-flash` (env `PHOTO_CALL_B_MODEL`) | China (Beijing) |
| Photo memories: repeat themes (iOS #294) | Up to 20 photos at a time from about four months back onward; see the table below | collections `/collections/rounds/1`, `/collections/rounds/2`, `/collections/rounds/shorten`, `/collections/compose` with `mode=repeat` | Alibaba Cloud (DashScope) | Rounds and calls A and C `qwen3.7-flash` (env `LLM_MODEL`), call B `qwen3.8-flash` | China (Beijing) |

### Photo memories: repeat themes

Repeat themes find kinds of photos that keep coming back over many days,
among the photos taken since about four months before the first run, and
push one of them after every few of the other memories. Same switch
and same server as the row above. Every photo is resized and stripped of its
metadata (`UploadImage.prepare`) before it is sent.

| Call | When | Sent from the phone | Server endpoint | Model |
| --- | --- | --- | --- | --- |
| Round 1: name a group of similar photos and how to split it | Overnight while the phone charges (background task, see App behavior), and on app open | Up to 20 photos of the group at 336 px; for the group and its parts a time summary (number of days, main part of the day, hour range, weekday or weekend) and a count of distinct places (no place names, no coordinates); up to 8 on-device labels per photo | `/collections/rounds/1` | `qwen3.7-flash` (`LLM_MODEL`) |
| Shorten: shorter names | After round 1, when a name is too long | Theme names only, no photos | `/collections/rounds/shorten` | `qwen3.7-flash` (`LLM_MODEL`) |
| Round 2: check the photos of a push | When pushes are planned (app open) | Up to 15 photos at 336 px; for themes tied to an occasion, each photo's part of the day, hour and whether it was taken at a place the theme knows (yes or no); the names of themes pushed in the last 60 days (up to 20) and of blocked themes (up to 50) | `/collections/rounds/2` | `qwen3.7-flash` (`LLM_MODEL`) |
| Repeat push: write the memory | When pushes are planned (app open) | 5-9 photos at upload size, each photo's local time and on-device labels; no place | `/collections/compose` with `mode=repeat` | Calls A and C `qwen3.7-flash` (`LLM_MODEL`), call B `qwen3.8-flash` |

Not sent (runs on the phone): plain background removal (Vision), the sticker
outline (`StickerEdge`), photo filters, the library search that picks which
pages go with a chat message, the star jar's stars (a strip of each page's
own pixels, iOS #206; the app no longer asks `/mood`). The server's `/border` outline path is not used
by the shipped build (`localOutline: true`).

Not wired to a backend: `StickerGenerationService` and `StyleTransferService`
are mocks in the live container.

Possible engine switches on the server, not what the beta runs today:

- Voice `TRANSCRIBE_ENGINE=whisper` (the code default): the audio stays on
  the Mac (Whisper `medium`) and only then is the transcript sent for
  correction, to `LLM_BASE_URL` / `LLM_MODEL` (code default Alibaba
  DashScope `qwen3.5-flash`; the beta's startup line names DeepSeek
  `deepseek-flash`). This is also the funasr engine's fallback.
- Voice `TRANSCRIBE_ENGINE=yanyi` (the beta until 2026-12-18, iOS #336):
  our server re-encodes the audio to 16 kHz mono and sends it to YanYi, a
  hosted speech-to-text service whose text is final; no context, no
  correction pass. Going back to it means the Voice typing row and the
  policy name YanYi again, with its operator and country.
- Image `IMAGE_MODEL` / `STYLE_MODEL` roll back to other Gemini models; text
  and chat `LLM_BASE_URL` can point at Gemini or OpenAI.

Any such switch changes this table and the in-app Details list.

## What our server keeps

The privacy policy's "What our server keeps and for how long" has the same
rows.

- Text, voice, image: words, recordings and photos are not stored. Requests
  are handled in memory; the voice and Vision paths use temporary files
  deleted when the request ends (voice `main.py` deletes the upload in a
  `finally`). Our speech-to-text service keeps nothing either: each request
  decodes in a temporary folder removed when it ends, and hotwords and page
  text, sent only with the context upload, are used for that request only
  and never logged (`poc/stt-funasr/service.py`); voice `main.py` logs only
  their counts. What the service logs keep is below.
- Chat: the conversation is kept in memory for `SESSION_TTL_SECONDS`
  (default 3600 s) after its last message, so follow-ups have context. Not on
  disk; a restart drops it.
- Photo memories: a job and its result stay in memory for
  `PHOTO_JOB_TTL_SECONDS` (default 3600 s). The compose log, one JSON line per
  job holding the model's text about the photos, is kept 7 days
  (`logclean.py`). Repeat themes' round replies (rounds 1 and 2, shorten)
  go to the same log, one line per call with the model's reply and the
  photo numbers, and are purged with it after 7 days. No image bytes are
  logged.
- Service logs (`logs/beta/<name>-service.log` on the beta Mac), up to 90
  days:
  - uvicorn's access line for each request: the IP address the request came
    from (uvicorn takes it from cloudflared's forwarded header on loopback),
    the route with its query string, and the status. So the image service's
    lines carry the instruction typed for a photo edit (`/stylize?prompt=`),
    a named cutout's object name (`/cutout?prompt=`) and Mira's question
    when it looks at a page or photo (`/describe?prompt=`);
  - the services' own lines: request sizes and errors, and for a named
    cutout the box where the object was found;
  - no page text, photo or audio.
- Log retention (api #161 and #163, `scripts/launchd/rotate_logs.sh`, run
  daily at 04:00 by `ai.miranote.beta-logrotate`): a log is rotated at 10 MB
  or once its lines are 30 days old, healthy `GET /health` lines are left
  out, and every rotated generation is deleted before it is 90 days old. The
  beta checkout (361b3a8) has this script; whether its launchd job is
  installed on the host was not checked here.
- Speech-to-text service host (a team member's Mac in the United States, as
  its owner confirmed on 2026-12-19): it keeps no recording or text, and its
  log holds request lines only (source 127.0.0.1, path, status), cut at 90
  days.

What the providers keep is summarized in the policy's provider bullets
(DeepSeek, Alibaba Cloud Model Studio's Beijing region, Google Vertex AI).
DeepSeek gets a voice dictation's text only when our speech-to-text service
does not answer. Our speech-to-text service is ours, not a provider: it runs
in the United States, on a team member's Mac for now, and moves to the
cloud before external testing.

## Shared collections (arrives with sign-in)

Not an AI feature, and not in the beta yet (MiraNote-AI/.github#44). It is
the one place a user's content is stored on our servers. The privacy
policy's "Shared collections" section is the full text; in short:

- **What is copied.** When a page is added to a shared collection, the app
  sends a copy of its text, photos, stickers, backdrop, voice clips and a
  rendered image of the page (`SharedPageCopier`). Photos are re-encoded
  with their metadata removed, location included (`SharedMediaCleaning`);
  the AI's descriptions of photos are left out. The display name and
  memberships are stored too. Sharing itself sends nothing to an AI
  provider.
- **Where.** In the United States: pages, memberships and display names in
  a Neon database (AWS us-east-1); photos, voice clips and page images in
  Cloudflare R2 under its US jurisdiction; the sharing API behind Cloudflare.
- **How long.** Until the page's author or the collection's owner deletes
  it, the author leaves or is removed, or the owner deletes the collection.
  The rows go at once and the files within about an hour; files an Update
  stops using go within about 7 days; database backups age out within 30
  days; reports are kept 1 year. Deleting the account removes everything
  the user added within about an hour.
- **AI later.** On a page made together (arrives later), any member's Mira
  request sends that page, with what other members added, to the providers
  above.

## App behavior (iOS #151)

- The consent sheet shows right before the first action that would send any
  of the above, never at launch. Continue is stored
  (`miranote.ai.consent`); Not now cancels that action only and the next AI
  action asks again.
- A cancelled action says why: "Mira needs your OK to use AI. You can turn
  it on in Settings." Dictation asks before the mic starts; Mira turns and
  sticker making ask before their time limits start.
- Background work never shows the sheet: photo descriptions are simply not
  requested without consent.
- Settings > AI & privacy repeats the explanation and holds "Stop sending to
  AI" (withdraws; the sheet shows again),
  or "Turn on AI features" (shows the sheet) while consent is not given.
- Photo memories keep their own confirmation and switch; the AI sheet does
  not ask again for them, and "Stop sending to AI" does not turn them off.
- Repeat themes also run an overnight background task (`BGProcessingTask`
  `app.miranote.photo-trigger.themes`, only while the phone is charging and
  online, up to about 4 minutes a run). It reads new photos on the phone and
  may send round-1 requests without the app being opened. It runs only where
  photo memories may run (a development build, or TestFlight with the switch
  on), never on an App Store build; turning the switch off stops a run.

## For the App Store privacy label

### The beta as it is

- **Data types** that leave the device for the features above: User Content
  (Other User Content: page text, chat messages, typed instructions),
  Photos or Videos, and Audio Data. Coarse Location is sent only by photo
  memories, which never run in an App Store build.
- **Purpose:** App Functionality. Not used for tracking.
- **Linked:** there is no account; every copy uses one shared beta token, so
  nothing is tied to a name, email or Apple ID. The service logs do keep
  each request's IP address for up to 90 days (What our server keeps).
  Decide whether that makes these rows "linked to you" before the label is
  submitted.

### With sign-in and sharing

Design 10.3 (MiraNote-AI/.github#44), on top of the accounts design 7.3
(miranote-api `docs/specs/2026-11-06-accounts-and-subscriptions-design.md`,
which also declares Purchase History, Product Interaction and the AI rows).
Every row below is **linked to the user**, for **App Functionality**, and
**not used for tracking**:

| Apple data type | Why |
| --- | --- |
| Contact Info > Name | Display name (users may type a real name) |
| User Content > Photos or Videos | Shared photos and page images |
| User Content > Audio Data | Shared voice clips |
| User Content > Other User Content | Shared page text; report notes |
| Identifiers > User ID | Our user id and Apple's user identifier (accounts 7.3) |
