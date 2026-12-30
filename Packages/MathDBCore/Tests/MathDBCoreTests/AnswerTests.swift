import Foundation
import Testing
@testable import MathDBCore

@Suite("Answers")
struct AnswerTests {
    func equivalent(_ a: String, _ b: String) -> Bool {
        AnswerChecker.matches(a, b, matching: .equivalent)
    }

    @Test func exactIgnoresFormatting() {
        #expect(AnswerChecker.matches(#"\left( x^{2} \right)"#, "(x^2)", matching: .exact))
        #expect(AnswerChecker.matches(#"\dfrac{1}{2}."#, #"\frac{1}{2}"#, matching: .exact))
        #expect(!AnswerChecker.matches("0.5", #"\frac{1}{2}"#, matching: .exact))
    }

    @Test(arguments: [
        (#"\frac{1}{2}"#, "0.5"),
        ("(x+1)^2", "x^2+2x+1"),
        ("(x-1)(x+1)", "x^{2}-1"),
        ("x=3", "3"),
        ("y = 2x", "y=x\\cdot 2"),
        (#"\sin^2 x + \cos^2 x"#, "1"),
        (#"\sqrt[3]{8}"#, "2"),
        (#"2\pi r"#, #"\pi r \times 2"#),
        (#"\frac{a}{b}+\frac{c}{d}"#, #"\frac{ad+bc}{bd}"#),
        (#"e^{i}"#, #"e^i"#),
        (#"x_1 + x_2"#, #"x_{2}+x_{1}"#),
        (#"\ln(e^2)"#, "2"),
    ])
    func equivalentAnswers(_ pair: (String, String)) {
        #expect(equivalent(pair.0, pair.1))
    }

    @Test(arguments: [
        ("x^2", "2x"),
        ("x+1", "y+1"),
        ("3", "x=4"),
        (#"\frac{1}{3}"#, "0.33"),
        ("", "1"),
        ("x=3", "y=3"),
    ])
    func differentAnswers(_ pair: (String, String)) {
        #expect(!equivalent(pair.0, pair.1))
    }

    @Test func tolerance() {
        #expect(AnswerChecker.matches("3.1416", #"\pi"#, matching: .tolerance, tolerance: 0.001))
        #expect(!AnswerChecker.matches("3.15", #"\pi"#, matching: .tolerance, tolerance: 0.001))
    }

    @Test func parsesImplicitMultiplicationAndPrecedence() {
        #expect(MathExpression(latex: "2x^2")?.evaluate(["x": 3]) == 18)
        #expect(MathExpression(latex: "-x^2")?.evaluate(["x": 3]) == -9)
        #expect(MathExpression(latex: "2^{3}4")?.evaluate() == 32)
        #expect(MathExpression(latex: #"|-3|"#)?.evaluate() == 3)
        #expect(MathExpression(latex: #"\int x dx"#) == nil)
    }
}

@Suite("Card text")
struct CardTextTests {
    @Test func parsesProseInlineAndDisplayMath() {
        let parts = CardText.parts("Let $x>0$ be real.\n$$x^2 = 4$$\n$$x = 2$$\nIt costs \\$5")
        #expect(parts == [
            .paragraph([.text("Let"), .math("x>0"), .text("be real.")]),
            .equations(["x^2 = 4", "x = 2"]),
            .paragraph([.text("It costs $5")]),
        ])
    }

    @Test func roundTripsThroughDocumentParts() {
        let text = "Let $x>0$, then\n$$x^2>0$$"
        #expect(CardText.text(from: CardText.parts(text)) == text)
        #expect(CardText.summary(text) == "Let x>0, then  x²>0")
    }

    @Test func unclosedDollarIsText() {
        #expect(CardText.parts("costs $5") == [.paragraph([.text("costs $5")])])
    }
}

@Suite("Final answer of work")
struct AnswerPieceTests {
    @Test(arguments: [
        ("f'(x) = 3x^2", "3x^2"),
        ("f'(x)=3x^{2}", "3x^2"),
        (#"2x = 8 \implies x = 4"#, "4"),
        (#"2x = 8 \implies x = 4"#, "x=4"),
        (#"2x+3=11 \Rightarrow 2x=8 \Rightarrow x=4"#, "4"),
        (#"\int_0^1 x\,dx = \frac{x^2}{2} = \frac{1}{2}"#, "0.5"),
        (#"\boxed{3x^2}"#, "3x^2"),
        (#"\text{so } x = 4"#, "4"),
        ("y = 2, x = 4", "4"),
    ])
    func answerFoundInWork(_ pair: (String, String)) {
        #expect(AnswerChecker.matches(pair.0, pair.1, matching: .equivalent))
    }

    @Test(arguments: [
        ("f'(x) = 3x", "3x^2"),
        (#"2x = 8 \implies x = 5"#, "4"),
        (#"\top = 4"#, "x=4"),
        // Only the final answer counts, not an earlier step.
        ("x = 4, y = 2", "4"),
        (#"3x^2 = 6x - 3 \implies x = 1"#, "3x^2"),
    ])
    func wrongWorkStillFails(_ pair: (String, String)) {
        #expect(!AnswerChecker.matches(pair.0, pair.1, matching: .equivalent))
    }

    @Test func exactStaysStrict() {
        #expect(!AnswerChecker.matches("f'(x) = 3x^2", "3x^2", matching: .exact))
    }

    @Test func finalAnswerOfWork() {
        #expect(AnswerChecker.finalAnswers(of: "3x^2").isEmpty)
        #expect(AnswerChecker.finalAnswers(of: #"2x = 8 \implies x = 4"#) == ["x=4", "4"])
    }
}


@Suite("Building cards")
struct CardBuildingTests {
    @Test func answerIsJustMath() {
        #expect(CardText.answer(in: "$$3x^{2}$$") == "3x^{2}")
        #expect(CardText.answer(in: " $x$ ") == "x")
        #expect(CardText.answer(in: "a quadratic $x^2$") == nil)
        #expect(CardText.answer(in: "$a$ and $b$") == nil)
        #expect(CardText.answer(in: "$$a$$ $$b$$") == nil)
        #expect(CardText.answer(in: "$$ $$") == nil)
        #expect(CardText.answer(in: "") == nil)
    }

    @Test func printedMathIsToldFromProse() {
        #expect(CardText.looksLikeMath(""))                         // no text layer
        #expect(CardText.looksLikeMath("f(x)=x2+3x"))               // lost superscript
        #expect(CardText.looksLikeMath("∫ 1 0 x dx"))
        #expect(CardText.looksLikeMath("lim sin x / x"))
        #expect(CardText.looksLikeMath("α + β"))
        #expect(CardText.looksLikeMath("3x"))
        #expect(!CardText.looksLikeMath("A limit describes the value a function approaches."))
        #expect(!CardText.looksLikeMath("The derivative of x2 is computed by the power rule"))
        #expect(!CardText.looksLikeMath("Theorem"))
        #expect(!CardText.looksLikeMath("Chapter Two"))
    }

    @Test func readMathIsDisplayMath() {
        #expect(CardText.displayMath(" x^{2} ") == "$$x^{2}$$")
        #expect(CardText.displayMath("") == "")
        #expect(CardText.answer(in: CardText.displayMath("3x")) == "3x")
    }

    @Test func printedTextBecomesOneParagraph() {
        #expect(CardText.printed("A limit describes\nthe value  a function ap-\nproaches.")
                == "A limit describes the value a function approaches.")
        #expect(CardText.printed("It costs $5.") == "It costs \\$5.")
        #expect(CardText.printed("well-\nKnown") == "well- Known")
        #expect(CardText.printed("  \n ") == "")
    }

    @Test func appendingKeepsPiecesApart() {
        #expect(CardText.appending("b", to: "a") == "a\nb")
        #expect(CardText.appending("b", to: "  ") == "b")
        #expect(CardText.appending("  ", to: "a") == "a")
    }
}
