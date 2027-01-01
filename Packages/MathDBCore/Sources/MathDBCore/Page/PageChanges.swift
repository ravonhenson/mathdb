/// Finds which pages need redrawing, so a change to one page of a long PDF doesn't
/// touch the rest.
public enum PageChanges {
    /// The pages whose contents differ between `old` and `new`, in order. A page missing
    /// from one side counts as empty there.
    public static func pages<Item: Equatable>(from old: [Int: [Item]], to new: [Int: [Item]]) -> [Int] {
        Set(old.keys).union(new.keys).filter { old[$0] ?? [] != new[$0] ?? [] }.sorted()
    }
}
