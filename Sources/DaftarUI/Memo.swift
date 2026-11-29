/// A value kept until its key changes: what a view works out from the whole
/// vault (every task, every note) is worked out when the vault's revision or
/// a filter changes, not each time SwiftUI draws the view again. A class, so
/// keeping the value is not a change of the view's state.
@MainActor
final class Memo<Key: Equatable, Value> {
    private var kept: (key: Key, value: Value)?
    /// How many times the value was worked out, for the tests.
    private(set) var made = 0

    func value(for key: Key, _ make: () -> Value) -> Value {
        if let kept, kept.key == key { return kept.value }
        let value = make()
        made += 1
        kept = (key, value)
        return value
    }
}
