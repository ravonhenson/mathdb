import Testing
@testable import MathDBCore

struct SetTitleTests {
    @Test func bookFileNamesBecomeTheBooksTitle() {
        #expect(SetTitle.short("Eric Lengyel - Mathematics for 3D Game Programming and Computer Graphics, Third Edition-Cengage (2011)")
                == "Mathematics for 3D Game Programming and Computer Graphics")
        #expect(SetTitle.short("Stewart - Calculus (8th ed)") == "Calculus")
        #expect(SetTitle.short("Linear Algebra Done Right [4th]") == "Linear Algebra Done Right")
    }

    @Test func plainTitlesStay() {
        #expect(SetTitle.short("Calculus") == "Calculus")
        #expect(SetTitle.short("  Limits  ") == "Limits")
        #expect(SetTitle.short("Week 3 - Limits") == "Week 3 - Limits")
        #expect(SetTitle.short("Untitled Note") == "Untitled Note")
    }
}
