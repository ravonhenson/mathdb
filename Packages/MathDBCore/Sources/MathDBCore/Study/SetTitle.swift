import Foundation

/// Names for sets made from a note or PDF: short enough to read in a list.
public enum SetTitle {
    /// A file's title as a set name: an "Author - Title" prefix dropped, and the title
    /// cut at its first comma or parenthesis, where editions, publishers and years go.
    /// "Eric Lengyel - Mathematics for 3D Game Programming and Computer Graphics, Third
    /// Edition-Cengage (2011)" is "Mathematics for 3D Game Programming and Computer
    /// Graphics". Falls back to the whole title when that would leave too little.
    public static func short(_ title: String) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dash = name.range(of: " - ") {
            let rest = name[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            if rest.count >= 8 { name = rest }
        }
        if let cut = name.firstIndex(where: { $0 == "," || $0 == "(" || $0 == "[" }) {
            let head = name[..<cut].trimmingCharacters(in: .whitespaces)
            if head.count >= 8 { name = head }
        }
        return name.isEmpty ? title : name
    }
}
