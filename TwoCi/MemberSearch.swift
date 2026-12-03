import Foundation

/// On-device directory search. Nothing leaves the phone.
///
/// Every word in the query has to match somewhere on a member (name, title,
/// company, city, cohort, function, headline, challenges, or goals). A word
/// matches a field word when it is the same word, the start of it (so results
/// update as you type), a known equivalent ("VP" and "Vice President", "ops"
/// and "COO"), or a near miss with a typo. Stronger matches in more important
/// fields rank higher.
///
/// Kept free of app types so it can be checked on its own (see
/// Checks/MemberSearchChecks.swift).
enum MemberSearch {
    struct Field {
        let kind: Kind
        let text: String
    }

    enum Kind: Int, CaseIterable {
        case name, title, company, function, place, cohort, challenge, goal, headline

        var weight: Double {
            switch self {
            case .name: return 3
            case .title: return 2.5
            case .company: return 2
            case .function: return 2
            case .place: return 1.5
            case .cohort: return 1.5
            case .challenge: return 1.2
            case .goal: return 1.2
            case .headline: return 0.8
            }
        }

        /// Fields a member card already shows. A match anywhere else gets a
        /// short note on the card so the result doesn't look random.
        var isVisibleOnCard: Bool {
            switch self {
            case .name, .title, .company, .place, .cohort: return true
            case .function, .challenge, .goal, .headline: return false
            }
        }
    }

    struct Match {
        let score: Double
        /// The field text behind the strongest match outside what the card
        /// shows, if the member matched mainly there.
        let note: (kind: Kind, text: String)?
    }

    /// Prepared once per member so each keystroke only scores.
    struct Entry {
        fileprivate let fields: [(field: Field, words: [String])]

        init(_ fields: [Field]) {
            self.fields = fields
                .filter { !$0.text.isEmpty }
                .map { ($0, MemberSearch.words($0.text)) }
        }
    }

    /// Words of the query, or empty if there is nothing to search for.
    static func queryWords(_ query: String) -> [String] {
        let all = words(query)
        let meaningful = all.filter { !stopWords.contains($0) }
        return meaningful.isEmpty ? all : meaningful
    }

    /// nil when some query word matches nothing on this member.
    static func match(_ entry: Entry, queryWords: [String]) -> Match? {
        guard !queryWords.isEmpty else { return Match(score: 0, note: nil) }

        var total = 0.0
        var hiddenNote: (kind: Kind, text: String, score: Double)?

        for q in queryWords {
            var best = 0.0
            var bestField: Field?
            for (field, fieldWords) in entry.fields {
                let isName = field.kind == .name
                let strength = fieldWords.map { strengthOf(query: q, word: $0, isName: isName) }.max() ?? 0
                guard strength > 0 else { continue }
                let score = strength * field.kind.weight
                if score > best {
                    best = score
                    bestField = field
                }
            }
            guard let field = bestField else { return nil }
            total += best
            if !field.kind.isVisibleOnCard, best > (hiddenNote?.score ?? 0) {
                hiddenNote = (field.kind, field.text, best)
            }
        }

        return Match(score: total, note: hiddenNote.map { (kind: $0.kind, text: $0.text) })
    }

    // MARK: - Word matching

    /// 1 for the same word, down to 0 for no match. One or two letters only
    /// match the start of a name, so "j" finds James, not every "job".
    static func strengthOf(query q: String, word w: String, isName: Bool = false) -> Double {
        if q == w { return 1 }
        if w.hasPrefix(q), q.count >= 3 || isName { return q.count >= 3 ? 0.9 : 0.75 }
        if related(q, w) { return 0.8 }
        // Short words get no typo allowance, or "data" would find Dana.
        var allowed = q.count >= 8 ? 2 : (q.count >= 5 ? 1 : 0)
        // Names get misspelled more than job words: "Mansoor" for "Mansur".
        if isName, q.count >= 6 { allowed = 2 }
        guard allowed > 0, !w.isEmpty else { return 0 }
        if editDistance(q, w, limit: allowed) <= allowed { return 0.6 }
        // A typo while still typing: compare with the start of the field word.
        if w.count > q.count,
           editDistance(q, String(w.prefix(q.count)), limit: allowed) <= allowed {
            return 0.5
        }
        return 0
    }

    /// Equivalent words, or a broad query word ("chief") and a specific
    /// one ("cfo"). Not the reverse: "cfo" doesn't find a COO.
    static func related(_ query: String, _ word: String) -> Bool {
        if broader[query]?.contains(word) == true { return true }
        guard let fa = familyIndex[query], let fb = familyIndex[word] else { return false }
        return !fa.isDisjoint(with: fb)
    }

    /// Optimal string alignment distance, giving up once it passes `limit`.
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            var rowMin = Int.max
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
                rowMin = min(rowMin, d[i][j])
            }
            if rowMin > limit { return limit + 1 }
        }
        return d[a.count][b.count]
    }

    // MARK: - Normalising

    /// Lowercased, accent-free words, with phrases and short forms folded to
    /// one spelling: "Sr. Vice President, Ops" → ["senior", "vp", "operations"].
    static func words(_ text: String) -> [String] {
        var s = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = s.replacingOccurrences(of: "'", with: "")
        s = s.replacingOccurrences(of: "\u{2019}", with: "")
        s = String(s.map { $0.isLetter || $0.isNumber ? $0 : " " })
        s = " " + s.split(separator: " ").joined(separator: " ") + " "
        for (phrase, short) in phrases {
            s = s.replacingOccurrences(of: " \(phrase) ", with: " \(short) ")
        }
        return s.split(separator: " ").map { aliases[String($0)] ?? String($0) }
    }

    private static let stopWords: Set<String> = ["a", "an", "and", "the", "of", "in", "at", "for", "to", "with"]

    /// Longest first, so "senior vice president" wins over "vice president".
    private static let phrases: [(String, String)] = [
        ("chief information security officer", "ciso"),
        ("chief human resources officer", "chro"),
        ("chief operating officer", "coo"),
        ("chief operations officer", "coo"),
        ("chief executive officer", "ceo"),
        ("chief financial officer", "cfo"),
        ("chief technology officer", "cto"),
        ("chief technical officer", "cto"),
        ("chief marketing officer", "cmo"),
        ("chief revenue officer", "cro"),
        ("chief product officer", "cpo"),
        ("chief people officer", "chro"),
        ("chief information officer", "cio"),
        ("chief data officer", "cdo"),
        ("chief strategy officer", "cso"),
        ("chief legal officer", "clo"),
        ("chief customer officer", "cco"),
        ("senior vice president", "svp"),
        ("executive vice president", "evp"),
        ("assistant vice president", "avp"),
        ("associate vice president", "avp"),
        ("vice president", "vp"),
        ("v p", "vp"),
        ("human resources", "hr"),
        ("general counsel", "gc"),
        ("business development", "bd"),
        ("biz dev", "bd"),
        ("corporate development", "corpdev"),
        ("corp dev", "corpdev"),
        ("customer success", "cs"),
        ("customer experience", "cx"),
        ("fp and a", "fpa"),
        ("managing director", "md"),
        ("information technology", "it"),
        ("c suite", "csuite"),
    ]

    private static let aliases: [String: String] = [
        "sr": "senior", "snr": "senior",
        "jr": "junior",
        "mgr": "manager", "mngr": "manager",
        "dir": "director",
        "exec": "executive",
        "eng": "engineering", "engineer": "engineering", "engineers": "engineering", "engg": "engineering",
        "ops": "operations", "operating": "operations", "operational": "operations", "operation": "operations",
        "mktg": "marketing", "mkt": "marketing",
        "financial": "finance",
        "tech": "technology", "technical": "technology",
        "acct": "accounting", "accountant": "accounting",
        "recruiter": "recruiting", "recruitment": "recruiting",
        "analyst": "analytics",
        "vicepresident": "vp",
        "svc": "service", "services": "service",
        "dept": "department",
        "intl": "international",
        "chiefs": "chief",
    ]

    /// Words that should find each other. A word can sit in more than one.
    private static let families: [[String]] = [
        ["vp", "svp", "evp", "avp"],
        ["director", "head"],
        ["operations", "coo"],
        ["finance", "cfo", "accounting", "controller", "fpa", "treasury"],
        ["technology", "cto", "engineering", "software", "it", "cio", "platform"],
        ["product", "cpo"],
        ["marketing", "cmo", "brand", "growth"],
        ["sales", "cro", "revenue", "bd", "commercial"],
        ["people", "hr", "chro", "talent", "recruiting", "cpo"],
        ["customer", "cs", "cx", "support", "success", "service", "cco"],
        ["legal", "gc", "counsel", "clo", "compliance"],
        ["strategy", "cso", "corpdev"],
        ["data", "cdo", "analytics"],
        ["security", "ciso"],
        ["ceo", "founder", "cofounder", "president", "owner"],
        ["chief", "csuite"],
    ]

    private static let cTitles: Set<String> = [
        "ceo", "coo", "cfo", "cto", "cmo", "cro", "cpo", "chro", "cio", "cdo", "cso", "clo", "cco", "ciso", "chief", "csuite",
    ]

    private static let broader: [String: Set<String>] = [
        "chief": cTitles,
        "csuite": cTitles,
        "executive": cTitles.union(["vp", "svp", "evp"]),
    ]

    private static let familyIndex: [String: Set<Int>] = {
        var index: [String: Set<Int>] = [:]
        for (i, family) in families.enumerated() {
            for word in family { index[word, default: []].insert(i) }
        }
        return index
    }()
}
