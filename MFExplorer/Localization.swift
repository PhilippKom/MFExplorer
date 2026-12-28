import Foundation

/// Translated text for `german` (the German text is the key). The app follows the system language.
/// Placeholders look like {Name}; `values` fill them in the order in which they appear in the GERMAN text.
/// All texts live in Localization/Texte.csv → Tools/make_strings.py writes Localizable.xcstrings from it.
func L(_ german: String, _ values: String...) -> String {
    let translated = Bundle.main.localizedString(forKey: german, value: german, table: nil)
    return values.isEmpty ? translated : Placeholders.fill(translated, key: german, values: values)
}

/// "Name" in the quotation marks of the app's language: „Name“, “Name”, «Name».
func quoted(_ text: String) -> String { L("„{Name}“", text) }

enum Placeholders {
    /// "{Name}" → name plus how often it appeared before (the same name may be used twice).
    private static func scan(_ text: String) -> [(id: String, range: Range<String.Index>)] {
        var result: [(String, Range<String.Index>)] = []
        var seen: [String: Int] = [:]
        var position = text.startIndex
        while let open = text[position...].firstIndex(of: "{"), let close = text[open...].firstIndex(of: "}") {
            let name = String(text[open...close])
            result.append(("\(name)#\(seen[name, default: 0])", open..<text.index(after: close)))
            seen[name, default: 0] += 1
            position = text.index(after: close)
        }
        return result
    }

    static func fill(_ text: String, key: String, values: [String]) -> String {
        let named = Dictionary(zip(scan(key).map(\.id), values), uniquingKeysWith: { first, _ in first })
        var result = ""
        var position = text.startIndex
        for (id, range) in scan(text) {
            result += text[position..<range.lowerBound] + (named[id] ?? String(text[range]))
            position = range.upperBound
        }
        return result + text[position...]
    }
}
