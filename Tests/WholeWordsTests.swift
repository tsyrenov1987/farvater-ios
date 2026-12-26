import SwiftUI
import Testing

@testable import Farvater

@MainActor struct WholeWordsTests {
    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, .accessibility5)).sizeThatFits(in: .init(width: width, height: 10_000)).height
    }

    /// The home screen's column on an iPhone SE is 335 points wide.
    @Test func aLongWordStaysOnOneLine() {
        let line = height(Text(verbatim: "а").fv(.headline), width: 335)
        // As plain text the word breaks in two.
        #expect(height(Text(verbatim: "подключено").fv(.headline), width: 335) > line * 1.5)
        #expect(height(WholeWords("подключено", .headline), width: 335) <= line)
        // A word with room keeps the person's size.
        #expect(height(WholeWords("а", .headline), width: 335) == line)
    }

    @Test func sizesGoDownFromThePersonsOwn() {
        #expect(WholeWords.sizes(.accessibility2) == [.accessibility2, .accessibility1, .xxxLarge, .xxLarge, .xLarge, .large])
    }
}
