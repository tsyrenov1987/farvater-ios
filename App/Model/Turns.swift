/// Work on one thing that has to be done one piece at a time, in the order asked, and the person's newest wish about it:
/// a piece begun for an older one asks between its steps whether it still stands.
@MainActor
final class Turns {
    private var last: Task<Void, Never>?
    private(set) var newest = 0

    /// The person asked for something new: what was asked before no longer stands.
    @discardableResult func wish() -> Int {
        newest += 1
        return newest
    }

    func stands(_ wish: Int) -> Bool { wish == newest }

    /// Does `work` once everything asked for earlier is done, and returns at its end. Work may not wait for another turn.
    func run(_ work: @escaping @MainActor () async -> Void) async {
        let before = last
        let turn = Task {
            await before?.value
            await work()
        }
        last = turn
        await turn.value
    }
}
