// Plain checks for the directory search, run in CI with:
//   swiftc TwoCi/MemberSearch.swift Checks/MemberSearch/main.swift -o /tmp/search-checks && /tmp/search-checks
// Fictional people only.
import Foundation

typealias F = MemberSearch.Field

let people: [(String, MemberSearch.Entry)] = [
    ("Priya", .init([F(kind: .name, text: "Priya Raman"), F(kind: .title, text: "Vice President, Operations"), F(kind: .company, text: "Northwind"), F(kind: .place, text: "Dallas, TX"), F(kind: .cohort, text: "Cohort 2 · 🌵 Scottsdale"), F(kind: .challenge, text: "Influence without authority")])),
    ("Marcus", .init([F(kind: .name, text: "Marcus Bell"), F(kind: .title, text: "SVP Engineering"), F(kind: .company, text: "Halcyon Health"), F(kind: .place, text: "Seattle, WA"), F(kind: .cohort, text: "Cohort 1 · Charlotte"), F(kind: .goal, text: "Move into the C-suite")])),
    ("Elena", .init([F(kind: .name, text: "Elena Torres"), F(kind: .title, text: "Chief Operating Officer"), F(kind: .company, text: "Brightline Logistics"), F(kind: .place, text: "Denver, CO"), F(kind: .headline, text: "Turning around a family business")])),
    ("James", .init([F(kind: .name, text: "James O'Connor"), F(kind: .title, text: "Sr. Director, People & Talent"), F(kind: .company, text: "Acme"), F(kind: .place, text: "Charlotte, NC")])),
    ("Hannah", .init([F(kind: .name, text: "Hannah Kim"), F(kind: .title, text: "Head of Finance"), F(kind: .company, text: "Ledgerly"), F(kind: .function, text: "Finance"), F(kind: .place, text: "São Paulo")])),
    ("David", .init([F(kind: .name, text: "David Lindqvist"), F(kind: .title, text: "Chief Financial Officer"), F(kind: .company, text: "Fjord Capital"), F(kind: .cohort, text: "Council")])),
    ("Mansur", .init([F(kind: .name, text: "Mansur Abdul-Malik"), F(kind: .title, text: "VP, Customer Success"), F(kind: .company, text: "Orbit")])),
]

func search(_ query: String) -> [String] {
    let q = MemberSearch.queryWords(query)
    return people
        .compactMap { name, entry in MemberSearch.match(entry, queryWords: q).map { (name, $0.score) } }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
}

var failures = 0
func expect(_ query: String, first: String? = nil, includes: [String] = [], excludes: [String] = [], _ line: Int = #line) {
    let got = search(query)
    var ok = true
    if let first, got.first != first { ok = false }
    if !includes.allSatisfy(got.contains) { ok = false }
    if excludes.contains(where: got.contains) { ok = false }
    print("\(ok ? "ok  " : "FAIL") \"\(query)\" → \(got)")
    if !ok { failures += 1; print("     line \(line): first \(first ?? "-"), includes \(includes), excludes \(excludes)") }
}

// Title families
expect("vp", includes: ["Priya", "Marcus", "Mansur"], excludes: ["Elena", "David"])
expect("vice president", includes: ["Priya", "Marcus", "Mansur"], excludes: ["Elena"])
expect("ops", first: "Priya", includes: ["Elena"], excludes: ["Marcus"])
expect("coo", first: "Elena", includes: ["Priya"], excludes: ["David"])
expect("cfo", includes: ["David", "Hannah"], excludes: ["Elena"])
expect("finance", includes: ["Hannah", "David"])
expect("hr", includes: ["James"])
expect("senior director", first: "James")
expect("vp ops", first: "Priya", excludes: ["Marcus", "Mansur"])
expect("engineer", first: "Marcus")
expect("tech", includes: ["Marcus"])
expect("chief", includes: ["Elena", "David"], excludes: ["Priya"])
expect("c-suite", includes: ["Marcus", "Elena", "David"])
expect("customer success", first: "Mansur")
// Typos
expect("opertions", includes: ["Priya"])
expect("enginering", first: "Marcus")
expect("lindquist", first: "David")
expect("mansoor", first: "Mansur")
expect("charlote", includes: ["James", "Marcus"])
// As you type
expect("pri", first: "Priya")
expect("j", first: "James", excludes: ["Priya"])
expect("halc", first: "Marcus")
// Other fields, accents, punctuation
expect("sao paulo", first: "Hannah")
expect("oconnor", first: "James")
expect("o'connor", first: "James")
expect("abdul malik", first: "Mansur")
expect("family business", first: "Elena")
expect("influence", first: "Priya")
expect("cohort 2", first: "Priya")
expect("council", first: "David")
expect("seattle", first: "Marcus")
// Cohort emoji (set in the portal) never gets in the way
expect("scottsdale", first: "Priya")
expect("cohort 2", first: "Priya", excludes: ["Marcus"])
// Everything must match
expect("priya engineering", excludes: ["Priya", "Marcus"])
expect("zanzibar", excludes: people.map(\.0))
// Notes for matches the card doesn't show
let note = MemberSearch.match(people[2].1, queryWords: MemberSearch.queryWords("family business"))?.note
print(note?.text == "Turning around a family business" ? "ok   note for headline" : "FAIL note for headline: \(String(describing: note))")
if note?.text != "Turning around a family business" { failures += 1 }
let noNote = MemberSearch.match(people[0].1, queryWords: MemberSearch.queryWords("priya"))?.note
print(noNote == nil ? "ok   no note for a name match" : "FAIL unexpected note")
if noNote != nil { failures += 1 }

print(failures == 0 ? "All search checks passed." : "\(failures) search check(s) failed.")
exit(failures == 0 ? 0 : 1)
