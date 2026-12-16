# Run MiraNote on your iPhone

Two ways in, depending on who you are:

- **Testers** install from TestFlight. Nothing to build, no Wi-Fi
  requirement, no weekly ritual.
- **Developers** build to their own device from Xcode, which still needs
  the free-signing dance below.

Either way the app talks to the same backends, over public HTTPS through
a Cloudflare tunnel. The Wi-Fi-and-Bonjour path this file used to
describe is gone: the backends now bind loopback and the tunnel is the
only way in.

## How it fits together

- Every service URL comes from one place,
  `MiraNoteKit/Sources/MiraNoteKit/MiraNoteConfig.swift` (`Backend`).
  Device builds use the four tunnel hosts; simulator and macOS test
  hosts use `localhost`.

  | Service | Device | Simulator |
  | --- | --- | --- |
  | text | `https://beta-text.miranote.app` | `http://localhost:8001` |
  | image | `https://beta-image.miranote.app` | `http://localhost:8002` |
  | chat | `https://beta-chat.miranote.app` | `http://localhost:8003` |
  | voice | `https://beta-voice.miranote.app` | `http://localhost:8005` |

- **Every request needs a bearer token**, `/health` excepted. It is
  compiled into the build from an untracked file (next section), and a
  build without one reaches the server and is refused.
- The backends run on one Mac, bound to `127.0.0.1`, started by
  `miranote-api/scripts/start_backends.sh`. **Do not change that bind.**
  It is the whole security posture: the tunnel reaches them over
  loopback, and `0.0.0.0` would expose four services that spend API
  credits to every network the Mac ever joins.
- The tunnel is a launchd job on that Mac, so it comes back after a
  reboot on its own. `miranote-api/scripts/start_tunnel.sh` is the
  manual path.

## Build setup: the token (one time, required)

Without this your build compiles, installs, and then fails every AI
request. The build warns you, but only if you read it.

```bash
cd miranote-ios
cp Config/Secrets.xcconfig.example Config/Secrets.xcconfig
# then fill in BETA_API_TOKEN
```

`Config/Secrets.xcconfig` is gitignored and must stay that way. Ask
whoever runs the backends for the current token and take it out of band
-- not in a PR, an issue, or a chat channel.

Signing for TestFlight? Set `DEVELOPMENT_TEAM` in that same file to the
shared account's Team ID. Do not put it in `project.yml`: that file is
tracked, and `xcodegen generate` would reset your team on every run.
For an ordinary on-device debug build, leave it out -- the default free
personal team is already in `Config/App.xcconfig`.

If `xcodebuild` prints `warning: BETA_API_TOKEN is empty`, stop. That
build cannot talk to the backends.

## One-time phone setup for a developer build (~10 min)

0. Fresh clone? Generate the Xcode project first (it is gitignored):
   `brew install xcodegen` once, then `xcodegen generate`.
1. Plug your iPhone into your Mac. Trust the computer when asked.
   No prompt? Unlock the phone FIRST, then replug.
2. iPhone: Settings > Privacy & Security > Developer Mode > on
   (reboots the phone).
3. Xcode: open `MiraNote.xcodeproj`, Settings > Accounts > add your
   (free) Apple ID.
4. Target `MiraNote` > Signing & Capabilities: check "Automatically
   manage signing", pick your Personal Team. If the bundle id
   collides, append your name (e.g. `ai.miranote.app.meng`).
5. Product > Scheme > Edit Scheme > Run > Build Configuration:
   **Release**. Debug is noticeably less smooth.
6. Select your phone, press Run. First launch: iPhone Settings >
   General > VPN & Device Management > trust your developer
   certificate, then launch again.

The app no longer asks for Local Network permission. It does not use
the local network.

### Every week

Free signing expires after 7 days and the icon stops opening. Plug in,
press Run once. TestFlight builds do not have this problem; they expire
after 90 days instead.

## Share links on a device

A share link comes in two forms, and both open the join sheet.

- `miranote://s/<token>` is what the share page's "Open in MiraNote"
  button opens. It works in every build, free personal team included,
  with none of the steps below: the scheme is in `project.yml`.
- `https://share.miranote.app/s/<token>` is the universal link. Tapped
  in Messages or Notes, it opens the app only when the build carries the
  Associated Domains entitlement. Opened inside Safari on the share page
  itself it stays in Safari (Apple's rule), which is why the page has
  the button.

For the universal link:

1. The App ID `ai.miranote.app` on the paid team needs Associated
   Domains, next to Sign in with Apple, and its provisioning profiles
   regenerated after. The free personal team cannot have it: a build
   signed by that team leaves `MIRANOTE_ENTITLEMENTS` empty.
2. Set `MIRANOTE_ENTITLEMENTS` in `Config/Secrets.xcconfig`:
   - `App/Entitlements/MiraNote+Links.entitlements` for TestFlight.
     iOS reads the share host's universal-link file through Apple's
     CDN, not from our server.
   - `App/Entitlements/MiraNote+LinksDev.entitlements` for a
     development build (Run from Xcode). Its `?mode=developer` makes the
     phone read the file straight from `share.miranote.app`, without
     waiting for the CDN. Turn on iPhone Settings > Developer >
     Associated Domains Development first. Developer mode only applies
     to a development-signed app: never upload a build with this file.
3. Before the first TestFlight build with the entitlement, check that
   Apple's CDN serves the file:
   `curl -i https://app-site-association.cdn-apple.com/a/v1/share.miranote.app`
   must answer 200 with `W7U365VR4U.ai.miranote.app` in `appIDs` and
   `/s/*` in `components`. The CDN caches the file; an update can take
   days to show there.
4. Install, then long-press a share link in Notes. "Open in MiraNote"
   in the menu means iOS has made the association.

Moving the app to another team (an organization account) changes its
app id to `<new team id>.ai.miranote.app`. Add it to the accounts
service's `SHARE_APP_IDS`, next to the current one (miranote-api,
`poc/accounts/README.md`), and wait for Apple's CDN to serve it before
the first build signed by the new team, or that build's links open in
Safari.

## What the error messages mean

Each one names a different failure and a different fix. They are worth
reading literally rather than reporting as "the app is broken".

| On screen | What happened | Who fixes it |
| --- | --- | --- |
| "cannot get into the beta -- its access was never set up, or has since been replaced" | 401. The build has no token, or an old one | whoever built it: set `BETA_API_TOKEN`, rebuild, redistribute |
| "AI server is not running" | 502. Tunnel up, backends down | run `start_backends.sh` on the host Mac |
| "link to MiraNote's AI server is down" | 530. The tunnel is down, or its Mac is asleep or offline | check the host Mac; the launchd job restarts the tunnel itself |
| "sending requests faster than the beta allows" | 429. Our own per-token rate limit | wait about a minute |
| "Mira is busy right now" | 503 from the image service: its provider's quota or its queue is full | wait a moment and try again; if it lasts, the backend team checks the provider's quota |
| "sign-in service isn't answering" | 503 from the AI gate: it cannot reach the accounts service | try again shortly; if it lasts, check the accounts service on the host Mac |
| "Mira has paused this for now" | 503: the feature's daily cost budget is used up | wait until the time shown (00:00 UTC) |
| "AI server could not do that right now" | Any other 503, such as the Vision helper down, or a page from Cloudflare or the tunnel | try again; report it if it keeps happening |
| "picture took too long to make" | 504 from image generation. It ran past the server's own time budget (waiting for a slot, or a slow provider) | try again; report it if it keeps happening |
| "server took too long to answer" | 504 from any other service | try again; report it if it keeps happening |
| "took longer than the server allows" | Client timeout | try once more, then report it |
| "Couldn't reach MiraNote's AI server" | No answer at all | check your connection first, then whether the tunnel is up |

## Using it

- Text and chat answer in ~1-2s. Image generation takes ~15-40s on an
  idle host, and so does a cutout where you typed what to keep -- that
  one needs the big models on the Mac. The working bar means it IS
  working; do not retry-spam. There is deliberately no automatic retry,
  and concurrent generations are capped, so extra taps only queue.
- Turning a photo into a sticker without naming a subject is now
  near-instant: it runs on the phone (Apple Vision), never leaves the
  device, and works with the backend down.
- A generated sticker whose background could not be removed comes back
  with the background still on and says so, rather than failing. The
  picture is already paid for, so it is offered either way.
- The host Mac's spare CPU is the product's speed. Before a demo, quit
  video-meeting apps and stray dev servers -- a forgotten `--reload`
  uvicorn once tripled cutout times.
- Off the network the app still opens and existing pages stay readable
  and editable; most AI features fail. Turning a photo into a sticker
  is the exception -- see above.

## Zoom demo (mirror the real phone)

1. Phone plugged into the Mac via USB.
2. QuickTime Player > File > New Movie Recording > click the arrow next
   to the record button > Camera: your iPhone.
3. A live, lossless portrait mirror appears. Share THAT window.

The mirror is as smooth as the phone and does not depend on the network
or the backend. Plan narration around the slow features, or show those
from the pre-rendered film (`miranote-demo/final.mp4`) and do the fast
ones live.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Every AI feature says the build cannot get into the beta | The build has no token. `Config/Secrets.xcconfig`, then rebuild. This is the most common first-build failure. |
| `xcodegen generate` fails on a config file path | You are on an old checkout. `Config/App.xcconfig` is tracked and uses an optional include, so a missing secrets file is fine. |
| Your signing team keeps reverting | You set it in `project.yml`. Put it in `Config/Secrets.xcconfig` instead. |
| Health check from a phone browser | `https://beta-text.miranote.app/health` needs no token and should return JSON. If that fails, the tunnel or the backend is down, not your build. |
| App icon won't open after a while | Free signature expired. Plug in, Run once. |
| First image op after a restart is slow | Cold model load on the host. The second call is fast. |
