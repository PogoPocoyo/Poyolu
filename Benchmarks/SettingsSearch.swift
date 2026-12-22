
// Compiled with the production SettingsIndex by Scripts/check-design.py.
func baseline(_ input: String) -> [SettingsIndex.Entry] {
    func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
    let tokens = fold(input).split { !$0.isLetter && !$0.isNumber }
    guard !tokens.isEmpty else { return [] }
    return SettingsIndex.entries.filter { item in
        let text = fold([item.title, item.detail, item.keywords].joined(separator: " "))
        return tokens.allSatisfy { text.contains($0) }
    }
}
let queries = ["p", "pr", "pri", "priv", "privacy", "clean", "cookie banner", "dark page",
               "s", "shields", "tabs", "tabs grid", "pássWords", "HTTPS", " ", "missing"]
let ids = SettingsIndex.entries.map(\.id)
precondition(Set(ids).count == ids.count)
for q in queries { precondition(baseline(q).map(\.id) == SettingsIndex.matches(q).map(\.id)) }
@inline(never) func measure(_ perform: (String) -> [SettingsIndex.Entry]) -> Double {
    let start = ProcessInfo.processInfo.systemUptime
    var count = 0
    for _ in 0..<30 { for q in queries { count += perform(q).count } }
    precondition(count > 0)
    return (ProcessInfo.processInfo.systemUptime-start)*1000
}
var before = [Double](), after = [Double]()
for i in 0..<7 {
    if i.isMultiple(of: 2) { before.append(measure(baseline)) }
    after.append(measure(SettingsIndex.matches))
    if !i.isMultiple(of: 2) { before.append(measure(baseline)) }
}
let reference = before.sorted()[3], current = after.sorted()[3]
print("Settings search, 480 queries, median of 7 batches. Baseline \(reference) ms, cached \(current) ms. All result IDs agree.")
precondition(current < reference * 1.25, "Search performance regression")
