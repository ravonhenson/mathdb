#if DEBUG
import Foundation
import MathDBCore
import OSLog
import SwiftData

/// Sample sets for testing on device. Debug builds only (Settings ▸ Developer).
enum SampleData {
    /// Inserts a calculus set: cards with checked answers, cards without, and display math.
    @discardableResult
    static func insertCalculusSet(into context: ModelContext) throws -> ProblemSet {
        let set = ProblemSet(title: "Sample: Calculus Basics")
        context.insert(set)

        let cards: [(front: String, back: String, answers: [String])] = [
            ("Differentiate $f(x) = x^3$.",
             "$$f'(x) = 3x^2$$",
             ["3x^2"]),
            ("Compute the integral\n$$\\int_0^1 x\\,dx$$",
             "$$\\frac{1}{2}$$",
             ["\\frac{1}{2}"]),
            ("Evaluate $\\lim_{x\\to 0} \\frac{\\sin x}{x}$.",
             "$$1$$\nThe standard limit, e.g. by the squeeze theorem.",
             ["1"]),
            ("Expand $(x+1)^2$.",
             "$$x^2 + 2x + 1$$",
             ["x^2+2x+1"]),
            ("Differentiate $g(x) = e^{2x}$.",
             "$$g'(x) = 2e^{2x}$$\nChain rule: the derivative of $2x$ is $2$.",
             ["2e^{2x}"]),
            ("State the product rule.",
             "$$(fg)' = f'g + fg'$$",
             []),
            ("State the fundamental theorem of calculus (part 2).",
             "If $F' = f$ on $[a,b]$, then\n$$\\int_a^b f(x)\\,dx = F(b) - F(a)$$",
             []),
            ("Solve for $x$: $2x + 3 = 11$.",
             "$$x = 4$$",
             ["4"]),
            ("Prove that $\\sqrt{2}$ is irrational.",
             "Suppose $\\sqrt{2} = \\frac{p}{q}$ with $p, q$ integers, $q \\neq 0$, and the fraction in lowest terms.\nThen $2q^2 = p^2$, so $p^2$ is even, and hence $p$ is even. Write $p = 2k$.\n$$2q^2 = 4k^2 \\implies q^2 = 2k^2$$\nSo $q$ is even too, which contradicts lowest terms. Hence $\\sqrt{2}$ is irrational. $\\blacksquare$",
             []),
        ]

        for (index, card) in cards.enumerated() {
            let problem = Problem(front: card.front, back: card.back,
                                  answers: card.answers.map { AcceptedAnswer(latex: $0) },
                                  sortIndex: index)
            problem.set = set
            context.insert(problem)
        }
        try context.save()
        Log.persistence.info("Inserted sample set with \(cards.count) cards")
        return set
    }
}
#endif
