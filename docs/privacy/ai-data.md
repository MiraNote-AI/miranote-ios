# What leaves the device for AI

Source for the privacy policy, the App Store privacy label and the in-app
"How Mira uses AI" sheet (iOS #151, App Store Review Guideline 5.1.2(i)).
Checked 2026-11-11 against miranote-ios `dev` (49a3ad4) and miranote-api
`dev` (ee9f7cb): the services' code defaults and `.env.example` files. The
running beta reads its own `.env` files on the team Mac, which were not
checked; confirm the model lines there before publishing. The photo memories
rows were checked again 2026-12-05 against miranote-ios #294 (repeat themes)
and miranote-api `dev` (2cfc9e1, with api #146).

Every request goes from the app to our server first (`beta-*.miranote.app`,
a Cloudflare tunnel to the team Mac, bearer token), and from there to the
provider. The app asks for consent (`AIConsent`) before any of the rows below
except photo memories, which has its own switch (iOS #172).

## Data table

| Feature (app) | Sent from the phone | Server endpoint | Third party that receives it | Model | Region |
| --- | --- | --- | --- | --- | --- |
| Clean / Expand / Polish / Shorten | The block's words | text `/clean`, `/expand`, `/polish`, `/shorten` | DeepSeek | `deepseek-chat` (code default; env `LLM_MODEL`) | China |
| Mira chat (chat screen and canvas strip) | The message, up to 8 matching pages (600 characters each), the page being edited (element list, text, colors, and a rendered image of the page) | chat `/chat` | DeepSeek (text). The page image goes to Google Vertex AI `/describe` only when Mira looks at the page; picture tools call the image rows below | `deepseek-chat` (code default) | China |
| Voice dictation (canvas, chat, text) | The recording (m4a) | voice `/transcribe` | None for the audio: Whisper runs on our Mac. The transcript goes to Alibaba Cloud (DashScope) for correction | Whisper `medium` on the Mac; correction `qwen3.5-flash` | Audio: our Mac. Text: China (Beijing) |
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

Possible engine switches on the server, not the default: voice
`TRANSCRIBE_ENGINE=yanyi` sends the audio to the hosted YanYi API; image
`IMAGE_MODEL` / `STYLE_MODEL` roll back to other Gemini models; text and chat
`LLM_BASE_URL` can point at Gemini or OpenAI. Any such switch changes this
table and the in-app Details list.

## What our server keeps

- Text, voice, image: nothing is written to disk. Requests are handled
  in memory; the voice and Vision paths use temporary files deleted after the
  request.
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
- Service logs (`logs/beta/*.log`, never rotated): request sizes and errors;
  the image service also logs the object name of a named cutout and the
  detector's raw box answer. No page text, photo or audio is logged.

What the providers keep is governed by their own API terms (DeepSeek,
Alibaba Cloud Model Studio, Google Vertex AI); not reviewed here.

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
  not ask again for them.
- Repeat themes also run an overnight background task (`BGProcessingTask`
  `app.miranote.photo-trigger.themes`, only while the phone is charging and
  online, up to about 4 minutes a run). It reads new photos on the phone and
  may send round-1 requests without the app being opened. It runs only where
  photo memories may run (a development build, or TestFlight with the switch
  on), never on an App Store build; turning the switch off stops a run.

## For the App Store privacy label

Data types that leave the device for the features above: User Content
(other user content: page text, chat messages), Photos or Videos, Audio Data,
and coarse Location (photo memories only). Purpose: App Functionality. Not
linked to identity (no account; a shared beta token), not used for tracking.
