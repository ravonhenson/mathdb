/// Places markers down a page's margin.
public enum MarginPlaces {
    /// Each marker's height, as near as possible to the one wanted, at least `spacing` from
    /// the others and inside `range`. In the order of `wanted`; equal ones keep their order.
    /// More markers than fit at that spacing are spread evenly instead.
    public static func spread(_ wanted: [Double], spacing: Double, in range: ClosedRange<Double>) -> [Double] {
        guard wanted.count > 1 else { return wanted.map { min(max($0, range.lowerBound), range.upperBound) } }
        let spacing = min(spacing, (range.upperBound - range.lowerBound) / Double(wanted.count - 1))
        let order = wanted.indices.sorted { (wanted[$0], $0) < (wanted[$1], $1) }
        var places = wanted
        var next = range.lowerBound
        for index in order {
            places[index] = max(wanted[index], next)
            next = places[index] + spacing
        }
        // Push back up what ran off the bottom.
        var last = range.upperBound
        for index in order.reversed() {
            places[index] = min(places[index], last)
            last = places[index] - spacing
        }
        return places
    }
}
