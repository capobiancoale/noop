import Foundation

// MARK: - Movement catalog (names, aliases, forgiving lookup)
//
// The movements a CrossFit / strength / Hyrox session is written with, each under ONE canonical English
// name (the name the log, its history and "Last time" match on) and the aliases boxes actually write:
// abbreviations ("T2B", "HSPU", "DB"), plurals, Italian ("trazioni", "affondi", "vogatore") and spacing
// variants. `match` finds the movement named in a line of text, tolerating the misreadings text
// recognition makes on a whiteboard photo ("Thruter", "Wal Balls"): an exact alias wins, otherwise the
// closest alias by edit distance if it is close enough. Short aliases (abbreviations) must match exactly,
// so "row" never becomes "run". The idea of an alias table with a fuzzy fallback comes from the MIT
// workout_parser package (Dart); the table here is written for NOOP.
//
// Pure (no UIKit, no GRDB): `WodPhotoText` uses it to read OCR'd text, and its `vocabulary` seeds the
// text recognizer with the words to expect.

public enum WodMovementCatalog {

    /// One movement: its canonical name and the other ways it is written.
    public struct Entry: Sendable {
        public let name: String
        public let aliases: [String]
    }

    /// A movement found in a phrase: its canonical name, how sure the match is (1 = an exact alias) and
    /// which words of the phrase named it (indices into `words(of:)`).
    public struct Match: Equatable, Sendable {
        public let name: String
        public let score: Double
        public let wordRange: Range<Int>
    }

    public static let entries: [Entry] = [
        // Gymnastics / bodyweight
        Entry(name: "Pull-up", aliases: ["pull up", "pullup", "trazioni", "trazione", "trazioni alla sbarra"]),
        Entry(name: "Chin-up", aliases: ["chin up", "chinup"]),
        Entry(name: "Chest-to-Bar Pull-up", aliases: ["chest to bar", "chest to bar pull up", "c2b", "ctb"]),
        Entry(name: "Bar Muscle-up", aliases: ["bar muscle up", "bmu", "bar mu"]),
        Entry(name: "Ring Muscle-up", aliases: ["ring muscle up", "muscle up", "rmu", "ring mu", "mu"]),
        Entry(name: "Toes-to-Bar", aliases: ["toes to bar", "toe to bar", "t2b", "ttb", "toes 2 bar"]),
        Entry(name: "Knees-to-Elbow", aliases: ["knees to elbow", "knee to elbow", "k2e", "kte"]),
        Entry(name: "Handstand Push-up", aliases: ["handstand push up", "hspu", "piegamenti in verticale"]),
        Entry(name: "Pike Push-up", aliases: ["pike push up", "pike pushup"]),
        Entry(name: "Handstand Walk", aliases: ["handstand walk", "hs walk", "hsw", "camminata in verticale"]),
        Entry(name: "Wall Walk", aliases: ["wall walk", "wall climb"]),
        Entry(name: "Push-up", aliases: ["push up", "pushup", "hand release push up", "hrpu", "piegamenti",
                                         "piegamento", "flessioni", "flessione"]),
        Entry(name: "Ring Dip", aliases: ["ring dip"]),
        Entry(name: "Dip", aliases: ["bar dip", "dip alle parallele", "parallele"]),
        Entry(name: "Air Squat", aliases: ["air squat", "squat", "bodyweight squat", "squat a corpo libero"]),
        Entry(name: "Pistol", aliases: ["pistol squat", "single leg squat"]),
        Entry(name: "Burpee", aliases: ["burpee"]),
        Entry(name: "Burpee Over Bar", aliases: ["burpee over bar", "burpee over the bar", "lateral burpee over bar",
                                                 "bob"]),
        Entry(name: "Bar-Facing Burpee", aliases: ["bar facing burpee", "bfb"]),
        Entry(name: "Burpee Box Jump-over", aliases: ["burpee box jump over", "bbjo"]),
        Entry(name: "Burpee Broad Jump", aliases: ["burpee broad jump", "bbj"]),
        Entry(name: "Box Jump", aliases: ["box jump", "salto sul box", "salti sul box", "salto al box"]),
        Entry(name: "Box Jump-over", aliases: ["box jump over", "box over", "bjo"]),
        Entry(name: "Box Step-up", aliases: ["step up", "box step up", "step over", "box step over"]),
        Entry(name: "Lunge", aliases: ["walking lunge", "lunge", "alternating lunge", "affondi", "affondo",
                                       "affondi camminati", "affondi alternati"]),
        Entry(name: "Reverse Lunge", aliases: ["reverse lunge", "affondi indietro", "affondo inverso"]),
        Entry(name: "Sit-up", aliases: ["sit up", "situp", "abmat sit up", "abmat", "addominali", "crunch"]),
        Entry(name: "GHD Sit-up", aliases: ["ghd sit up", "ghd"]),
        Entry(name: "Hollow Rock", aliases: ["hollow rock"]),
        Entry(name: "Russian Twist", aliases: ["russian twist"]),
        Entry(name: "Superman", aliases: ["superman", "arch rock"]),
        Entry(name: "Hollow Hold", aliases: ["hollow hold"]),
        Entry(name: "Plank", aliases: ["plank", "plancia"]),
        Entry(name: "V-up", aliases: ["v up"]),
        Entry(name: "L-sit", aliases: ["l sit"]),
        Entry(name: "Rope Climb", aliases: ["rope climb", "legless rope climb", "salita alla fune", "salite alla fune",
                                            "fune"]),
        Entry(name: "Double Under", aliases: ["double under", "du", "dus", "doppi salti", "doppio salto",
                                              "salti doppi", "double unders"]),
        Entry(name: "Single Under", aliases: ["single under", "jump rope", "salto della corda", "salti con la corda",
                                              "salto con la corda", "corda"]),
        Entry(name: "Jumping Jack", aliases: ["jumping jack"]),
        Entry(name: "Mountain Climber", aliases: ["mountain climber"]),
        Entry(name: "Bear Crawl", aliases: ["bear crawl"]),

        // Barbell
        Entry(name: "Back Squat", aliases: ["back squat", "bs", "squat dietro", "back sq"]),
        Entry(name: "Front Squat", aliases: ["front squat", "fs", "squat frontale", "front sq"]),
        Entry(name: "Overhead Squat", aliases: ["overhead squat", "ohs", "squat sopra la testa"]),
        Entry(name: "Deadlift", aliases: ["deadlift", "dl", "stacco", "stacchi", "stacco da terra"]),
        Entry(name: "Sumo Deadlift", aliases: ["sumo deadlift", "sumo dl", "stacco sumo"]),
        Entry(name: "Sumo Deadlift High Pull", aliases: ["sumo deadlift high pull", "sdhp", "sdlhp"]),
        Entry(name: "Romanian Deadlift", aliases: ["romanian deadlift", "rdl", "stacco rumeno"]),
        Entry(name: "Clean", aliases: ["clean", "squat clean", "full clean", "girata"]),
        Entry(name: "Power Clean", aliases: ["power clean", "pc", "girata di potenza"]),
        Entry(name: "Hang Power Clean", aliases: ["hang power clean", "hpc"]),
        Entry(name: "Hang Clean", aliases: ["hang clean", "hang squat clean"]),
        Entry(name: "Clean and Jerk", aliases: ["clean and jerk", "clean jerk", "c and j", "cj", "slancio",
                                                "squat clean and jerk"]),
        Entry(name: "Snatch", aliases: ["snatch", "squat snatch", "full snatch", "strappo"]),
        Entry(name: "Power Snatch", aliases: ["power snatch", "ps", "strappo di potenza"]),
        Entry(name: "Hang Power Snatch", aliases: ["hang power snatch", "hps"]),
        Entry(name: "Hang Snatch", aliases: ["hang snatch", "hang squat snatch"]),
        Entry(name: "Push Jerk", aliases: ["push jerk", "pj"]),
        Entry(name: "Split Jerk", aliases: ["split jerk"]),
        Entry(name: "Jerk", aliases: ["jerk"]),
        Entry(name: "Push Press", aliases: ["push press", "pp", "spinta"]),
        Entry(name: "Shoulder Press", aliases: ["shoulder press", "strict press", "press", "military press", "ohp",
                                                "overhead press", "lento avanti", "press barbell",
                                                "overhead press barbell", "shoulder press barbell"]),
        Entry(name: "Thruster", aliases: ["thruster", "barbell thruster"]),
        Entry(name: "Cluster", aliases: ["cluster", "squat clean thruster"]),
        Entry(name: "Bench Press", aliases: ["bench press", "bench", "bp", "panca", "panca piana", "distensioni su panca",
                                             "bench press barbell"]),
        Entry(name: "Incline Bench Press", aliases: ["incline bench press", "incline bench", "panca inclinata"]),
        Entry(name: "Barbell Row", aliases: ["barbell row", "bent over row", "bb row", "pendlay row", "rematore",
                                             "rematore con bilanciere"]),
        Entry(name: "Good Morning", aliases: ["good morning"]),
        Entry(name: "Hip Thrust", aliases: ["hip thrust", "barbell hip thrust"]),
        Entry(name: "Ground to Overhead", aliases: ["ground to overhead", "g2oh", "gtoh"]),
        Entry(name: "Shoulder to Overhead", aliases: ["shoulder to overhead", "s2oh", "stoh", "sto"]),

        // Dumbbell / kettlebell / odd objects
        Entry(name: "Dumbbell Snatch", aliases: ["dumbbell snatch", "db snatch", "strappo con manubrio",
                                                 "alternating dumbbell snatch", "single arm dumbbell snatch"]),
        Entry(name: "Dumbbell Clean and Jerk", aliases: ["dumbbell clean and jerk", "db clean and jerk", "db c and j",
                                                         "db cj"]),
        Entry(name: "Dumbbell Thruster", aliases: ["dumbbell thruster", "db thruster"]),
        Entry(name: "Dumbbell Hang Clean", aliases: ["dumbbell hang clean", "db hang clean"]),
        Entry(name: "Devil Press", aliases: ["devil press", "devils press", "devil s press"]),
        Entry(name: "Dumbbell Box Step-over", aliases: ["dumbbell box step over", "db box step over", "db step over"]),
        Entry(name: "Dumbbell Lunge", aliases: ["dumbbell lunge", "db lunge", "db walking lunge", "dumbbell walking lunge"]),
        Entry(name: "Dumbbell Shoulder Press", aliases: ["dumbbell shoulder press", "db shoulder press", "db press",
                                                         "overhead press dumbbell", "shoulder press dumbbell",
                                                         "db strict press"]),
        Entry(name: "Dumbbell Bench Press", aliases: ["dumbbell bench press", "db bench press", "db bench",
                                                      "bench press dumbbell"]),
        Entry(name: "Dumbbell Row", aliases: ["dumbbell row", "db row", "rematore con manubrio", "row dumbbell"]),
        Entry(name: "Kettlebell Swing", aliases: ["kettlebell swing", "kb swing", "kbs", "swing", "american swing",
                                                  "russian swing", "american kb swing", "russian kb swing"]),
        Entry(name: "Goblet Squat", aliases: ["goblet squat"]),
        Entry(name: "Turkish Get-up", aliases: ["turkish get up", "tgu"]),
        Entry(name: "Kettlebell Snatch", aliases: ["kettlebell snatch", "kb snatch"]),
        Entry(name: "Kettlebell Clean", aliases: ["kettlebell clean", "kb clean"]),
        Entry(name: "Farmer Carry", aliases: ["farmer carry", "farmers carry", "farmer s carry", "farmer walk",
                                              "farmers walk", "camminata del contadino"]),
        Entry(name: "Sandbag Lunge", aliases: ["sandbag lunge", "sandbag walking lunge"]),
        Entry(name: "Sandbag Clean", aliases: ["sandbag clean", "sandbag over shoulder"]),
        Entry(name: "Wall Ball", aliases: ["wall ball", "wall ball shot", "wallball", "wb", "wbs", "tiri al muro"]),
        Entry(name: "Sled Push", aliases: ["sled push", "spinta slitta", "slitta"]),
        Entry(name: "Sled Pull", aliases: ["sled pull", "traino slitta"]),

        // Machines / accessories
        Entry(name: "Bicep Curl", aliases: ["bicep curl", "biceps curl", "curl", "curl con bilanciere", "curl manubri",
                                            "hammer curl"]),
        Entry(name: "Tricep Pushdown", aliases: ["tricep pushdown", "triceps pushdown", "pushdown", "push down",
                                                 "tricipiti ai cavi"]),
        Entry(name: "Lat Pulldown", aliases: ["lat pulldown", "lat machine", "pulldown"]),
        Entry(name: "Seated Cable Row", aliases: ["seated cable row", "cable row", "seated row", "pulley"]),
        Entry(name: "Leg Press", aliases: ["leg press", "pressa"]),
        Entry(name: "Leg Extension", aliases: ["leg extension"]),
        Entry(name: "Leg Curl", aliases: ["leg curl"]),
        Entry(name: "Lateral Raise", aliases: ["lateral raise", "alzate laterali"]),
        Entry(name: "Front Raise", aliases: ["front raise", "alzate frontali"]),
        Entry(name: "Reverse Fly", aliases: ["reverse fly", "rear delt fly", "alzate posteriori"]),
        Entry(name: "Skull Crusher", aliases: ["skull crusher", "french press"]),
        Entry(name: "Face Pull", aliases: ["face pull"]),
        Entry(name: "Band Pull-apart", aliases: ["band pull apart", "pull apart"]),
        Entry(name: "Calf Raise", aliases: ["calf raise"]),

        // Monostructural
        Entry(name: "Run", aliases: ["run", "running", "corsa", "corri", "jog"]),
        Entry(name: "Shuttle Run", aliases: ["shuttle run", "navetta", "navette"]),
        Entry(name: "Row", aliases: ["row", "rowing", "rower", "vogatore", "remoergometro", "c2 row", "concept2"]),
        Entry(name: "Bike", aliases: ["bike", "assault bike", "echo bike", "air bike", "airbike", "bike erg", "bikeerg",
                                      "cyclette"]),
        Entry(name: "Ski Erg", aliases: ["ski erg", "skierg", "ski"]),
        Entry(name: "Swim", aliases: ["swim", "nuoto"]),
    ]

    /// Words the text recognizer should expect: every canonical name and the longer aliases, so the
    /// photo of a board reads "Thruster" rather than a dictionary word that looks like it.
    public static var vocabulary: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for e in entries {
            for w in [e.name] + e.aliases where w.count >= 4 && seen.insert(w.lowercased()).inserted {
                out.append(w)
            }
        }
        return out + ["AMRAP", "EMOM", "E2MOM", "RFT", "Time cap", "For Time", "Tabata", "Metcon", "Hyrox",
                      "kg", "lb", "cal"]
    }

    // MARK: Lookup

    /// Alias key → canonical name; the key is `key(_:)` of the alias.
    private static let index: [String: String] = {
        var m: [String: String] = [:]
        for e in entries {
            for a in [e.name] + e.aliases {
                let k = key(a)
                if m[k] == nil { m[k] = e.name }
            }
        }
        return m
    }()

    /// The keys long enough to be matched loosely, with their canonical names.
    private static let fuzzyKeys: [(key: String, name: String)] = index
        .filter { $0.key.count >= 5 }
        .map { (key: $0.key, name: $0.value) }
        .sorted { $0.key < $1.key }

    /// The longest number of words an alias has.
    private static let maxAliasWords: Int = index.keys.map { $0.split(separator: " ").count }.max() ?? 1

    /// The words of `text` as `match` sees them: folded (case, accents), punctuation dropped, "&" and "+"
    /// read as "and", plurals reduced to the singular.
    public static func words(of text: String) -> [String] {
        key(text).split(separator: " ").map(String.init)
    }

    /// The movement named in `phrase`, or nil. Numbers in the phrase are ignored by the caller's choice:
    /// pass the line as it is and the match skips words that are numbers.
    public static func match(_ phrase: String) -> Match? {
        let ws = words(of: phrase)
        guard !ws.isEmpty else { return nil }
        var best: Match?
        func consider(_ m: Match) {
            guard let b = best else { best = m; return }
            if m.score > b.score + 0.0001 || (abs(m.score - b.score) < 0.0001 && m.wordRange.count > b.wordRange.count) {
                best = m
            }
        }
        let n = ws.count
        for len in stride(from: min(maxAliasWords + 1, n), through: 1, by: -1) {
            for start in 0...(n - len) {
                let window = ws[start..<(start + len)]
                if window.contains(where: { $0.first?.isNumber == true }) { continue }
                let k = window.joined(separator: " ")
                if let name = index[k] {
                    consider(Match(name: name, score: 1, wordRange: start..<(start + len)))
                    continue
                }
                guard k.count >= 5 else { continue }
                for f in fuzzyKeys where abs(f.key.count - k.count) <= max(1, f.key.count / 4) {
                    let sim = similarity(k, f.key)
                    if sim >= 0.8 { consider(Match(name: f.name, score: sim, wordRange: start..<(start + len))) }
                }
            }
        }
        return best
    }

    /// The canonical name for an alias written exactly (after folding), or nil.
    public static func canonicalName(_ text: String) -> String? { index[key(text)] }

    // MARK: Text folding

    /// Lowercased, accents folded, "&"/"+" → "and", every other non-alphanumeric → space, plurals singular.
    static func key(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "+", with: " and ")
            .replacingOccurrences(of: "’", with: " ")
        var cleaned = ""
        for ch in folded.unicodeScalars {
            cleaned.unicodeScalars.append(CharacterSet.alphanumerics.contains(ch) ? ch : " ")
        }
        return cleaned.split(separator: " ").map { singular(String($0)) }.joined(separator: " ")
    }

    /// English plural → singular for the words movements use ("burpees", "presses", "pull ups").
    static func singular(_ w: String) -> String {
        guard w.count >= 3, w.last == "s", w.first?.isNumber == false else { return w }
        for suffix in ["sses", "shes", "ches", "xes"] where w.hasSuffix(suffix) { return String(w.dropLast(2)) }
        if w.hasSuffix("ss") || w.hasSuffix("us") { return w }
        return String(w.dropLast())
    }

    /// 1 − (edit distance / longer length).
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }
}
