import Foundation

/// The FSRS-5 memory model (Free Spaced Repetition Scheduler), with its published
/// default parameters: how stability and difficulty change after each rating, and
/// how long to wait for a desired chance of remembering.
///
/// Reference: https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm
public struct FSRS: Sendable {
    public var w: [Double]

    public static let defaultParameters: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
        1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
    ]

    static let decay = -0.5
    /// Chosen so that retrievability is 90% when elapsed time equals stability.
    static let factor = pow(0.9, 1 / decay) - 1

    public init(parameters: [Double] = FSRS.defaultParameters) {
        precondition(parameters.count == 19, "FSRS-5 has 19 parameters")
        w = parameters
    }

    /// The chance of remembering after `days` with the given stability.
    public func retrievability(days: Double, stability: Double) -> Double {
        pow(1 + Self.factor * days / stability, Self.decay)
    }

    /// Days until the chance of remembering falls to `retention`.
    public func interval(stability: Double, retention: Double) -> Double {
        stability / Self.factor * (pow(retention, 1 / Self.decay) - 1)
    }

    public func initialStability(_ rating: Rating) -> Double {
        max(w[rating.rawValue - 1], 0.1)
    }

    public func initialDifficulty(_ rating: Rating) -> Double {
        clampDifficulty(rawInitialDifficulty(rating))
    }

    private func rawInitialDifficulty(_ rating: Rating) -> Double {
        w[4] - exp(w[5] * Double(rating.rawValue - 1)) + 1
    }

    public func nextDifficulty(_ difficulty: Double, _ rating: Rating) -> Double {
        let delta = -w[6] * Double(rating.rawValue - 3)
        let damped = difficulty + delta * (10 - difficulty) / 9
        // Mean reversion toward the difficulty of a card first rated Easy.
        let reverted = w[7] * rawInitialDifficulty(.easy) + (1 - w[7]) * damped
        return clampDifficulty(reverted)
    }

    /// Stability after remembering a card on a later day.
    public func recallStability(difficulty: Double, stability: Double, retrievability: Double,
                                rating: Rating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1
        let easyBonus = rating == .easy ? w[16] : 1
        let growth = exp(w[8]) * (11 - difficulty) * pow(stability, -w[9])
            * (exp((1 - retrievability) * w[10]) - 1) * hardPenalty * easyBonus
        return stability * (1 + growth)
    }

    /// Stability after forgetting a card on a later day. Never more than before.
    public func forgetStability(difficulty: Double, stability: Double, retrievability: Double) -> Double {
        let forgotten = w[11] * pow(difficulty, -w[12]) * (pow(stability + 1, w[13]) - 1)
            * exp((1 - retrievability) * w[14])
        return min(forgotten, stability)
    }

    /// Stability after a review on the same day as the last one (learning steps).
    public func shortTermStability(_ stability: Double, _ rating: Rating) -> Double {
        stability * exp(w[17] * (Double(rating.rawValue) - 3 + w[18]))
    }

    private func clampDifficulty(_ difficulty: Double) -> Double {
        min(max(difficulty, 1), 10)
    }
}
