import Foundation

// MARK: - Workout photo text → WOD import format
//
// Text recognition on a photo of a whiteboard, a screenshot of the box's app or of a programming post gives
// lines of free text: "12' Emom", "1)6-12 Feet Elevated Pike Push Up", "Max Dual Db Hang C&J2x17,5/10kg".
// `WodPhotoText.labelled` reads those lines and writes them in the labelled format `WodTextImport` parses
// ("Formato: EMOM", "- Strict Pull-up; reps 5"), so a photo lands in the same editable box and preview as
// pasted text: the athlete checks it, fixes or types what the photo missed, and saves.
//
// What it understands, line by line:
//   - the date ("18-12-2026", "Lunedì 15/12", "Monday, 15 December 2026"), applied to every part;
//   - parts: "A)", "-Gymnastic Practice", "Strength", "Accessory", "Metcon" start a new WOD named after the
//     header; a warm-up goes to the notes;
//   - formats: AMRAP n, 2x3' AMRAP, EMOM n, 12' Emom, E2MOM, every 2' x 5, n RFT, For Time, Tabata, time cap;
//     "3 Sets" over a list makes "3x12" of the "12" under it;
//   - movements: a name from `WodMovementCatalog` (kept with the words written before it: "Strict Pull-up",
//     "Feet Elevated Pike Push-up"), or a count followed by words; reps or a scheme ("21-15-9", "5x5",
//     "6-12", "8/8" per side, "max"), distance, calories, time, and the load: "43/30 kg" and "2x17,5/10kg"
//     keep the men's or the women's value (`Options.femaleLoads`), pounds become kg, a bare pair (95/65) is
//     pounds only when it is a standard pound pair; a complex in brackets ("Max (1 Burpee +2 Reverse
//     Lunge)") stays one movement;
//   - a rep scheme on its own line ("21-15-9") for the movements under it; set rows under a movement as
//     gym-log apps show them ("1  60 kg × 10"); "Time: 12:34" / "Score 5+12" as the result.
// Rest, "*…" remarks, "Rx+ …" options and anything else go to the notes, so nothing read is lost. In a
// screenshot (it starts with the status-bar clock) the app's own header above the date and its tab bar
// below the workout are dropped.
//
// Pure and deterministic: `now` and `calendar` come in through `Options`.

public enum WodPhotoText {

    public struct Options: Sendable {
        /// Take the second of a "men/women" pair ("43/30 kg", "15/12 cal").
        public var femaleLoads: Bool
        /// Read a bare standard pound pair ("95/65") as pounds. Off where boxes write kg (Europe): there
        /// "50/35" on a snatch is kilos. A load written with "lb" is pounds either way.
        public var barePairsInPounds: Bool
        public var now: Date
        public var calendar: Calendar
        public init(femaleLoads: Bool = false, barePairsInPounds: Bool = false, now: Date = Date(),
                    calendar: Calendar = .current) {
            self.femaleLoads = femaleLoads; self.barePairsInPounds = barePairsInPounds
            self.now = now; self.calendar = calendar
        }
    }

    /// The recognized lines (top to bottom) as text in `WodTextImport`'s format, one block per WOD; empty
    /// when no line looks like part of a workout.
    public static func labelled(from lines: [String], options: Options = Options()) -> String {
        var reader = Reader(options: options)
        for (i, raw) in lines.enumerated() { reader.read(raw, index: i) }
        return reader.finish()
    }

    // MARK: - Model being built

    struct Move {
        var name: String
        var scheme: String?
        var rx: Double?
        /// The load the athlete lifted, when the photo is their own log (set rows, a gym-log app).
        var me: Double?
        var extras: [String] = []
        var sets: [(reps: Int?, load: Double?)] = []
    }

    struct Block {
        var name: String?
        var date: String?
        var type: String?
        var format: String?
        var timeCapMin: Double?
        var result: String?
        var moves: [Move] = []
        var notes: [String] = []
        /// A scheme read on its own line ("21-15-9"), for the movements under it that carry none.
        var pendingScheme: String?
        /// "3 Sets" over a list: the movements under it are done that many times.
        var pendingSets: Int?
        /// "Buy in" / "Buy out" read before its movement.
        var pendingTag: String?
        var inWarmUp = false

        var hasContent: Bool { !moves.isEmpty || format != nil || name != nil }
    }

    // MARK: - Reader

    struct Reader {
        let options: Options
        var blocks: [Block] = []
        var cur = Block()
        /// The session's date, applied to every part that has none.
        var sessionDate: String?
        var sawHyrox = false
        /// The first line was a status-bar clock: the picture is a screenshot.
        var screenshot = false
        /// Lines before anything of the workout: a heading, or an app's header.
        var preamble: [String] = []
        var started = false

        init(options: Options) { self.options = options }

        mutating func startBlock() {
            if cur.hasContent || !cur.notes.isEmpty { blocks.append(cur) }
            cur = Block()
        }

        mutating func begin() {
            guard !started else { return }
            started = true
            // A heading just above the workout names it ("Push Day"); an app's header does not.
            if !screenshot, cur.name == nil,
               let title = preamble.last(where: { WodPhotoText.looksLikeTitle($0) && !WodPhotoText.isGenericTitle($0) }) {
                cur.name = title
            }
            preamble = []
        }

        mutating func read(_ raw: String, index: Int) {
            if index == 0, WodPhotoText.isStatusClock(Self.clean(raw)) { screenshot = true }
            let line = Self.clean(raw)
            guard !line.isEmpty, !Self.isJunk(line, index: index) else { return }
            if WodPhotoText.lower(line).contains("hyrox") { sawHyrox = true }

            // A date ("18-12-2026", "Lunedì 15/12", "CrossFit 18/12/2026").
            if let (day, words) = WodPhotoText.dateLine(line, options: options) {
                if started && !cur.moves.isEmpty { startBlock() }
                if !started {
                    // In a screenshot the app's own labels sit above the date; only the line right above it
                    // can be the workout's heading ("Push Day"), and not a label like "Principale".
                    if screenshot {
                        preamble = preamble.suffix(1).filter { WodPhotoText.looksLikeTitle($0) && !WodPhotoText.isGenericTitle($0) }
                        if let t = preamble.first, cur.name == nil { cur.name = t }
                        preamble = []
                    }
                    sessionDate = day
                }
                cur.date = day
                if let w = words {
                    if let t = WodPhotoText.typeWord(w) { cur.type = t }
                    else if cur.name == nil && !WodPhotoText.isGenericTitle(w) { cur.name = w }
                }
                begin()
                return
            }

            // Parts: "A) Back Squat 5x5", "-Gymnastic Practice", "Metcon", "WOD: Fran", "Warm-up".
            var rest = line
            if let letterRest = WodPhotoText.partLabel(line) {
                begin()
                startBlock()
                rest = letterRest
                if rest.isEmpty { return }
            }
            if let section = WodPhotoText.section(in: rest) {
                begin()
                switch section.kind {
                case .warmUp:
                    if !cur.moves.isEmpty { startBlock() }
                    cur.inWarmUp = true
                    cur.notes.append(rest)
                    return
                case .strength, .part, .metcon:
                    if !cur.moves.isEmpty { startBlock() }
                    cur.inWarmUp = false
                    if section.kind == .strength { cur.format = "Strength"; cur.type = cur.type ?? "Weightlifting" }
                    // A header on its own names the part ("Gymnastic Practice", "Metcon").
                    if section.rest.isEmpty, !(section.kind == .metcon && WodPhotoText.lower(section.label) == "wod") {
                        cur.name = WodPhotoText.titleCased(section.label)
                    }
                case .buyInOut:
                    cur.inWarmUp = false
                    cur.pendingTag = WodPhotoText.lower(section.label)
                }
                rest = section.rest
                if rest.isEmpty { return }
            }

            // Warm-up lines stay notes until a workout format (not "3 rounds"), a part or a WOD header.
            if cur.inWarmUp && !WodPhotoText.endsWarmUp(rest) {
                cur.notes.append(rest)
                return
            }

            // The result ("Time: 12:34", "Score 5+12").
            if let result = WodPhotoText.result(in: rest) {
                begin()
                cur.result = result
                return
            }

            // A format ("AMRAP 12'", "5 RFT", "12' Emom", "Time cap 15").
            if let f = WodPhotoText.format(in: rest) {
                begin()
                if cur.inWarmUp { cur.inWarmUp = false; if !cur.moves.isEmpty { startBlock() } }
                if !cur.moves.isEmpty, f.format != nil,
                   !cur.moves.allSatisfy({ $0.extras.contains(where: { $0.hasPrefix("buy") }) }) { startBlock() }
                // Before any movement, the latest format wins: a session-wide "For Time" under the title
                // gives way to the part's own "12' Emom".
                if let fmt = f.format, cur.format == nil || cur.moves.isEmpty { cur.format = fmt }
                if let cap = f.capMin { cur.timeCapMin = cap }
                if let n = f.note { cur.notes.append(n) }
                if let name = f.name, cur.name == nil { cur.name = name }
                rest = f.rest
                if rest.isEmpty { return }
                if WodPhotoText.isRemark(rest) { cur.notes.append(rest); return }
            }

            // Remarks: "*rest 1' between sets", "Rx+ 2x22,5/15kg", "Scaled: …", rest between rounds.
            if WodPhotoText.isRemark(rest) {
                if started || !cur.moves.isEmpty { cur.notes.append(rest) } else { preamble.append(rest) }
                return
            }

            // A workout's name: "WOD: Cindy", “Fran”, a benchmark.
            if let name = WodPhotoText.explicitName(in: rest) {
                begin()
                if cur.name != nil && !cur.moves.isEmpty { startBlock() }
                cur.name = name
                return
            }

            // "3 Sets" over a list.
            if let n = WodPhotoText.setsHeader(rest) {
                begin()
                cur.pendingSets = n
                cur.notes.append(rest)
                return
            }

            // A scheme on its own line ("21-15-9", "5-5-3-3-1").
            if let scheme = WodPhotoText.schemeOnly(rest) {
                begin()
                cur.pendingScheme = scheme
                if cur.format == nil && scheme.contains("-") && !scheme.contains("x") { cur.format = "For Time" }
                return
            }

            // A set row under a movement ("1  60 kg × 10", "Set 2: 70 kg x 8").
            if let set = WodPhotoText.setRow(rest), !cur.moves.isEmpty {
                cur.moves[cur.moves.count - 1].sets.append(set)
                return
            }

            // Movements, possibly several on one line ("10 air squat, 10 push-up").
            let moves = WodPhotoText.movements(in: rest, options: options)
            if !moves.isEmpty {
                begin()
                for var m in moves {
                    if m.scheme == nil, let p = cur.pendingScheme { m.scheme = p }
                    if let n = cur.pendingSets, let sc = m.scheme, !sc.contains("x"), !sc.contains(" "), sc != "max" {
                        m.scheme = "\(n)x\(sc)"
                    }
                    if let tag = cur.pendingTag { m.extras.insert(tag, at: 0) }
                    cur.moves.append(m)
                }
                cur.pendingTag = nil
                return
            }

            // Only numbers under a movement ("3 x 15  25 kg", "43/30 kg" on the next line): its detail.
            if !cur.moves.isEmpty, let q = WodPhotoText.quantitiesOnly(rest, options: options) {
                var last = cur.moves[cur.moves.count - 1]
                let ownLog = cur.moves.contains { !$0.sets.isEmpty }
                if let s = q.scheme, last.scheme == nil || last.scheme == cur.pendingScheme { last.scheme = s }
                if let load = q.rx {
                    if ownLog { last.me = last.me ?? load } else { last.rx = last.rx ?? load }
                }
                last.extras += q.extras
                cur.moves[cur.moves.count - 1] = last
                return
            }

            if started { cur.notes.append(rest) } else { preamble.append(rest) }
        }

        mutating func finish() -> String {
            if !started, let title = preamble.last(where: { WodPhotoText.looksLikeTitle($0) && !WodPhotoText.isGenericTitle($0) }),
               cur.name == nil, !cur.moves.isEmpty {
                cur.name = title
            }
            startBlock()
            guard let firstWod = blocks.firstIndex(where: { !$0.moves.isEmpty || $0.name != nil }) else { return "" }
            var wods = blocks[firstWod...].filter { !$0.moves.isEmpty || $0.name != nil }
            // Notes before the first WOD (a warm-up) go with it; notes-only blocks after it are dropped
            // only when they are an app's tab bar.
            let loose = blocks[..<firstWod].flatMap(\.notes)
            if !loose.isEmpty { wods[0].notes = loose + wods[0].notes }
            if screenshot, var last = wods.popLast() {
                while let n = last.notes.last, WodPhotoText.looksLikeAppChrome(n) { last.notes.removeLast() }
                // A tab bar read with an icon as a number ("88 Palinsesto WOD Le tue info") looks like a
                // movement: the last ones with an app's tab names and no load go.
                while let m = last.moves.last, m.rx == nil, WodPhotoText.hasTabBarWord(m.name) { last.moves.removeLast() }
                wods.append(last)
            }
            return wods.map(render).joined(separator: "\n---\n")
        }

        func render(_ b: Block) -> String {
            var out: [String] = []
            if let d = b.date ?? sessionDate { out.append("Data: \(d)") }
            out.append("Tipo: \(type(of: b))")
            if let n = b.name { out.append("Nome: \(n)") }
            if let f = b.format { out.append("Formato: \(f)") }
            if let c = b.timeCapMin { out.append("Time cap: \(WodPhotoText.number(c))") }
            if let r = b.result { out.append("Risultato: \(r)") }
            if !b.moves.isEmpty {
                out.append("Movimenti:")
                for m in b.moves { out.append(render(m)) }
            }
            var notes = b.notes
            for m in b.moves where !m.extras.isEmpty {
                notes.append("\(m.name): \(m.extras.joined(separator: ", "))")
            }
            if !notes.isEmpty {
                out.append("Note: " + notes.map(WodPhotoText.safeNote).joined(separator: "\n"))
            }
            return out.joined(separator: "\n")
        }

        func render(_ m: Move) -> String {
            var parts = [m.name.replacingOccurrences(of: ";", with: ",")]
            var scheme = m.scheme
            var me = m.me.map(WodPhotoText.number)
            if !m.sets.isEmpty {
                let reps = m.sets.compactMap(\.reps)
                if reps.count == m.sets.count {
                    scheme = Set(reps).count == 1 && reps.count > 1 ? "\(reps.count)x\(reps[0])"
                                                                   : reps.map(String.init).joined(separator: "-")
                }
                let loads = m.sets.compactMap(\.load)
                if !loads.isEmpty {
                    me = Set(loads).count == 1 ? WodPhotoText.number(loads[0])
                                               : loads.map(WodPhotoText.number).joined(separator: "-")
                }
            }
            if let s = scheme { parts.append("reps \(s)") }
            if let rx = m.rx { parts.append("rx \(WodPhotoText.number(rx))") }
            if let me { parts.append("me \(me)") }
            return "- " + parts.joined(separator: "; ")
        }

        func type(of b: Block) -> String {
            if let t = b.type { return t }
            if sawHyrox { return "Hyrox" }
            let names = Set(b.moves.map(\.name))
            if !names.isEmpty && names.isSubset(of: ["Run", "Shuttle Run"]) { return "Running" }
            if !names.isEmpty && names.isSubset(of: ["Row"]) { return "Rowing" }
            return "CrossFit"
        }

        // MARK: Line clean-up

        /// Spaces collapsed, look-alike characters unified (× → x, ’ → ', ” → ", – → -), emoji, bullets
        /// and list numbers ("1)", "2.") dropped, and the letters OCR reads in place of digits fixed.
        static func clean(_ raw: String) -> String {
            var s = raw
            let map: [(String, String)] = [("×", "x"), ("✕", "x"), ("’", "'"), ("‘", "'"), ("′", "'"), ("´", "'"),
                                           ("`", "'"), ("”", "\""), ("“", "\""), ("″", "\""), ("–", "-"),
                                           ("—", "-"), ("−", "-"), ("\t", " "), ("|", " ")]
            for (a, b) in map { s = s.replacingOccurrences(of: a, with: b) }
            s = String(String.UnicodeScalarView(s.unicodeScalars.filter {
                !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000))
            }))
            s = s.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            for b in ["• ", "· ", "* ", "- ", "> ", "▪ ", "◦ "] where s.hasPrefix(b) && s.count > 2 {
                s = String(s.dropFirst(b.count))
            }
            // "-Metcon", "•Thruster": a bullet stuck to a word.
            if let f = s.first, "-•·".contains(f), s.dropFirst().first?.isLetter == true { s.removeFirst() }
            // "1)6-12 Pike Push Up", "2) 10 Skull Crusher", "3. Thruster" (not "22.5 kg").
            if let r = s.range(of: #"^\d{1,2}\)\s*"#, options: .regularExpression) {
                s.removeSubrange(r)
            } else if let r = s.range(of: #"^\d{1,2}\.\s+(?=[A-Za-zÀ-ÿ])"#, options: .regularExpression) {
                s.removeSubrange(r)
            }
            // "rest l' between sets", "w/l'": a lone l or I before a minute mark is a 1 ("l'affondo" is not).
            s = s.replacingOccurrences(of: #"(?<![A-Za-zÀ-ÿ0-9])[lI|](?=['"](?![A-Za-zÀ-ÿ]))"#, with: "1",
                                       options: .regularExpression)
            return fixDigits(s).trimmingCharacters(in: .whitespaces)
        }

        /// "4O0m" → "400m", "l5" → "15", "2l-15-9" → "21-15-9": in a token that is digits with a few
        /// letter look-alikes (and at least as many real digits), the look-alikes become digits.
        static func fixDigits(_ s: String) -> String {
            let swaps: [Character: Character] = ["O": "0", "o": "0", "l": "1", "I": "1", "S": "5"]
            let units = ["kg", "m", "cal", "lb", "km"]
            return s.split(separator: " ", omittingEmptySubsequences: false).map { tok -> String in
                var core = String(tok)
                var suffix = ""
                for u in units where core.lowercased().hasSuffix(u) && core.count > u.count {
                    suffix = String(core.suffix(u.count)); core = String(core.dropLast(u.count)); break
                }
                let digits = core.filter(\.isNumber).count
                let look = core.filter { swaps[$0] != nil }.count
                guard digits >= 1, look >= 1, digits >= look,
                      core.allSatisfy({ $0.isNumber || swaps[$0] != nil || "-/.,".contains($0) }) else { return String(tok) }
                return String(core.map { swaps[$0] ?? $0 }) + suffix
            }.joined(separator: " ")
        }

        /// Text that is not part of the workout: the status bar of a screenshot, single characters.
        static func isJunk(_ line: String, index: Int) -> Bool {
            if line.count <= 1 { return true }
            if !line.contains(where: { $0.isLetter || $0.isNumber }) { return true }
            let l = line.lowercased()
            if index < 3 {
                if WodPhotoText.isStatusClock(line) { return true }
                if l.range(of: #"^(\d{1,3} ?%|5g|4g|lte|wi-?fi|sos)( .*)?$"#, options: .regularExpression) != nil { return true }
            }
            return false
        }
    }

    // MARK: - Small helpers

    static func lower(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    static func number(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%g", (v * 10).rounded() / 10)
    }

    static func isStatusClock(_ line: String) -> Bool {
        line.range(of: #"^\d{1,2}[:.]\d{2}( ?[apAP][mM])?$"#, options: .regularExpression) != nil
    }

    /// A note line the import parser reads as a note: no leading bullet, not a rule line.
    static func safeNote(_ s: String) -> String {
        var t = s
        while let f = t.first, "-•*–—=_".contains(f) { t.removeFirst() }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// "Gymnastic Practice" from "gymnastic practice" or "GYMNASTIC PRACTICE"; abbreviations upper-case.
    static func titleCased(_ s: String) -> String {
        let upper: Set<String> = ["db", "kb", "bb", "ghd", "hspu", "t2b", "c2b", "rdl", "emom", "amrap", "wod", "rx"]
        return s.split(separator: " ").map { w -> String in
            let l = w.lowercased()
            if upper.contains(l) { return l.uppercased() }
            if w.contains(where: \.isNumber) || w.count > 1 && w == w.uppercased() && w.count <= 3 { return String(w) }
            return l.prefix(1).uppercased() + l.dropFirst()
        }.joined(separator: " ")
    }

    static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are literals in this file; a bad one is a programming error caught by the tests.
        (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) ?? NSRegularExpression()
    }

    static func firstMatch(_ re: NSRegularExpression, _ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    static func removing(_ re: NSRegularExpression, from s: String) -> String {
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
            .split(separator: " ").joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " :-,.;"))
    }

    static func double(_ s: String?) -> Double? {
        guard let s else { return nil }
        return Double(s.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: Dates

    static let monthNames: [String: Int] = [
        "gen": 1, "gennaio": 1, "jan": 1, "january": 1, "feb": 2, "febbraio": 2, "february": 2,
        "mar": 3, "marzo": 3, "march": 3, "apr": 4, "aprile": 4, "april": 4, "mag": 5, "maggio": 5, "may": 5,
        "giu": 6, "giugno": 6, "jun": 6, "june": 6, "lug": 7, "luglio": 7, "jul": 7, "july": 7,
        "ago": 8, "agosto": 8, "aug": 8, "august": 8, "set": 9, "settembre": 9, "sep": 9, "sept": 9, "september": 9,
        "ott": 10, "ottobre": 10, "oct": 10, "october": 10, "nov": 11, "novembre": 11, "november": 11,
        "dic": 12, "dicembre": 12, "dec": 12, "december": 12,
    ]
    static let weekdays: Set<String> = [
        "lunedi", "martedi", "mercoledi", "giovedi", "venerdi", "sabato", "domenica",
        "lun", "mar", "mer", "gio", "ven", "sab", "dom",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun", "oggi", "today",
    ]

    static let isoDate = regex(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#)
    static let fullDate = regex(#"(?<![\d.,-])(\d{1,2})(?:-(\d{1,2})-(\d{4})|[/.](\d{1,2})[/.](\d{4}|\d{2}))(?![\d.,-])"#)
    static let shortDate = regex(#"(?<![\d.,/-])(\d{1,2})[/.](\d{1,2})(?![\d.,/]|\s*(?:kg|lb|cal|m\b))"#)
    static let dayMonthDate = regex(#"\b(\d{1,2})\s+([a-z]{3,9})\.?(?:\s+(\d{4}))?\b"#)
    static let monthDayDate = regex(#"\b([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?(?:\s+(\d{4}))?\b"#)

    /// A line that is a date, possibly with a few words ("CrossFit 18/12/2026"): the day (yyyy-MM-dd) and
    /// the words beside it. A bare "9/6" or "22.5" is not a date: without a year it needs a weekday or a
    /// month name. Without a year, the most recent such day not more than a week after `now`.
    static func dateLine(_ line: String, options: Options) -> (String, String?)? {
        let l = lower(line)
        var y: Int?, m: Int?, d: Int?
        var matched: String?
        if let g = firstMatch(isoDate, l) {
            y = g[1].flatMap { Int($0) }; m = g[2].flatMap { Int($0) }; d = g[3].flatMap { Int($0) }; matched = g[0]
        } else if let g = firstMatch(fullDate, l) {
            d = g[1].flatMap { Int($0) }; m = (g[2] ?? g[4]).flatMap { Int($0) }
            y = (g[3] ?? g[5]).flatMap { Int($0) }.map { $0 < 100 ? 2000 + $0 : $0 }; matched = g[0]
        } else if let g = allMatches(dayMonthDate, l).first(where: { $0[2].flatMap { monthNames[$0] } != nil }),
                  let dd = g[1], let mon = g[2] {
            d = Int(dd); m = monthNames[mon]; y = g[3].flatMap { Int($0) }; matched = g[0]
        } else if let g = allMatches(monthDayDate, l).first(where: { $0[1].flatMap { monthNames[$0] } != nil }),
                  let mon = g[1], let dd = g[2] {
            d = Int(dd); m = monthNames[mon]; y = g[3].flatMap { Int($0) }; matched = g[0]
        }
        if matched == nil, let g = firstMatch(shortDate, l) {
            d = g[1].flatMap { Int($0) }; m = g[2].flatMap { Int($0) }; matched = g[0]
        }
        guard let whole = matched, let month = m, let day = d, (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }
        // What else the line says, without the date, weekdays and month names.
        let others = l.replacingOccurrences(of: whole, with: " ")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !isWeekday($0) && monthNames[$0] == nil && !["del", "di", "il", "the", "of"].contains($0) }
        let named = l.split(whereSeparator: { !$0.isLetter }).contains { isWeekday(String($0)) || monthNames[String($0)] != nil }
        guard y != nil || named else { return nil }
        guard others.count <= 3, !others.contains(where: { $0.first?.isNumber == true }) else { return nil }
        let cal = options.calendar
        var year = y ?? cal.component(.year, from: options.now)
        var comps = DateComponents(year: year, month: month, day: day, hour: 12)
        if y == nil, let date = cal.date(from: comps), date.timeIntervalSince(options.now) > 7 * 86_400 {
            year -= 1
            comps.year = year
        }
        guard let date = cal.date(from: comps), cal.component(.day, from: date) == day else { return nil }
        let words: String? = {
            guard !others.isEmpty else { return nil }
            // The words as written in the original line, in order.
            let originals = line.split(whereSeparator: { !$0.isLetter }).map(String.init)
                .filter { others.contains(lower($0)) }
            return originals.isEmpty ? nil : originals.joined(separator: " ")
        }()
        return (WodTextImport.dayKey(date, calendar: cal), words)
    }

    /// A weekday, also as text recognition misreads it ("MARTED" for "MARTEDÌ").
    static func isWeekday(_ w: String) -> Bool {
        if weekdays.contains(w) { return true }
        return w.count >= 5 && weekdays.contains { $0.count >= 5 && WodMovementCatalog.similarity(w, $0) >= 0.8 }
    }

    static func allMatches(_ re: NSRegularExpression, _ s: String) -> [[String?]] {
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
        }
    }

    /// "CrossFit", "Hyrox", "Weightlifting" beside a date: the session type.
    static func typeWord(_ s: String) -> String? {
        switch lower(s).replacingOccurrences(of: " ", with: "") {
        case "crossfit", "cf": return "CrossFit"
        case "hyrox": return "Hyrox"
        case "weightlifting", "pesistica", "olimpica": return "Weightlifting"
        case "running", "corsa": return "Running"
        default: return nil
        }
    }

    // MARK: Parts and sections

    /// "A) Back squat" / "B. Metcon" / "A1:" → the rest of the line. nil when the line has no part label.
    static func partLabel(_ line: String) -> String? {
        guard let g = firstMatch(regex(#"^(?:part\s*|parte\s*)?([A-F])\d?\s*[).:]\s*(.*)$"#), line),
              let letter = g[1], letter.count == 1 else { return nil }
        // "A: 10 burpees" is a part; "E: …" or "D." at the start of a sentence would be too short to tell.
        return (g[2] ?? "").trimmingCharacters(in: .whitespaces)
    }

    enum SectionKind { case warmUp, strength, part, metcon, buyInOut }

    static let sectionRe = regex(#"^(warm[\s-]?up|riscaldamento|mobility|mobilita|attivazione|cool[\s-]?down|defaticamento|stretching|strength|forza|weightlifting|pesistica|gymnastics?(?:\s+practice|\s+skill)?|ginnastica|skill(?:\s+practice)?|technique|tecnica|accessor(?:y|i|ies)(?:\s+work)?|core(?:\s+work)?|metcon|wod|conditioning|engine|endurance|finisher|buy[\s-]?in|buy[\s-]?out|cash[\s-]?out)\b\s*[:\-.]?\s*(.*)$"#)

    static func section(in line: String) -> (kind: SectionKind, label: String, rest: String)? {
        guard let g = firstMatch(sectionRe, line), let word = g[1] else { return nil }
        let w = lower(word)
        let rest = (g[2] ?? "").trimmingCharacters(in: .whitespaces)
        let kind: SectionKind
        if ["warm", "risc", "mob", "attiv", "cool", "defat", "stretch"].contains(where: w.hasPrefix) {
            kind = .warmUp
        } else if ["strength", "forza", "weight", "pesis"].contains(where: w.hasPrefix) {
            kind = .strength
        } else if ["gymn", "ginn", "skill", "techn", "tecn", "accessor", "core"].contains(where: w.hasPrefix) {
            kind = .part
        } else if w.hasPrefix("buy") || w.hasPrefix("cash") {
            kind = .buyInOut
        } else {
            kind = .metcon
        }
        // "WOD Fran" / "WOD: Cindy" names the workout: leave it for `explicitName`. "Wod Log" (a tab of an
        // app) is not a header at all.
        if kind == .metcon && w == "wod", !rest.isEmpty, movements(in: rest, options: Options()).isEmpty,
           format(in: rest) == nil {
            let colon = line.range(of: #"^wod\s*[:\-]"#, options: [.regularExpression, .caseInsensitive]) != nil
            guard colon || explicitName(in: rest) != nil || rest.hasPrefix("\"") else { return nil }
            return (kind, word, "WOD: " + rest)
        }
        return (kind, word, rest)
    }

    /// A line that ends a warm-up: a workout format other than a plain "3 rounds".
    static func endsWarmUp(_ line: String) -> Bool {
        guard let f = format(in: line), let fmt = f.format else { return false }
        return !(fmt == "For Time" && (f.note ?? "").hasSuffix("rounds") && firstMatch(forTimeRe, line) == nil)
    }

    /// Rest instructions, remarks marked with "*", the RX+/scaled option: notes, not movements.
    static func isRemark(_ line: String) -> Bool {
        if line.hasPrefix("*") { return true }
        let l = lower(line)
        if l.range(of: #"^(rx\+?|rx plus|scaled|scaling|scalato|sc|beginner|intermediate|advanced|principianti|intermedi|avanzati|note?|nb)(?=[\s:.,]|$)"#,
                   options: .regularExpression) != nil { return true }
        return l.range(of: #"\b(rest|riposo|recupero|pausa|between sets|tra le serie|tra i round)\b"#,
                       options: .regularExpression) != nil
    }

    // MARK: Formats

    struct FormatInfo { var format: String?; var capMin: Double?; var note: String?; var name: String?; var rest: String }

    static let multiAmrapRe = regex(#"(\d+)\s*x\s*(\d+(?:[.,]\d+)?)\s*(?:min(?:uti|utes?)?|')?\s*amrap\b"#)
    static let amrapRe = regex(#"\bamrap\b\s*(?:in\s*)?(\d+(?:[.,]\d+)?)?\s*(?:min(?:uti|utes?)?\b|')?|(\d+(?:[.,]\d+)?)\s*(?:min(?:uti|utes?)?|')?\s*amrap\b"#)
    static let emomRe = regex(#"\b(?:e(\d)mom|emom|otm)\b\s*(?:x\s*)?(\d+(?:[.,]\d+)?)?\s*(?:min(?:uti|utes?)?\b|')?|(\d+)\s*(?:min(?:uti|utes?)?|')?\s*(?:e(\d)mom|emom)\b"#)
    static let everyRe = regex(#"\b(?:every|ogni)\s*(\d+(?:[:.,]\d+)?)\s*(?:min(?:uti|utes?)?|'|:00)?\s*(?:x|for|per)\s*(\d+)\s*(?:rounds?|sets?|giri|serie|min(?:uti|utes?)?|')?"#)
    static let tabataRe = regex(#"\btabata\b"#)
    static let roundsRe = regex(#"\b(\d+)\s*(?:rounds?|rft|round for time|giri|turni)\b(?:\s*(?:for time|per tempo|a tempo|of|di))?"#)
    static let forTimeRe = regex(#"\b(?:for\s*time|f\.?t\.?(?=\s|$|:)|per\s*tempo|a\s*tempo|chipper)\b"#)
    static let capRe = regex(#"\(?\b(?:time\s*cap|tc|cap|tempo\s*massimo|tempo\s*limite)\b\s*[:=]?\s*(\d+(?:[.,]\d+)?)\s*(?:min(?:uti|utes?)?\b|')?\)?"#)
    static let intervalsRe = regex(#"\b(?:intervals?|intervalli)\b"#)

    /// The format a line states, with what is left of the line once the format words are taken out.
    static func format(in line: String) -> FormatInfo? {
        var info = FormatInfo(rest: line)
        var hit = false
        if let g = firstMatch(multiAmrapRe, line), let n = double(g[1]), let each = double(g[2]) {
            info.format = "AMRAP"; info.capMin = n * each; info.note = "\(number(n))x\(number(each))' AMRAP"; hit = true
            info.rest = removing(multiAmrapRe, from: info.rest)
        }
        if !hit, let g = firstMatch(amrapRe, line) {
            info.format = "AMRAP"; info.capMin = double(g[1] ?? g[2]); hit = true
            info.rest = removing(amrapRe, from: info.rest)
        }
        if !hit, let g = firstMatch(everyRe, line) {
            let every = g[1].flatMap { $0.contains(":") ? Double($0.split(separator: ":")[0]) : double($0) }
            let times = double(g[2])
            info.format = "EMOM"
            if let e = every, let t = times { info.capMin = e * t; info.note = "\(number(e))' x \(number(t))" }
            hit = true
            info.rest = removing(everyRe, from: info.rest)
        }
        if !hit, let g = firstMatch(emomRe, line) {
            info.format = "EMOM"
            let every = double(g[1] ?? g[4]) ?? 1
            if let n = double(g[2] ?? g[3]) { info.capMin = n }
            if every > 1 { info.note = "E\(number(every))MOM" }
            hit = true
            info.rest = removing(emomRe, from: info.rest)
        }
        if !hit, firstMatch(tabataRe, line) != nil {
            info.format = "Intervals"; info.capMin = 4; info.note = "Tabata"; hit = true
            info.rest = removing(tabataRe, from: info.rest)
        }
        if !hit, let g = firstMatch(roundsRe, line), let n = g[1] {
            info.format = "For Time"; info.note = "\(n) rounds"; hit = true
            info.rest = removing(roundsRe, from: info.rest)
        }
        if firstMatch(forTimeRe, info.rest) != nil {
            info.format = info.format ?? "For Time"; hit = true
            info.rest = removing(forTimeRe, from: info.rest)
        }
        if let g = firstMatch(capRe, info.rest), let v = double(g[1]) {
            info.capMin = v; hit = true
            info.rest = removing(capRe, from: info.rest)
        }
        if !hit, firstMatch(intervalsRe, line) != nil {
            info.format = "Intervals"; hit = true
            info.rest = removing(intervalsRe, from: info.rest)
        }
        guard hit else { return nil }
        // A name in quotes or a benchmark left on the format line ("FRAN - For Time").
        if let n = explicitName(in: info.rest) { info.name = n; info.rest = "" }
        info.rest = info.rest.trimmingCharacters(in: CharacterSet(charactersIn: " :-,.;()"))
        return info
    }

    // MARK: Names

    static let benchmarks: [String] = [
        "Fran", "Grace", "Isabel", "Cindy", "Mary", "Murph", "Helen", "Diane", "Elizabeth", "Karen", "Annie",
        "Jackie", "Nancy", "Amanda", "Angie", "Barbara", "Chelsea", "Eva", "Kelly", "Linda", "Lynne", "Nicole",
        "DT", "JT", "Michael", "Badger", "Nate", "Randy", "Fight Gone Bad", "Filthy Fifty", "Kalsu", "Holleyman",
        "Loredo", "Josh", "Jason", "Christine", "Lisa", "Gwen", "Candy", "Maggie", "Hope", "King Kong",
    ]

    /// "WOD: Cindy", "Nome: …", a name in quotes, or a line that is just a benchmark's name.
    static func explicitName(in line: String) -> String? {
        if let g = firstMatch(regex(#"^(?:wod|nome|name|workout|titolo|title)\s*[:\-]\s*(.+)$"#), line), let v = g[1] {
            let name = v.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return benchmarks.first(where: { lower($0) == lower(name) }) ?? name
        }
        if let g = firstMatch(regex(#"^"([^"]{2,40})"$"#), line), let v = g[1] {
            return benchmarks.first(where: { lower($0) == lower(v) }) ?? v
        }
        let l = lower(line).trimmingCharacters(in: CharacterSet(charactersIn: " \"'.!:"))
        return benchmarks.first(where: { lower($0) == l })
    }

    /// A short line of words (no numbers) that reads as a heading: "Push Day", "HYROX SIM".
    static func looksLikeTitle(_ line: String) -> Bool {
        let words = line.split(separator: " ")
        return (1...5).contains(words.count) && line.count <= 40 && !line.contains(where: \.isNumber)
            && line.contains(where: \.isLetter)
    }

    /// "Allenamento di oggi", "Workout of the day": a heading that names nothing.
    static func isGenericTitle(_ line: String) -> Bool {
        let generic: Set<String> = ["allenamento", "di", "oggi", "del", "giorno", "workout", "of", "the", "day", "today",
                                    "training", "wod", "programmazione", "programming", "sessione", "session",
                                    "sessioni", "sessions", "principale", "main", "home", "calendario", "calendar",
                                    "log", "massimali", "classe", "class", "lezione"]
        let words = lower(line).split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.allSatisfy { generic.contains($0) }
    }

    static let tabBarWords: Set<String> = ["home", "wod", "profile", "profilo", "impostazioni", "settings", "palinsesto",
                                           "calendario", "calendar", "history", "storico", "info", "account", "menu",
                                           "feed", "community", "classifica", "leaderboard", "prenota", "prenotazioni",
                                           "booking", "shop", "exercises", "esercizi", "workouts", "allenamenti"]

    /// A name with the words of an app's tab bar in it.
    static func hasTabBarWord(_ name: String) -> Bool {
        lower(name).split(whereSeparator: { !$0.isLetter }).contains { tabBarWords.contains(String($0)) }
    }

    /// The last lines of a screenshot that are an app's tab bar ("Home Palinsesto WOD Le tue info").
    static func looksLikeAppChrome(_ line: String) -> Bool {
        // Icons read as "88" or "8" are not words.
        let words = line.split(separator: " ").map(String.init).filter { !($0.count <= 3 && $0.allSatisfy(\.isNumber)) }
        if words.isEmpty { return true }
        return !words.contains(where: { $0.contains(where: \.isNumber) }) && words.count <= 6
            && words.joined(separator: " ").count <= 40 && !isRemark(line)
    }

    // MARK: Result

    static let resultRe = regex(#"^(?:time|tempo|score|risultato|result|punteggio|tempo finale|finish)\s*[:=\-]?\s*(\d.*)$"#)

    static func result(in line: String) -> String? {
        guard let g = firstMatch(resultRe, line), let v = g[1] else { return nil }
        return v.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Schemes and sets

    static let schemeOnlyRe = regex(#"^(?:reps?\s*[:\-]?\s*)?(\d+(?:\s*-\s*\d+){2,}|\d+\s*x\s*\d+(?:\s*-\s*\d+)?)\s*(?:reps?)?$"#)

    /// "21-15-9", "5-5-3-3-1", "5x5", "reps: 10-8-6" on a line of their own → the scheme.
    static func schemeOnly(_ line: String) -> String? {
        guard let g = firstMatch(schemeOnlyRe, line), let s = g[1] else { return nil }
        return s.replacingOccurrences(of: " ", with: "").lowercased()
    }

    /// "3 Sets", "4 serie", "3 sets of": the list under it is repeated.
    static func setsHeader(_ line: String) -> Int? {
        guard let g = firstMatch(regex(#"^(\d+)\s*(?:sets?|serie)(?:\s*(?:of|di|da))?\s*:?$"#), line) else { return nil }
        return g[1].flatMap { Int($0) }
    }

    static let setRowRe = regex(#"^(?:(?:set|serie)\s*)?(?:\d{1,2}\s*[.:)]?\s+)?(\d+(?:[.,]\d+)?)\s*(kg|kgs|lb|lbs)?\s*x\s*(\d+)\s*(?:reps?)?$"#)
    static let repsAtRe = regex(#"^(?:(?:set|serie)\s*\d{1,2}\s*[.:)]?\s*)?(\d+)\s*reps?\s*(?:@|x|a|con)\s*(\d+(?:[.,]\d+)?)\s*(kg|lb|lbs)?$"#)

    /// One set as gym-log apps list it: "60 kg × 10", "1  60 kg x 10", "Set 2: 70 x 8", "10 reps @ 60 kg".
    static func setRow(_ line: String) -> (reps: Int?, load: Double?)? {
        if let g = firstMatch(setRowRe, line), let w = double(g[1]), let r = g[3].flatMap({ Int($0) }) {
            let unit = g[2].map(lower)
            // "3 x 10" with no unit is sets x reps, not a set row.
            if unit == nil && w <= 10 && !lower(line).hasPrefix("set") { return nil }
            return (r, kg(w, unit: unit))
        }
        if let g = firstMatch(repsAtRe, line), let r = g[1].flatMap({ Int($0) }), let w = double(g[2]) {
            return (r, kg(w, unit: g[3].map(lower)))
        }
        return nil
    }

    // MARK: Loads

    /// Pairs boxes write in pounds without a unit (men/women).
    static let poundPairs: Set<String> = ["95/65", "135/95", "115/75", "155/105", "185/125", "205/145", "225/155",
                                          "275/185", "315/205", "53/35", "70/53", "50/35", "35/25", "20/14", "30/20"]

    static func kg(_ v: Double, unit: String?) -> Double {
        guard let u = unit, u.hasPrefix("lb") || u == "#" else { return v }
        return (v * 0.45359237 * 2).rounded() / 2
    }

    // MARK: Movements

    static let splitRe = regex(#"\s*(?:(?<!\d),|,(?!\d)|;|\s\+\s|\se\s|\sand\s|\s/\s)\s*"#)
    static let emomMinuteRe = regex(#"^(?:min(?:uto|ute)?\.?\s*\d+|m\d+|\d+(?:st|nd|rd|th)?\s*min(?:uto|ute)?|odd|even|dispari|pari)\s*[:\-.)]\s*"#)
    static let complexRe = regex(#"^(.*?)\(([^()]*\+[^()]*)\)(.*)$"#)

    /// The movements a line names, or none.
    static func movements(in line: String, options: Options) -> [Move] {
        var text = line
        var minuteNote: String?
        if let g = firstMatch(emomMinuteRe, text), let head = g[0] {
            minuteNote = head.trimmingCharacters(in: CharacterSet(charactersIn: " :-.)"))
            text = String(text.dropFirst(head.count))
        }
        func tagged(_ m: Move) -> Move {
            var m = m
            if let n = minuteNote { m.extras.insert(n, at: 0) }
            return m
        }
        // "Max (1 Burpee +2 Reverse Lunge)": a complex, one movement.
        if let g = firstMatch(complexRe, text), let inner = g[2] {
            let outer = ((g[1] ?? "") + " " + (g[3] ?? "")).trimmingCharacters(in: .whitespaces)
            let parts = inner.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            let names = parts.map { p -> String in
                guard let m = movement(in: p, options: options) else { return titleCased(p) }
                return m.scheme.map { "\($0) \(m.name)" } ?? m.name
            }
            let q = quantities(in: outer, options: options)
            var m = Move(name: names.joined(separator: " + "), scheme: q.scheme, rx: q.rx, extras: q.extras)
            if q.rest.contains(where: \.isLetter) { m.extras.append(q.rest) }
            return [tagged(m)]
        }
        // Several movements on a line: split only when every part names one ("Clean and Jerk" is one).
        let ns = text as NSString
        var parts: [String] = []
        var start = 0
        for m in splitRe.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            start = m.range.location + m.range.length
        }
        parts.append(ns.substring(from: start))
        parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let compound = WodMovementCatalog.match(text).map { $0.name.contains(" and ") && $0.score >= 1 } ?? false
        if parts.count > 1 && !compound {
            let each = parts.map { movement(in: $0, options: options) }
            if each.allSatisfy({ $0 != nil }) { return each.compactMap { $0 }.map(tagged) }
        }
        guard let m = movement(in: text, options: options) else { return [] }
        return [tagged(m)]
    }

    static let distanceRe = regex(#"(?<![\d.,/])(\d+(?:[.,]\d+)?)\s*(km|k|m|mt|mtr|metri|meters?|mi)\b"#)
    static let calRe = regex(#"(?<![\d.,])(\d+)(?:\s*/\s*(\d+))?\s*(?:cal|cals|kcal|calorie|calories)\b"#)
    static let secondsRe = regex(#"(?<![\d.,:])(\d+)\s*(?:sec|secs|secondi|s\b|")"#)
    static let minutesRe = regex(#"(?<![\d.,:/])(\d+(?:[.,]\d+)?)\s*(?:min|minuti|minutes?|')(?!\w)"#)
    static let clockRe = regex(#"(?<![\d:])(\d{1,2}:\d{2})(?![\d:])"#)
    static let loadRe = regex(#"(?:@\s*)?(?:(\d)\s*x\s*)?(\d+(?:[.,]\d+)?)(?:\s*/\s*(\d+(?:[.,]\d+)?))?\s*(kg|kgs|lb|lbs|#)(?!\w)"#)
    static let pairRe = regex(#"\(?(?<![\d.,])(\d+(?:[.,]\d+)?)\s*/\s*(\d+(?:[.,]\d+)?)\)?(?![\d\w"'%])"#)
    static let atLoadRe = regex(#"@\s*(\d+(?:[.,]\d+)?)(?!\s*%)(?![\d.,])"#)
    static let percentRe = regex(#"@?\s*(\d{2,3}(?:[.,]\d+)?)\s*%"#)
    static let heightRe = regex(#"(\d+)(?:\s*/\s*(\d+))?\s*(?:"|cm\b|inch)"#)
    static let setsRepsRe = regex(#"(?<![\d.,/])(\d+)\s*x\s*(\d+(?:\s*-\s*\d+)?)(?![\d.,]|\s*(?:kg|lb))"#)
    static let ladderRe = regex(#"(?<![\d.,/])(\d+(?:\s*-\s*\d+){1,})(?![\d.,]|\s*(?:kg|lb|%|m\b|cal))"#)
    static let maxRe = regex(#"\b(max(?:\s*reps?)?|max effort|massim[oei])\b"#)
    static let sideRe = regex(#"\b(per lato|per gamba|per braccio|each side|each leg|each arm|per side|e/s|e/l)\b"#)
    static let remarkTokenRe = regex(#"\*\s*([a-z][\w'-]*)"#)
    static let leadPairRe = regex(#"^\s*(\d+)\s*/\s*(\d+)\s+(?!cal|kg|lb|m\b|km\b)(?=[a-zà-ÿ])"#)
    static let leadCountRe = regex(#"^(\d+)\s*(?:x\s+|reps?\s+|ripetizioni\s+)?(?=[a-zà-ÿ])"#)
    static let trailingXRe = regex(#"\bx\s*(\d+)\s*$"#)

    /// The numbers of a piece of text: scheme, load, detail, and the words left once they are taken out.
    static func quantities(in text: String, options: Options) -> (scheme: String?, rx: Double?, extras: [String], rest: String) {
        var s = text
        var scheme: String?
        var rx: Double?
        var extras: [String] = []

        func take(_ re: NSRegularExpression) -> [String?]? {
            guard let g = firstMatch(re, s) else { return nil }
            if let whole = g[0], let r = s.range(of: whole) { s.replaceSubrange(r, with: " ") }
            return g
        }
        func pick(_ a: String?, _ b: String?) -> String? { options.femaleLoads ? (b ?? a) : a }

        while let g = take(remarkTokenRe), let w = g[1] { extras.append("*" + w) }
        // "8/8 Banded Front Raise": reps per side, not a load.
        if let g = take(leadPairRe), let a = g[1], let b = g[2] { scheme = "\(a)/\(b)" }
        // Loads with a unit first, so "2x22,5 kg" is not read as sets x reps.
        if let g = take(loadRe), let v = double(pick(g[2], g[3])) {
            let unit = g[4].map(lower)
            rx = kg(v, unit: unit)
            // The written load is kept when it says more than the number: a pair, a count, pounds.
            if g[1] != nil || g[3] != nil || unit?.hasPrefix("lb") == true || unit == "#" {
                let shown = g[3].map { "\(g[2] ?? "")/\($0)" } ?? (g[2] ?? "")
                extras.append((g[1].map { "\($0)x" } ?? "") + shown + " " + (unit ?? "kg"))
            }
        }
        if let g = take(calRe), let a = g[1] {
            scheme = "\(pick(a, g[2]) ?? a) cal"
            if let b = g[2] { extras.append("\(a)/\(b) cal") }
        }
        if let g = take(percentRe), let p = g[1] { extras.append("@\(p)%") }
        if let g = take(heightRe), let a = g[1] { extras.append(g[2].map { "\(a)/\($0)\"" } ?? "\(a)\"") }
        if rx == nil, let g = take(pairRe), let a = g[1], let b = g[2] {
            let isPounds = options.barePairsInPounds && poundPairs.contains("\(a)/\(b)")
            if let v = double(pick(a, b)) { rx = kg(v, unit: isPounds ? "lb" : nil) }
            extras.append(isPounds ? "\(a)/\(b) lb" : "\(a)/\(b) kg")
        }
        if rx == nil, let g = take(atLoadRe), let v = double(g[1]) { rx = v }
        if scheme == nil, let g = take(distanceRe), let v = g[1], let u = g[2].map(lower) {
            scheme = (u == "km" || u == "k") ? "\(v) km" : (u == "mi" ? "\(v) mi" : "\(v) m")
        }
        if scheme == nil, let g = take(clockRe), let v = g[1] { scheme = v }
        if scheme == nil, let g = take(secondsRe), let v = g[1] { scheme = "\(v) s" }
        if scheme == nil, let g = take(minutesRe), let v = g[1] { scheme = "\(v) min" }
        if let g = take(setsRepsRe), let a = g[1], let b = g[2] {
            let sx = "\(a)x\(b.replacingOccurrences(of: " ", with: ""))"
            scheme = scheme.map { "\(sx) \($0)" } ?? sx
        }
        if scheme == nil, let g = take(ladderRe), let v = g[1] { scheme = v.replacingOccurrences(of: " ", with: "") }
        if scheme == nil, take(maxRe) != nil { scheme = "max" }
        if let g = take(sideRe), let v = g[1] { extras.append(v) }
        if scheme == nil, let g = take(trailingXRe), let v = g[1] { scheme = v }
        let rest = s.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " :-,.;()@"))
        return (scheme, rx, extras, rest)
    }

    /// A line with numbers and no movement name ("3 x 15  25 kg"), or nil.
    static func quantitiesOnly(_ line: String, options: Options) -> (scheme: String?, rx: Double?, extras: [String])? {
        let q = quantities(in: line, options: options)
        guard q.scheme != nil || q.rx != nil else { return nil }
        let words = WodMovementCatalog.words(of: q.rest).filter { !fillerWords.contains($0) && $0.first?.isNumber == false }
        guard words.isEmpty else { return nil }
        return (q.scheme, q.rx, q.extras)
    }

    /// One movement in a piece of text, or nil when the text names none.
    static func movement(in text: String, options: Options) -> Move? {
        var q = quantities(in: text, options: options)
        var s = q.rest
        var count: String?
        if let g = firstMatch(leadCountRe, s), let whole = g[0], let n = g[1] {
            count = n
            s = String(s.dropFirst(whole.count)).trimmingCharacters(in: .whitespaces)
        } else if let g = firstMatch(regex(#"^(.*\D)\s+(\d+)$"#), s), let head = g[1], let n = g[2],
                  WodMovementCatalog.match(head) != nil {
            count = n; s = head // "Burpees 15": a count after the name.
        }
        // What is left of the name: words, not numbers.
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " :-,.;()@"))

        let name: String
        if let m = WodMovementCatalog.match(s) {
            let words = WodMovementCatalog.words(of: s)
            let before = words[..<m.wordRange.lowerBound].filter { !fillerWords.contains($0) }
            let after = words[m.wordRange.upperBound...].filter { !fillerWords.contains($0) && $0.count > 1 }
            // Words written before the movement describe it ("Strict Pull-up", "Banded Front Raise",
            // "DB Lying Skull Crusher"): kept, as written, unless the catalog already names the pair.
            if !before.isEmpty && before.count <= 4 && m.score >= 1 {
                let originals = s.split(separator: " ").map(String.init)
                let prefixWords = originals.prefix { w in
                    !WodMovementCatalog.words(of: w).contains(where: { words[m.wordRange].contains($0) })
                }
                let prefix = titleCased(prefixWords.joined(separator: " "))
                name = prefix.isEmpty ? m.name : "\(prefix) \(m.name)"
            } else {
                name = m.name
            }
            if !after.isEmpty && after.count <= 3 && m.score >= 1 { q.extras.append(after.joined(separator: " ")) }
        } else {
            // Unknown movement: a count or scheme in front of a few words still reads as one ("12 Devil Press").
            let letters = s.filter(\.isLetter).count
            guard count != nil || q.scheme != nil || q.rx != nil, letters >= 3, s.split(separator: " ").count <= 6,
                  format(in: s) == nil else { return nil }
            name = titleCased(s)
        }
        var scheme = q.scheme
        if let c = count { scheme = scheme.map { "\(c) \($0)" } ?? c }
        return Move(name: name, scheme: scheme, rx: q.rx, extras: q.extras)
    }

    static let fillerWords: Set<String> = ["of", "the", "with", "di", "con", "da", "al", "alla", "a", "in", "rep",
                                           "ripetizioni", "set", "serie", "barbell", "bilanciere", "and", "e", "x",
                                           "per", "for", "kg", "lb", "cal", "m", "unbroken", "ub", "w"]
}
