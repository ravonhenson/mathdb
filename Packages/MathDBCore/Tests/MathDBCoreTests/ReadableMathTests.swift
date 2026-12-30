import Testing
@testable import MathDBCore

struct ReadableMathTests {
    @Test func commonMathReads() {
        #expect(ReadableMath.text(#"\frac{d}{dx} x^{2}"#) == "d/dx x²")
        #expect(ReadableMath.text(#"\int_0^1 f(x)\,dx"#) == "∫₀¹ f(x) dx")
        #expect(ReadableMath.text(#"\mathbf{P}\cdot\mathbf{Q}=\mathbf{Q}\cdot\mathbf{P}"#) == "P·Q=Q·P")
        #expect(ReadableMath.text(#"\sqrt{x^2+1}"#) == "√(x²+1)")
        #expect(ReadableMath.text(#"\lim_{x\to 0}\frac{\sin x}{x}"#) == "lim_(x→ 0)(sin x)/x")
        #expect(ReadableMath.text(#"\alpha+\beta\le\pi"#) == "α+β≤π")
        #expect(ReadableMath.text(#"\left(a+b\right)^{n}"#) == "(a+b)ⁿ")
        #expect(ReadableMath.text(#"x_{ij}"#) == "xᵢⱼ")
    }

    @Test func unknownCommandsKeepTheirName() {
        #expect(ReadableMath.text(#"\foo{x}"#) == "foox")
        #expect(ReadableMath.text("") == "")
    }
}
