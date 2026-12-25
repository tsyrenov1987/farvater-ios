import SwiftUI

/// The way to the provider's support. A person who once said no to the journal is asked again on the way to Orden's:
/// without it support sees nothing of what breaks. Whatever the answer, the chat opens.
struct SupportRow: View {
    let url: URL
    @State private var asking = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) {
            #if ORDEN_CODE
                if JournalConsent.shared.answer == false, SupportLink.isOrden(url) {
                    asking = true
                    return
                }
            #endif
            openURL(url)
        }
        #if ORDEN_CODE
            .alert(J("title"), isPresented: $asking) {
                Button(J("deny"), role: .cancel) { openURL(url) }
                Button(J("allow")) {
                    JournalConsent.shared.set(true)
                    openURL(url)
                }
            } message: {
                Text([J("for_support"), J("what"), J("never"), J("where")].joined(separator: "\n\n"))
            }
        #endif
    }
}

#if ORDEN_CODE
    /// The person's answer to the journal question (`Journal`). The app's own defaults hold it, so a reinstall asks
    /// again; the shared keychain gets a copy for the tunnel, and a no drops the events still waiting there.
    @Observable final class JournalConsent {
        static let shared = JournalConsent()
        private static let key = "journal_consent"

        /// nil until the person answered.
        private(set) var answer: Bool?
        /// The question asked again from Account.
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

        /// The same question, asked again when `JournalConsent.asking` (Account).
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

    /// The journal's words, in the app's language, kept beside the only screens that use them.
    func J(_ key: String) -> String {
        (Bundle.main.preferredLocalizations.first == "ru" ? journalRu : journalEn)[key] ?? key
    }

    private let journalEn = [
        "title": "Connection journal for Orden",
        "for_support": "You are writing to support. With the journal they can see where the connection breaks and answer sooner.",
        "what": "So that Orden’s support can see how your connection works, Farvater One can send Orden a technical journal: when the tunnel came up or failed to, which route (Orden server and protocol) carried traffic and how many bytes went through each, when a route was blocked and how, the network type (Wi-Fi or mobile) and, if the tunnel crashed, where in its code. The journal is tied to your Orden subscription code.",
        "never": "Never sent: the sites and addresses you open, the contents of your traffic, which Wi-Fi you are on, your contacts or location.",
        "where": "The journal goes only to Orden, a service of the same owner as Farvater One. It is not sold or shared with anyone, and is kept for 30 days. Saying no limits nothing. You can change your answer at any time in More, under Help.",
        "allow": "Allow",
        "deny": "Don’t send",
        "row_on": "Journal for Orden: on",
        "row_off": "Journal for Orden: off",
    ]

    private let journalRu = [
        "title": "Журнал подключения для Orden",
        "for_support": "Вы пишете в поддержку. С журналом специалист увидит, где рвётся связь, и ответит быстрее.",
        "what": "Чтобы поддержка Orden могла разобраться, если связь плохая, Farvater One может отправлять ей технический журнал. В нём: когда VPN включился или не смог, какой путь (сервер Orden и протокол) вёз трафик и сколько через него прошло, когда и как путь блокировали, тип сети (Wi-Fi или мобильная), а если туннель упал, то в каком месте кода. Журнал привязан к коду вашей подписки Orden.",
        "never": "Что в журнал не попадает никогда: сайты и адреса, которые вы открываете, содержимое трафика, имя вашей сети Wi-Fi, контакты и местоположение.",
        "where": "Журнал получает только Orden, у него тот же владелец, что и у Farvater One. Журнал никому не продаётся и не передаётся, хранится 30 дней. Если откажетесь, всё будет работать так же. Ответ можно поменять в любой момент: «Ещё», раздел «Помощь».",
        "allow": "Разрешить",
        "deny": "Не отправлять",
        "row_on": "Журнал для Orden: включён",
        "row_off": "Журнал для Orden: выключен",
    ]
#else
    extension View {
        func journalConsent(sources: [String]) -> some View { self }
    }
#endif
