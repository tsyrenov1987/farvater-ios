import SwiftUI

#if ORDEN_JOURNAL  // off since 16.11.2026 (App Store 5.4): never defined
    /// The person's answer to the journal question (`Journal`). The app's own defaults hold it, so a reinstall asks
    /// again; the shared keychain gets a copy for the tunnel, and a no drops the events still waiting there.
    @Observable final class JournalConsent {
        static let shared = JournalConsent()
        private static let key = "journal_consent"

        /// nil until the person answered.
        private(set) var answer: Bool?
        /// The question asked again from Catalogues.
        var asking = false

        private init() {
            let d = UserDefaults.standard
            answer = d.object(forKey: Self.key) == nil ? nil : d.bool(forKey: Self.key)
            // The keychain outlives a reinstall: a fresh install has answered nothing yet.
            if JournalStore.consent != answer { JournalStore.consent = answer }
            if answer != true { JournalStore.events = [] }
        }

        func set(_ yes: Bool) {
            UserDefaults.standard.set(yes, forKey: Self.key)
            answer = yes
            asking = false
            JournalStore.consent = yes
            if !yes { JournalStore.events = [] }
        }

        /// Whether the catalogues `sources` have a journal to consent to: only when all of them are Orden's.
        static func applies(_ sources: [String]) -> Bool { JournalEvents.auth(sources) != nil }
    }

    extension View {
        /// The question before an Orden subscription's journal keeps anything: what goes, what never goes, to whom
        /// and for how long. It comes by itself once the catalogues are Orden's and nothing was answered; an alert
        /// takes an answer, so leaving it is not a yes.
        func journalConsent(sources: [String]) -> some View {
            modifier(JournalQuestion(auto: true, sources: sources))
        }

        /// The same question, asked again when `JournalConsent.asking` (Catalogues).
        func journalConsentAgain() -> some View {
            modifier(JournalQuestion(auto: false, sources: []))
        }
    }

    private struct JournalQuestion: ViewModifier {
        let auto: Bool
        let sources: [String]
        @State private var consent = JournalConsent.shared

        func body(content: Content) -> some View {
            content.alert(J("title"), isPresented: shown) {
                Button(J("deny"), role: .cancel) { consent.set(false) }
                Button(J("allow")) { consent.set(true) }
            } message: {
                Text([J("what"), J("never"), J("where")].joined(separator: "\n\n"))
            }
        }

        private var shown: Binding<Bool> {
            Binding(
                get: { auto ? consent.answer == nil && JournalConsent.applies(sources) : consent.asking },
                set: { if !$0 && !auto { consent.asking = false } })
        }
    }

    /// The welcome screen's privacy line names the journal where there can be one.
    var welcomePrivacy: String { J("welcome") }

    /// The journal's words, in the app's language. They live here and not in Localizable.xcstrings, so the App Store
    /// build, which has no journal, carries no word of it either.
    func J(_ key: String) -> String {
        (Bundle.main.preferredLocalizations.first == "ru" ? journalRu : journalEn)[key] ?? key
    }

    private let journalEn = [
        "title": "Connection journal for Orden",
        "what": "So that Orden’s support can see how your connection works, Farvater can send Orden a technical journal: when the tunnel came up or failed to, which path (Orden server and protocol) carried traffic and how many bytes went through each, when a path was blocked and how, the network type (Wi-Fi or mobile) and, if the tunnel crashed, where in its code. The journal is tied to your Orden subscription code.",
        "never": "Never sent: the sites and addresses you open, the contents of your traffic, which Wi-Fi you are on, your contacts or location.",
        "where": "The journal goes only to Orden, a service of the same owner as Farvater. It is not sold or shared with anyone, and is kept for 30 days. Saying no limits nothing. You can change your answer in Catalogues at any time.",
        "allow": "Allow",
        "deny": "Don’t send",
        "row_on": "Journal for Orden: on",
        "row_off": "Journal for Orden: off",
        "welcome": "No account, no analytics: receipts stay on this iPhone. Only with an Orden subscription, and only if you allow it, a connection journal goes to Orden. Each time you connect, a 256 KiB test file is downloaded through your path to prove delivery.",
    ]

    private let journalRu = [
        "title": "Журнал подключения для Orden",
        "what": "Чтобы поддержка Orden видела, как работает ваше подключение, Farvater может отправлять в Orden технический журнал: когда туннель поднялся или не смог, какой путь (сервер Orden и протокол) вёл трафик и сколько байт прошло через каждый, когда путь блокировался и как, тип сети (Wi-Fi или мобильная), а если туннель упал, то в каком месте его кода. Журнал привязан к коду вашей подписки Orden.",
        "never": "Никогда не отправляются: сайты и адреса, которые вы открываете, содержимое трафика, к какой Wi-Fi-сети вы подключены, ваши контакты и местоположение.",
        "where": "Журнал уходит только в Orden — сервис того же владельца, что и Farvater. Он не продаётся и никому не передаётся, хранится 30 дней. Отказ ничего не ограничивает. Изменить решение можно в «Каталогах» в любой момент.",
        "allow": "Разрешить",
        "deny": "Не отправлять",
        "row_on": "Журнал для Orden: включён",
        "row_off": "Журнал для Orden: выключен",
        "welcome": "Ни аккаунта, ни аналитики: квитанции хранятся только на этом iPhone. Только с подпиской Orden и только если вы разрешите, в Orden уходит журнал подключения. При каждом подключении через ваш путь скачивается тестовый файл 256 КиБ — так проверяется доставка.",
    ]
#else
    extension View {
        func journalConsent(sources: [String]) -> some View { self }
    }

    var welcomePrivacy: String { L("welcome_privacy") }
#endif
