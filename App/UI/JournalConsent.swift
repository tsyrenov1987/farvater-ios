import SwiftUI

#if ORDEN_CODE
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
            content.alert(L("journal_title"), isPresented: shown) {
                Button(L("journal_deny"), role: .cancel) { consent.set(false) }
                Button(L("journal_allow")) { consent.set(true) }
            } message: {
                Text([L("journal_what"), L("journal_never"), L("journal_where")].joined(separator: "\n\n"))
            }
        }

        private var shown: Binding<Bool> {
            Binding(
                get: { auto ? consent.answer == nil && JournalConsent.applies(sources) : consent.asking },
                set: { if !$0 && !auto { consent.asking = false } })
        }
    }

    /// The welcome screen's privacy line names the journal where there can be one.
    let welcomePrivacyKey = "welcome_privacy_orden"
#else
    extension View {
        func journalConsent(sources: [String]) -> some View { self }
    }

    let welcomePrivacyKey = "welcome_privacy"
#endif
