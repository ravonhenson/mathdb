import Foundation
import Testing
@testable import MathDBCore

struct BookTextTests {
    private func find(_ query: String, in page: String, context: Int = 60) -> [BookText.Match] {
        BookText.pattern(for: query).map { BookText.matches(of: $0, in: page, context: context) } ?? []
    }

    @Test func ignoresCaseAndFindsEveryPlace() {
        #expect(find("vector", in: "Vectors: a vector is a VECTOR.").count == 3)
        #expect(find("matrix", in: "Vectors only.").isEmpty)
        #expect(find("  ", in: "Anything").isEmpty)
    }

    @Test func findsPhrasesAcrossLinesAndHyphens() throws {
        let page = "Take the cross\nproduct of two vec-\ntors here."
        let match = try #require(find("cross product", in: page).first)
        #expect(match.text == "cross product")
        #expect((page as NSString).substring(with: match.range) == "cross\nproduct")
        #expect(find("vectors", in: page).first?.text == "vectors")
        #expect(find("three-dimensional", in: "a three-\ndimensional space").count == 1)
    }

    @Test func printedFormsMatchTypedOnes() {
        #expect(find("What's", in: "What\u{2019}s New").count == 1)
        #expect(find("coefficient", in: "a coef\u{FB01}cient").count == 1)
        #expect(find("coefficient", in: "a coe\u{FB03}cient").count == 1)
        #expect(find("coefficient", in: "a coefficient").count == 1)
        #expect(find("coefficient", in: "a coef-\nficient").count == 1)
    }

    @Test func symbolsAreNotPatterns() {
        #expect(find("f(x)", in: "where f(x) = x").count == 1)
        #expect(find("a.b", in: "acb").isEmpty)
        #expect(find("[", in: "[0, 1]").count == 1)
    }

    @Test func charactersOnlyTheBooksFontHasAreDropped() {
        let page = "y 2 \u{F8EE}\u{F8F9} Q\u{0003} P\nThe cross product \u{F8EB}x"
        #expect(BookText.readable(page) == "y 2  Q P\nThe cross product x")
        let match = find("cross product", in: page).first
        #expect(match.map { $0.before + $0.text + $0.after } == "y 2 Q P The cross product x")
        #expect(match.map { (page as NSString).substring(with: $0.range) } == "cross product")
    }

    @Test func snippetsJoinLinesAndCutAtWords() throws {
        let match = try #require(find("limit", in: "First words here\nthen a limit describes\nthe value approached", context: 14).first)
        #expect(match.before + match.text + match.after == "…here then a limit describes…")
        let whole = try #require(find("limit", in: "A limit exists").first)
        #expect(whole.before == "A " && whole.after == " exists")
    }
}

struct BookPageNumberTests {
    @Test func printedOnlyWhereItDiffers() {
        #expect(BookPageNumber(index: 42, label: "24").text(of: 566) == "Page 24 (43 of 566)")
        #expect(BookPageNumber(index: 3, label: "4").text(of: 5) == "Page 4 of 5")
        #expect(BookPageNumber(index: 3, label: nil).printed == nil)
        #expect(BookPageNumber(index: 1, label: "i").short == "i")
        #expect(BookPageNumber(index: 1, label: " ").short == "2")
    }
}

struct BookSectionTests {
    private let sections = [("Preface", 0, 1), ("Chapter 1", 0, 3), ("1.1", 1, 3), ("1.2", 1, 5), ("Chapter 2", 0, 8), ("2.1", 1, 8), ("2.1.1", 2, 9)]
        .map { BookSection(title: $0.0, depth: $0.1, page: BookPageNumber(index: $0.2, label: nil)) }

    @Test(arguments: [(0, []), (2, ["Preface"]), (4, ["Chapter 1", "1.1"]), (7, ["Chapter 1", "1.2"]), (30, ["Chapter 2", "2.1", "2.1.1"])])
    func pathToAPage(index: Int, titles: [String]) {
        #expect(sections.path(toPage: index).map(\.title) == titles)
    }

    @Test func entriesThatPointNowhereAreSkipped() {
        let all = sections + [BookSection(title: "Website", depth: 0, page: nil)]
        #expect(all.path(toPage: 30).last?.title == "2.1.1")
        #expect([BookSection]().path(toPage: 3).isEmpty)
    }
}

struct BookSectionPlaceTests {
    @Test func sectionsThatStartBelowDoNotCount() {
        func section(_ title: String, _ index: Int, top: Double?) -> BookSection {
            BookSection(title: title, depth: 0, page: BookPageNumber(index: index, label: nil), top: top)
        }
        let sections = [section("2.2", 33, top: 78), section("2.3", 37, top: 245)]
        #expect(sections.path(toPage: 37, y: 100).map(\.title) == ["2.2"])
        #expect(sections.path(toPage: 37, y: 300).map(\.title) == ["2.3"])
        #expect(sections.path(toPage: 37, y: 240).map(\.title) == ["2.3"], "a circle around the heading itself")
        #expect(sections.path(toPage: 37).map(\.title) == ["2.3"])
        #expect([section("2.3", 37, top: nil)].path(toPage: 37, y: 0).count == 1)
    }
}
