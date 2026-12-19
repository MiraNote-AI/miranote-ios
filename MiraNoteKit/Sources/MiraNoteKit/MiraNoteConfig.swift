import CoreGraphics
import Foundation

/// Product-level constants. Values that came out of explicit design
/// decisions reference the decision ID from
/// docs/specs/2026-06-10-ios-app-v1-design.md.
public enum MiraNoteConfig {
    /// D1: at most this many images can be added in one picking session.
    public static let maxImagesPerAdd = 3

    /// The page is a fixed-width column ("width locked", Meng 2026-07-08):
    /// it scrolls down without limit but never changes width, so a page
    /// looks the same on every device and exports exactly as edited.
    ///
    /// Everything that places or measures canvas content resolves to this
    /// one number. Three used to disagree -- content was authored around
    /// 360, the editor board was `device width - 44` (358 on a 402pt
    /// phone, less on smaller ones), and reading/export rendered a fixed
    /// 360 -- so the same page sat differently depending on where you
    /// looked at it.
    ///
    /// It fits every device the app supports: the narrowest is 375pt.
    public static let pageWidth: CGFloat = 360

    /// Backend addresses -- the single place every service URL comes from.
    /// The live ServiceContainer takes these as defaults and tests inject
    /// their own, so pointing the app at a different deployment (cloud,
    /// staging) means editing exactly this enum and nothing else.
    public enum Backend {
        /// Addresses a shipped beta build talks to, through the Cloudflare
        /// tunnel on the team Mac. They replace the old mDNS path, which
        /// needed the phone and the Mac on one Wi-Fi; the backends now bind
        /// loopback and the tunnel is the only way in.
        ///
        /// Named separately rather than only as the `#if` result so a test on
        /// any platform can assert them. On a test host the device branch is
        /// never compiled, and a wrong hostname would otherwise ship unseen.
        ///
        /// One label deep on purpose. Cloudflare's free Universal SSL signs
        /// `miranote.app` and `*.miranote.app` and nothing deeper, so
        /// `text.beta.miranote.app` fails the TLS handshake before a request
        /// is even sent. These are compiled into the shipped build, so
        /// changing one costs every tester a new install.
        public enum Beta {
            public static let text = URL(string: "https://beta-text.miranote.app")!
            public static let image = URL(string: "https://beta-image.miranote.app")!
            public static let chat = URL(string: "https://beta-chat.miranote.app")!
            public static let voice = URL(string: "https://beta-voice.miranote.app")!
            /// The photo trigger's photo-collections service (handoff 7.4).
            public static let collections = URL(string: "https://beta-collections.miranote.app")!
            /// The accounts service (api #95): sign-in and our tokens.
            public static let accounts = URL(string: "https://beta-accounts.miranote.app")!

            static let all = [text, image, chat, voice, collections, accounts]
        }

        /// Simulator builds and macOS test hosts reach the dev machine's own
        /// loopback (integration spec D5). They need the token too: the
        /// backends require it on loopback as well.
        private static func local(port: Int) -> URL {
            URL(string: "http://localhost:\(port)")!
        }

        /// text-clean-expand POC: /clean, /expand, /polish.
        public static let textBaseURL: URL = {
            #if targetEnvironment(simulator) || os(macOS)
            local(port: 8001)
            #else
            Beta.text
            #endif
        }()
        /// voice-to-text POC: /transcribe.
        public static let voiceBaseURL: URL = {
            #if targetEnvironment(simulator) || os(macOS)
            local(port: 8005)
            #else
            Beta.voice
            #endif
        }()
        /// chatbot POC: /chat.
        public static let chatBaseURL: URL = {
            #if targetEnvironment(simulator) || os(macOS)
            local(port: 8003)
            #else
            Beta.chat
            #endif
        }()
        /// image-generation POC: /generate, /cutout, /stylize, /border.
        public static let imageBaseURL: URL = {
            #if targetEnvironment(simulator) || os(macOS)
            local(port: 8002)
            #else
            Beta.image
            #endif
        }()

        /// photo-collections POC: /collections/compose, /collections/jobs/{id}.
        public static let collectionsBaseURL: URL = {
            #if targetEnvironment(simulator) || os(macOS)
            local(port: 8006)
            #else
            Beta.collections
            #endif
        }()

        /// The accounts service: Sign in with Apple and our tokens (api #95).
        /// `ACCOUNTS_BASE_URL` in Config/App.xcconfig (Secrets.xcconfig
        /// overrides it), read back out of Info.plist. nil when the build
        /// names none -- the default until the service is deployed -- and
        /// then the app asks no one to sign in: server AI runs on consent
        /// alone, as before sign-in existed.
        public static let accountsBaseURL: URL? = accountsURL(
            infoValue: Bundle.main.object(forInfoDictionaryKey: "AccountsBaseURL") as? String
        )

        /// An Info.plist value as the accounts address: nil for a missing,
        /// empty or unexpanded (`$(...)`) value, or one that is not an
        /// http(s) URL.
        static func accountsURL(infoValue value: String?) -> URL? {
            guard let value, !value.isEmpty, !value.hasPrefix("$("),
                  let url = URL(string: value), ["http", "https"].contains(url.scheme), url.host != nil
            else { return nil }
            return url
        }

        /// The beta bearer token, injected at build time from an untracked
        /// xcconfig and read back out of the app's Info.plist.
        ///
        /// Nil in unit tests, which run outside an app bundle, and nil in a
        /// build configured without one. Both then get 401s the app can
        /// explain, which is a better failure than refusing to launch. The
        /// unexpanded placeholder is treated as absent because that is what an
        /// Info.plist carries when the build setting was never defined.
        public static let betaToken: String? = {
            guard let value = Bundle.main.object(forInfoDictionaryKey: "BetaAPIToken") as? String,
                  !value.isEmpty,
                  !value.hasPrefix("$(")
            else { return nil }
            return value
        }()
    }

    /// Dictation's context upload (ios #309): whether each `/transcribe`
    /// carries the on-device lexicon, the learned corrections and the words
    /// before the caret. `MIRANOTE_DICTATION_CONTEXT_UPLOAD` in
    /// Config/App.xcconfig (NO in every configuration; Secrets.xcconfig can
    /// set YES for one build), read back out of Info.plist. Off, the request
    /// is the audio alone; the stores still learn on the phone.
    public enum Dictation {
        public static let uploadsContext = switchedOn(
            infoValue: Bundle.main.object(forInfoDictionaryKey: "DictationContextUpload") as? String
        )

        /// An Info.plist value as the switch: on only for YES (any case);
        /// NO, a missing, empty or unexpanded (`$(...)`) value is off.
        static func switchedOn(infoValue value: String?) -> Bool {
            value?.trimmingCharacters(in: .whitespaces).uppercased() == "YES"
        }
    }

    /// The paywall's links (Guideline 3.1.2).
    public enum Legal {
        /// Apple's standard license agreement, until MiraNote has its own.
        public static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
        /// "By sharing you agree to the community rules" (design.md 11,
        /// ios #317): MiraNote's own rules page (miranote-web
        /// `site/community`, live since 2026-12-19), with the no-tolerance
        /// line for objectionable content and abusive people that App Review
        /// 1.2 asks for.
        public static let communityRules = URL(string: "https://miranote.app/community")!
        /// The safety contact (design.md 11, Q15), shown in Settings > About
        /// where sharing exists (ios #322), on the web preview and in the policy.
        public static let safetyEmail = "safety@miranote.app"
        public static let safetyContact = URL(string: "mailto:\(safetyEmail)")!
        /// Must be live before the app is submitted (api #95 step 6).
        public static let privacy = URL(string: "https://miranote.app/privacy")!
        /// Apple's page for the writer's subscriptions: deleting the account
        /// does not cancel Plus (Guideline 5.1.1(v)).
        public static let manageSubscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!
    }
}
