import MathDBCore
import Testing

struct MarginPlacesTests {
    private func spread(_ wanted: [Double]) -> [Double] { MarginPlaces.spread(wanted, spacing: 20, in: 10...110) }

    @Test func leavesRoomyMarkersAlone() {
        #expect(spread([]) == [])
        #expect(spread([50]) == [50])
        #expect(spread([80, 20]) == [80, 20])
    }

    @Test func keepsInsideThePage() {
        #expect(spread([0]) == [10])
        #expect(spread([500]) == [110])
    }

    @Test func movesApartMarkersOnTheSameLine() {
        #expect(spread([50, 50, 55]) == [50, 70, 90])
    }

    @Test func pushesUpFromTheBottom() {
        #expect(spread([105, 105, 105]) == [70, 90, 110])
    }

    @Test func squeezesMoreThanFit() {
        let places = spread(Array(repeating: 60, count: 11))
        #expect(places.first == 10 && places.last == 110)
        #expect(zip(places, places.dropFirst()).allSatisfy { abs($1 - $0 - 10) < 0.001 })
    }
}
