import Foundation
import Testing

@testable import Farvater

/// The one-tap link from Orden's bot and site (myorden.ru/fv on an iPhone) carries the code in `c`.
struct ImportLinkTests {
    @Test func codeFromLink() {
        #expect(RootView.linkedCode(URL(string: "farvater://import?c=ORDEN-ABCDE-12345")!) == "ORDEN-ABCDE-12345")
        #expect(RootView.linkedCode(URL(string: "farvater://import?c=%20ORDEN-ABCDE-12345%20")!) == "ORDEN-ABCDE-12345")
        #expect(RootView.linkedCode(URL(string: "farvater://import")!) == nil)
        #expect(RootView.linkedCode(URL(string: "farvater://import?c=")!) == nil)
    }
}
