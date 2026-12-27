import UIKit

/// Chooses the largest type size at which a line fits, measured in whole words. SwiftUI alone either shrinks far too
/// much or cuts words in half.
enum TextFitter {
    struct Option: Equatable { var size: CGFloat; var rows: Int }
    struct Fit: Equatable { var text: String; var size: CGFloat; var rows: Int; var height: CGFloat }

    /// Two rows while the text stays big, then more rows before it becomes too small to read at a glance.
    static func options(from largest: CGFloat, to smallest: CGFloat, manyRows: Int) -> [Option] {
        let comfortable = max(smallest, (largest * 0.8).rounded())
        return stride(from: largest, through: comfortable, by: -1).map { Option(size: $0, rows: 2) }
            + stride(from: comfortable, through: smallest, by: -1).map { Option(size: $0, rows: manyRows) }
    }
    static func fit(_ text: String, width: CGFloat, height: CGFloat, weight: UIFont.Weight, options: [Option]) -> Fit {
        // Nothing longer can fit on a card, and measuring is not free.
        let source = String(text.prefix(300))
        // A hair of tolerance, because SwiftUI may break lines a fraction of a point earlier.
        let usable = max(10, width - 1)
        for option in options {
            if let fit = measure(source, usable, height, weight, option) { return fit }
        }
        let last = options.last ?? Option(size: 14, rows: 2)
        // A word wider than the card has to break anyway. Then showing the whole line comes before cutting it.
        let breaks = hasWideWord(source, usable, [.font: UIFont.systemFont(ofSize: last.size, weight: weight)])
        if breaks {
            for option in options {
                if let fit = measure(source, usable, height, weight, option, breaksWords: true) { return fit }
            }
        }
        var words = source.split(separator: " ")
        while words.count > 1 {
            words.removeLast()
            let shortened = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-/")) + "…"
            if let fit = measure(shortened, usable, height, weight, last, breaksWords: breaks) { return fit }
        }
        // One endless word, or a script without spaces: there is no word boundary left to respect.
        var characters = String(words.first ?? "")
        while characters.count > 1 {
            characters.removeLast(max(1, characters.count / 10))
            if let fit = measure(characters + "…", usable, height, weight, last, breaksWords: true) { return fit }
        }
        return Fit(text: "…", size: last.size, rows: 1, height: UIFont.systemFont(ofSize: last.size, weight: weight).lineHeight)
    }
    private static func measure(_ text: String, _ width: CGFloat, _ height: CGFloat, _ weight: UIFont.Weight, _ option: Option,
                                breaksWords: Bool = false) -> Fit? {
        let font = UIFont.systemFont(ofSize: option.size, weight: weight)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        if !breaksWords, hasWideWord(text, width, attributes) { return nil }
        let bounds = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
        let rows = max(1, Int((bounds.height / font.lineHeight).rounded()))
        guard rows <= option.rows, bounds.height <= height + 0.5 else { return nil }
        return Fit(text: text, size: option.size, rows: rows, height: ceil(bounds.height))
    }
    private static func hasWideWord(_ text: String, _ width: CGFloat, _ attributes: [NSAttributedString.Key: Any]) -> Bool {
        text.split(separator: " ").contains { word in
            !word.unicodeScalars.contains(where: breaksAnywhere) && (String(word) as NSString).size(withAttributes: attributes).width > width
        }
    }
    /// Chinese, Japanese, Korean and Thai wrap between characters.
    private static func breaksAnywhere(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0E7F, 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF: true
        default: false
        }
    }
}
