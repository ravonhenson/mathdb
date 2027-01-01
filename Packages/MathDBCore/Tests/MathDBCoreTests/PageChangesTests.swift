import Testing
@testable import MathDBCore

struct PageChangesTests {
    @Test func onlyPagesThatDifferAreListedInOrder() {
        let old = [0: ["a"], 3: ["b"], 7: ["c"]]
        let new = [0: ["a"], 2: ["d"], 3: ["b", "e"]]
        #expect(PageChanges.pages(from: old, to: new) == [2, 3, 7])
    }

    @Test func nothingChangedMeansNoPages() {
        #expect(PageChanges.pages(from: [4: ["a", "b"]], to: [4: ["a", "b"]]).isEmpty)
        #expect(PageChanges.pages(from: [:], to: [Int: [String]]()).isEmpty)
    }

    @Test func anEmptyPageIsTheSameAsAMissingOne() {
        #expect(PageChanges.pages(from: [1: [String]()], to: [:]).isEmpty)
    }

    @Test func drawingOrderCounts() {
        #expect(PageChanges.pages(from: [1: ["a", "b"]], to: [1: ["b", "a"]]) == [1])
    }
}

struct JoinedLinesTests {
    @Test func joinsLinesWithoutEscaping() {
        #expect(CardText.joinedLines("It costs $5 to inte-\ngrate  this\n\nfunction.") == "It costs $5 to integrate this function.")
        #expect(CardText.printed("It costs $5") == "It costs \\$5")
        #expect(CardText.joinedLines(" \n ").isEmpty)
    }
}
