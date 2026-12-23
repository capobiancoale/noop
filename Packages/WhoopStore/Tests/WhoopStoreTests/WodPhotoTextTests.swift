import XCTest
import WhoopStore

/// The workout reader behind "Import WODs → From a photo": recognized lines in, WODs out (through the same
/// `WodTextImport.parse` the import screen uses). The line lists are what Vision read from real pictures:
/// a screenshot of a box's app, a tilted photo of that screen, whiteboard and chalkboard photos, gym-log
/// app screenshots, a chat message, a story and a notebook page.
final class WodPhotoTextTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))! }

    private func wods(_ lines: [String], female: Bool = false, pounds: Bool = false) -> [WodLogRow] {
        let options = WodPhotoText.Options(femaleLoads: female, barePairsInPounds: pounds, now: now, calendar: calendar)
        return WodTextImport.parse(WodPhotoText.labelled(from: lines, options: options), now: now, calendar: calendar)
    }

    private func names(_ w: WodLogRow) -> [String] { w.movements.map(\.name) }
    private func scheme(_ m: WodMovement) -> String? { m.scheme ?? m.reps.map(String.init) }

    // MARK: A box's app (screenshot) and a photo of the same screen

    static let boxApp = [
        "23:12", "44", "= Sessioni Wod Log Massimali", "Principale", "< 18-12-2026", "CrossFit 18/12/2026", "For Time",
        "-Gymnastic Practice", "12' Emom", "1)6-12 Feet Elevated Pike Push Up", "2)10 Db Lying Skull Crusher *ahafa",
        "3)16 Russian Twist", "4)5 Strict Pull Ups *ahafa", "- Accessory", "3 Sets", "8/8 Banded Front Raise",
        "12 Db Bent Over Reverse Fly", "*rest l' between sets", "- Metcon", "2x3' Amrap w/l' Rest between sets",
        "Max Dual Db Hang C&J2x17,5/10kg", "Max (1 Burpee +2 Reverse Lunge)", "Rx+ 2x22,5/15kg", "88", "8",
        "Home Palinsesto WOD Le tue info",
    ]

    static let tiltedPhotoOfBoxApp = [
        "23:12", "Massimali", "Sessioni Wod Log", "Principale", "18-12-2026", "<", "CrossFit 18/12/2026", "For Time",
        "-Gymnastic Practice", "12' Emom", "1)6-12 Feet Elevated Pike Push Up", "2)10 Db Lying Skull Crusher *ahafa",
        "3)16 Russian Twist", "4) 5 Strict Pull Ups *ahafa", "- Accessory", "3 Sets", "8/8 Banded Front Raise",
        "12 Db Bent Over Reverse Fly", "*rest T between sets", "-Metcon", "2x3 Amrap w/T Rest between sets",
        "Max Dual Db Hang C&.J2x17,5/10kg", "Max (1 Burpee +2 Reverse Lunge)", "Rx+ 2x22,5/15kg",
        "88 Palinsesto WOD Le tue into", "Home",
    ]

    private func assertBoxAppDay(_ result: [WodLogRow], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.map(\.title), ["Gymnastic Practice", "Accessory", "Metcon"], file: file, line: line)
        XCTAssertEqual(result.map(\.day), ["2026-12-18", "2026-12-18", "2026-12-18"], file: file, line: line)
        XCTAssertEqual(result.map(\.type), ["CrossFit", "CrossFit", "CrossFit"], file: file, line: line)
        guard result.count == 3 else { return }
        let (gym, acc, met) = (result[0], result[1], result[2])

        XCTAssertEqual(gym.format, "EMOM", file: file, line: line)
        XCTAssertEqual(gym.timeCapS, 12 * 60, file: file, line: line)
        XCTAssertEqual(names(gym), ["Feet Elevated Pike Push-up", "DB Lying Skull Crusher", "Russian Twist",
                                    "Strict Pull-up"], file: file, line: line)
        XCTAssertEqual(gym.movements.map(scheme), ["6-12", "10", "16", "5"], file: file, line: line)

        XCTAssertEqual(names(acc), ["Banded Front Raise", "DB Bent Over Reverse Fly"], file: file, line: line)
        XCTAssertEqual(acc.movements.map(scheme), ["3x8/8", "3x12"], file: file, line: line)

        XCTAssertEqual(met.format, "AMRAP", file: file, line: line)
        XCTAssertEqual(met.timeCapS, 6 * 60, file: file, line: line)
        XCTAssertEqual(names(met), ["Dual DB Hang Clean and Jerk", "1 Burpee + 2 Reverse Lunge"], file: file, line: line)
        XCTAssertEqual(met.movements.map(scheme), ["max", "max"], file: file, line: line)
        XCTAssertEqual(met.movements.first?.rxWeightKg, 17.5, file: file, line: line)
        // The RX+ option stays as a note; the app's tab bar does not.
        XCTAssertTrue(met.notes?.contains("Rx+ 2x22,5/15kg") == true, file: file, line: line)
        XCTAssertFalse(met.notes?.contains("Palinsesto") == true, file: file, line: line)
        XCTAssertFalse(met.notes?.contains("88") == true, file: file, line: line)
    }

    func testBoxAppScreenshotBecomesOneWodPerPart() {
        assertBoxAppDay(wods(Self.boxApp))
    }

    func testTiltedPhotoOfTheScreenReadsTheSame() {
        assertBoxAppDay(wods(Self.tiltedPhotoOfBoxApp))
    }

    func testMisreadMinuteMarkIsFixedInNotes() {
        let acc = wods(Self.boxApp)[1]
        XCTAssertTrue(acc.notes?.contains("rest 1' between sets") == true)
    }

    func testWomenTakeTheSecondLoadOfAPair() {
        let met = wods(Self.boxApp, female: true)[2]
        XCTAssertEqual(met.movements.first?.rxWeightKg, 10)
        let fran = wods(["WOD \"FRAN\"", "21-15-9", "Thrusters 43/30 kg", "Pull-ups"], female: true)
        XCTAssertEqual(fran.first?.movements.first?.rxWeightKg, 30)
    }

    // MARK: Whiteboards and chalkboards

    func testWhiteboardFran() {
        let result = wods(["LUNEDI 15/12", "WOD \"FRAN\"", "21-15-9", "Thrusters 43/30 kg", "Pull-ups", "Time cap 8'"])
        XCTAssertEqual(result.count, 1)
        guard let fran = result.first else { return }
        XCTAssertEqual(fran.title, "Fran")
        XCTAssertEqual(fran.day, "2026-12-15")
        XCTAssertEqual(fran.format, "For Time")
        XCTAssertEqual(fran.timeCapS, 8 * 60)
        XCTAssertEqual(names(fran), ["Thruster", "Pull-up"])
        XCTAssertEqual(fran.movements.map(\.scheme), ["21-15-9", "21-15-9"])
        XCTAssertEqual(fran.movements.first?.rxWeightKg, 43)
    }

    func testMisreadWeekdayStillDatesTheBoardAndPartsSplit() {
        let result = wods(["MARTED 16 DIC", "Strength", "Front Squat 4x4 @ 80%", "Metcon \"Cindy\"", "AMRAP 20'",
                           "5 Pull up", "10 Push up", "15 Air squat"])
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        XCTAssertEqual(result.map(\.day), ["2026-12-16", "2026-12-16"])
        XCTAssertEqual(result[0].format, "Strength")
        XCTAssertEqual(names(result[0]), ["Front Squat"])
        XCTAssertEqual(result[0].movements.first?.scheme, "4x4")
        XCTAssertEqual(result[1].title, "Cindy")
        XCTAssertEqual(result[1].format, "AMRAP")
        XCTAssertEqual(result[1].timeCapS, 20 * 60)
        XCTAssertEqual(names(result[1]), ["Pull-up", "Push-up", "Air Squat"])
        XCTAssertEqual(result[1].movements.map(\.reps), [5, 10, 15])
    }

    func testBarePairIsKilosUnlessTheAthleteUsesPounds() {
        let lines = ["E2MOM 16", "5 Power Snatch 50/35", "10 Lateral Burpees"]
        let metric = wods(lines)
        XCTAssertEqual(metric.first?.format, "EMOM")
        XCTAssertEqual(metric.first?.timeCapS, 16 * 60)
        XCTAssertEqual(metric.first.map(names), ["Power Snatch", "Lateral Burpee"])
        XCTAssertEqual(metric.first?.movements.first?.rxWeightKg, 50)
        XCTAssertEqual(wods(lines, pounds: true).first?.movements.first?.rxWeightKg, 22.5)
    }

    func testNotebookWithPoundsAndAbbreviations() {
        let result = wods(["Deadlift 5-5-3-3-1 @ 225/155 Lb", "then:", "3 rounds for time", "10 T2B", "15 HSPU",
                           "20 Box jumps 24/20\"", "Double-unders x 50"])
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        XCTAssertEqual(names(result[0]), ["Deadlift"])
        XCTAssertEqual(result[0].movements.first?.scheme, "5-5-3-3-1")
        XCTAssertEqual(result[0].movements.first?.rxWeightKg, 102)   // 225 lb
        XCTAssertEqual(result[1].format, "For Time")
        XCTAssertEqual(names(result[1]), ["Toes-to-Bar", "Handstand Push-up", "Box Jump", "Double Under"])
        XCTAssertEqual(result[1].movements.map(\.reps), [10, 15, 20, 50])
    }

    // MARK: Screenshots of apps, chats and posts

    func testGymLogSetsBecomeSchemeAndLoads() {
        let result = wods(["9:41", "5G 87%", "Push Day", "Monday, 15 December 2026", "Bench Press (Barbell)",
                           "1 60 kg × 10", "2 70 kg × 8", "3 80 kg × 6", "Overhead Press (Dumbbell)", "1 20 kg × 12",
                           "2 22.5 kg × 10", "Tricep Pushdown", "3 × 15 25 kg", "Home History Exercises Profile"])
        XCTAssertEqual(result.count, 1)
        guard let w = result.first else { return }
        XCTAssertEqual(w.title, "Push Day")
        XCTAssertEqual(w.day, "2026-12-15")
        XCTAssertEqual(names(w), ["Bench Press", "Dumbbell Shoulder Press", "Tricep Pushdown"])
        XCTAssertEqual(w.movements.map(\.scheme), ["10-8-6", "12-10", "3x15"])
        XCTAssertEqual(w.movements.map(\.weightKg), [80, 22.5, 25])
        XCTAssertEqual(w.movements.first?.notes, "60-70-80 kg")
    }

    func testSetRowsAndANumbersLineUnderAMovement() {
        let w = wods(["9:12", "Leg Day", "Back Squat", "Set 1 100 kg × 5", "Set 2 110 kg x 5", "Set 3 120 kg x 3",
                      "Romanian Deadlift", "3 × 10 @ 80 kg", "Walking Lunges", "3 × 12 each leg"]).first
        XCTAssertEqual(w.map(names), ["Back Squat", "Romanian Deadlift", "Lunge"])
        XCTAssertEqual(w?.movements.map(\.scheme), ["5-5-3", "3x10", "3x12"])
        XCTAssertEqual(w?.movements.map(\.weightKg), [120, 80, nil])
    }

    func testChatMessageWarmUpGoesToNotes() {
        let result = wods(["18:05", "Allenamento di oggi", "Riscaldamento: 3 giri 10 air squat, 10 piegamenti",
                           "EMOM 10'", "min 1: 12 cal vogatore", "min 2: 8 power clean 60/40kg",
                           "Buy out: 50 double under"])
        XCTAssertEqual(result.count, 1)
        guard let w = result.first else { return }
        XCTAssertEqual(w.format, "EMOM")
        XCTAssertEqual(w.timeCapS, 10 * 60)
        XCTAssertEqual(names(w), ["Row", "Power Clean", "Double Under"])
        XCTAssertEqual(w.movements.map(scheme), ["12 cal", "8", "50"])
        XCTAssertEqual(w.movements[1].rxWeightKg, 60)
        XCTAssertTrue(w.notes?.contains("Riscaldamento") == true)
    }

    func testHyroxStoryWithDistances() {
        let w = wods(["HYROX SIM", "1000m SkiErg", "50m Sled Push", "50m Sled Pull", "80m Burpee Broad Jump",
                      "1000m Row", "200m Farmers Carry 2x24kg", "100m Sandbag Lunges 20kg", "100 Wall Balls 6kg"]).first
        XCTAssertEqual(w?.type, "Hyrox")
        XCTAssertEqual(w.map(names), ["Ski Erg", "Sled Push", "Sled Pull", "Burpee Broad Jump", "Row", "Farmer Carry",
                                      "Sandbag Lunge", "Wall Ball"])
        XCTAssertEqual(w?.movements.map(scheme), ["1000 m", "50 m", "50 m", "80 m", "1000 m", "200 m", "100 m", "100"])
        XCTAssertEqual(w?.movements.map(\.rxWeightKg), [nil, nil, nil, nil, nil, 24, 20, 6])
    }

    func testChipperWithWarmUpInABoxApp() {
        let result = wods(["12:30", "Sessioni Wod Log Massimali", "Principale", "20-12-2026", "CrossFit 20/12/2026",
                           "For Time", "-Riscaldamento", "2 giri: 200m corsa, 10 air squat", "-WOD", "50-40-30-20-10",
                           "Double Unders", "Sit Ups", "TC 15'", "Home Palinsesto WOD Le tue info"])
        XCTAssertEqual(result.count, 1)
        guard let w = result.first else { return }
        XCTAssertEqual(w.day, "2026-12-20")
        XCTAssertEqual(w.format, "For Time")
        XCTAssertEqual(w.timeCapS, 15 * 60)
        XCTAssertEqual(names(w), ["Double Under", "Sit-up"])
        XCTAssertEqual(w.movements.map(\.scheme), ["50-40-30-20-10", "50-40-30-20-10"])
        XCTAssertTrue(w.notes?.contains("2 giri: 200m corsa, 10 air squat") == true)
    }

    func testTextWithoutAWorkoutGivesNothing() {
        XCTAssertEqual(WodPhotoText.labelled(from: ["Buongiorno a tutti", "Ci vediamo domani"]), "")
        XCTAssertEqual(WodPhotoText.labelled(from: []), "")
    }

    // MARK: Movement catalog

    func testCatalogMatchesAliasesItalianAndMisreadings() {
        XCTAssertEqual(WodMovementCatalog.match("T2B")?.name, "Toes-to-Bar")
        XCTAssertEqual(WodMovementCatalog.match("trazioni")?.name, "Pull-up")
        XCTAssertEqual(WodMovementCatalog.match("Clean & Jerk")?.name, "Clean and Jerk")
        XCTAssertEqual(WodMovementCatalog.match("Thruter")?.name, "Thruster")
        XCTAssertEqual(WodMovementCatalog.match("Wal Balls")?.name, "Wall Ball")
        XCTAssertEqual(WodMovementCatalog.match("DB Snatch")?.name, "Dumbbell Snatch")
        // Short words only match exactly: "rov" is not "row", "rum" is not "run".
        XCTAssertNil(WodMovementCatalog.match("rov"))
        XCTAssertNil(WodMovementCatalog.match("rum"))
        XCTAssertTrue(WodMovementCatalog.vocabulary.contains("Thruster"))
        XCTAssertTrue(WodMovementCatalog.vocabulary.contains("AMRAP"))
    }
}
