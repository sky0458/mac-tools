import Foundation

/// A result carries its group so callers can distinguish items with the same display name.
public struct LauncherSearchResult: Identifiable, Equatable, Sendable {
    public var id: String { item.id }
    public let item: LauncherItem
    public let groupName: String
}

/// A cancellable snapshot. Name and alias tokens are shared across edits that leave the text intact.
public struct LauncherSearchIndex: Sendable {
    private struct Entry: Sendable {
        let result: LauncherSearchResult
        let groupID: String
        let name: Field
        let aliases: [Field]
    }

    private struct Field: Sendable {
        let literal: String
        let spellings: [String]
        let initials: [String]

        init(_ text: String) {
            let literal = LauncherSearchIndex.normalize(text)
            let words = LauncherSearchIndex.words(in: text)
            let spellings = LauncherSearchIndex.combinations(of: words.map(\.spellings))
            let initials = LauncherSearchIndex.combinations(of: words.map(\.initials))
            self.literal = literal
            self.spellings = spellings.filter { $0 != literal }
            self.initials = initials.filter { $0 != literal }
        }

        func score(for term: String) -> Int {
            if literal == term { return 12 }
            if literal.hasPrefix(term) { return 10 }
            if initials.contains(term) { return 9 }
            if literal.contains(term) { return 8 }
            if spellings.contains(where: { $0.hasPrefix(term) }) { return 7 }
            if initials.contains(where: { $0.hasPrefix(term) }) { return 6 }
            if initials.contains(where: { $0.contains(term) }) || spellings.contains(where: { $0.contains(term) }) {
                return 5
            }
            return 0
        }
    }

    private struct Word {
        let spellings: [String]
        let initials: [String]

        init(_ word: String) {
            let normalized = LauncherSearchIndex.normalize(word)
            self.init(spellings: [normalized], keepAcronym: word.count > 1 && word.allSatisfy {
                $0.isASCII && ($0.isUppercase || $0.isNumber)
            })
        }

        init(spellings: [String], keepAcronym: Bool = false) {
            self.spellings = spellings
            var seen = Set<String>()
            initials = spellings.compactMap {
                let initial = keepAcronym ? $0 : String($0.prefix(1))
                return seen.insert(initial).inserted ? initial : nil
            }
        }
    }

    private let entries: [Entry]
    private let offsets: [String: Int]

    public init(library: LauncherLibrary, reusing previous: LauncherSearchIndex? = nil) throws {
        var entries = [Entry]()
        var offsets = [String: Int]()
        for group in library.groups {
            for item in group.items {
                try Task.checkCancellation()
                let old = previous?.offsets[item.id].flatMap { previous?.entries[$0] }
                let name = old.flatMap { $0.result.item.name == item.name ? $0.name : nil } ?? Field(item.name)
                let aliases = old.flatMap { $0.result.item.aliases == item.aliases ? $0.aliases : nil }
                    ?? item.aliases.map(Field.init)
                offsets[item.id] = entries.count
                entries.append(Entry(result: .init(item: item, groupName: group.name), groupID: group.id,
                                     name: name, aliases: aliases))
            }
        }
        self.entries = entries
        self.offsets = offsets
    }

    /// Matches every query term, preferring the display name and breaking ties by library order.
    public func search(_ query: String, group: String? = nil) -> [LauncherSearchResult] {
        let terms = Self.normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
            .sorted { $0.utf8.count > $1.utf8.count }
        if terms.isEmpty {
            return entries.compactMap { group == nil || $0.groupID == group ? $0.result : nil }
        }
        var matches = [(offset: Int, score: Int)]()
        for (offset, entry) in entries.enumerated() where group == nil || entry.groupID == group {
            var score = 0
            for term in terms {
                let name = entry.name.score(for: term)
                if name > 0 {
                    score += name + 10
                } else if let alias = entry.aliases.lazy.map({ $0.score(for: term) }).max(), alias > 0 {
                    score += alias
                } else {
                    score = 0
                    break
                }
            }
            if score > 0 { matches.append((offset, score)) }
        }
        matches.sort { $0.score == $1.score ? $0.offset < $1.offset : $0.score > $1.score }
        return matches.map { entries[$0.offset].result }
    }

    private static let searchLocale = Locale(identifier: "en_US_POSIX")

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: searchLocale)
    }

    private static func words(in value: String) -> [Word] {
        let characters = Array(value.prefix(256))
        var words = [Word]()
        var start = 0
        while start < characters.count {
            let first = characters[start]
            var end = start + 1
            if isHan(first) {
                while end < characters.count, isHan(characters[end]) { end += 1 }
                words.append(contentsOf: mandarin(characters[start..<end]))
            } else if first.isLetter || first.isNumber {
                while end < characters.count {
                    let next = characters[end]
                    guard (next.isLetter || next.isNumber), !isHan(next) else { break }
                    if next.isUppercase, characters[end - 1].isLowercase { break }
                    if next.isUppercase, end > start + 1, end + 1 < characters.count,
                       characters[end + 1].isLowercase { break }
                    end += 1
                }
                words.append(Word(String(characters[start..<end])))
            }
            start = end
        }
        return words
    }

    private static func isHan(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        switch scalar {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EE5F,
             0x2F800...0x2FA1F, 0x30000...0x323AF:
            return true
        default:
            return false
        }
    }

    private static func mandarin(_ run: ArraySlice<Character>) -> [Word] {
        let contextual = normalize(String(run).applyingTransform(.mandarinToLatin, reverse: false) ?? String(run))
            .split(whereSeparator: \.isWhitespace)
        return run.enumerated().map { offset, character in
            let literal = String(character)
            let primary = contextual.count == run.count
                ? String(contextual[offset])
                : normalize(literal.applyingTransform(.mandarinToLatin, reverse: false) ?? literal)
            let alternatives = (alternateReadings[character] ?? []).filter { $0 != primary }
            return Word(spellings: [primary] + alternatives)
        }
    }

    private static let alternateReadings: [Character: [String]] = [
        "重": ["chong", "zhong"], "行": ["xing", "hang"], "乐": ["le", "yue"], "樂": ["le", "yue"],
        "长": ["chang", "zhang"], "長": ["chang", "zhang"], "朝": ["chao", "zhao"],
        "厦": ["xia", "sha"], "廈": ["xia", "sha"], "藏": ["cang", "zang"], "单": ["dan", "shan", "chan"],
        "單": ["dan", "shan", "chan"], "都": ["du", "dou"], "调": ["diao", "tiao"], "調": ["diao", "tiao"],
    ]

    /// Limit candidates per field while giving each word a chance to contribute an alternative.
    private static func combinations(of words: [[String]]) -> [String] {
        guard !words.isEmpty else { return [] }
        let maximum = 8
        var candidates = [""]
        for word in words {
            var next = [String]()
            for variation in word {
                for prefix in candidates.prefix(maximum) {
                    if next.count == maximum { break }
                    next.append(prefix + variation)
                }
            }
            // If the prefix filled the cap, reserve one slot for the current alternate reading.
            if candidates.count == maximum, word.count > 1 {
                next[maximum - 1] = candidates[0] + word[1]
            }
            candidates = next
        }
        return candidates
    }
}
