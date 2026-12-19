@testable import DailyHangul
import XCTest

final class WeeklyReviewTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Montag
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 10))!
    }

    // Referenz-„heute": Do 23.7.2026.
    // → aktuelle Woche ab Mo 20.7.; letzte abgeschlossene Woche = 13.–19.7.;
    //   Vorwoche = 6.–12.7.
    private let today = DateComponents(year: 2026, month: 7, day: 23)

    private func review(_ log: WeeklyActivity, streak: Int = 0) -> WeeklyReview {
        log.lastCompletedWeekReview(asOf: cal.date(from: today)!, calendar: cal, streak: streak)
    }

    private func record(_ log: WeeklyActivity, _ id: UUID, learned: Bool = false,
                        correct: Bool = true, on date: Date) -> WeeklyActivity {
        log.recording(wordID: id, becameLearned: learned, correct: correct, on: date, calendar: cal)
    }

    // MARK: - Leerer Log / Neuinstallation

    func testEmptyLogHasNoActivity() {
        let r = review(WeeklyActivity())
        XCTAssertEqual(r.practicedCount, 0)
        XCTAssertEqual(r.newlyLearnedCount, 0)
        XCTAssertNil(r.deltaPercent)
        XCTAssertFalse(r.hasActivity)
    }

    // MARK: - Zählung der letzten abgeschlossenen Woche

    func testPracticedIsSummedPerDayAcrossWeek() {
        let a = UUID(), b = UUID()
        var log = WeeklyActivity()
        log = record(log, a, on: day(2026, 7, 14)) // Di: {a} → 1
        log = record(log, a, on: day(2026, 7, 15)) // Mi: dasselbe Wort erneut zählt am neuen Tag
        log = record(log, b, on: day(2026, 7, 15)) // Mi: {a, b} → 2
        let r = review(log)
        // Pro-Tag distinct aufsummiert: 1 (Di) + 2 (Mi) = 3.
        XCTAssertEqual(r.practicedCount, 3)
        XCTAssertTrue(r.hasActivity)
    }

    func testSameWordSameDayCountedOnce() {
        let a = UUID()
        var log = WeeklyActivity()
        log = record(log, a, on: day(2026, 7, 14))
        log = record(log, a, on: day(2026, 7, 14))
        XCTAssertEqual(review(log).practicedCount, 1)
    }

    func testNewlyLearnedIsSummedAcrossTheWeek() {
        var log = WeeklyActivity()
        log = record(log, UUID(), learned: true, on: day(2026, 7, 14))
        log = record(log, UUID(), learned: true, on: day(2026, 7, 16))
        log = record(log, UUID(), learned: false, on: day(2026, 7, 16))
        XCTAssertEqual(review(log).newlyLearnedCount, 2)
    }

    func testCurrentWeekIsNotCountedInReview() {
        // 21.7. liegt in der laufenden Woche → gehört nicht zum Rückblick.
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 21))
        XCTAssertEqual(review(log).practicedCount, 0)
    }

    func testStreakIsPassedThrough() {
        XCTAssertEqual(review(WeeklyActivity(), streak: 7).streak, 7)
    }

    // MARK: - Vergleich zur Vorwoche

    func testDeltaComparesToPreviousWeek() {
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 8)) // Vorwoche: 1 Wort
        log = record(log, UUID(), on: day(2026, 7, 14)) // letzte Woche: 2 Wörter
        log = record(log, UUID(), on: day(2026, 7, 15))
        XCTAssertEqual(review(log).deltaPercent, 100) // +100 %
    }

    func testDeltaIsNilWithoutPreviousWeekData() {
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 14)) // nur letzte Woche
        XCTAssertNil(review(log).deltaPercent)
    }

    func testDeltaNegativeWhenLessThanPreviousWeek() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var log = WeeklyActivity()
        for id in [a, b, c, d] { log = record(log, id, on: day(2026, 7, 8)) } // Vorwoche: 4
        log = record(log, UUID(), on: day(2026, 7, 14)) // letzte Woche: 1
        XCTAssertEqual(review(log).deltaPercent, -75) // (1-4)/4 = -75 %
    }

    // MARK: - Laufende Woche (Wochenziel)

    private func currentWeek(_ log: WeeklyActivity) -> (practiced: Int, learned: Int) {
        log.currentWeekTotals(asOf: cal.date(from: today)!, calendar: cal)
    }

    func testCurrentWeekSumsPractisedPerDay() {
        let a = UUID(), b = UUID()
        var log = WeeklyActivity()
        log = record(log, a, on: day(2026, 7, 20)) // Mo: {a} → 1
        log = record(log, a, on: day(2026, 7, 21)) // Di: dasselbe Wort zählt am neuen Tag
        log = record(log, b, on: day(2026, 7, 21)) // Di: {a, b} → 2
        // Pro-Tag distinct aufsummiert: 1 (Mo) + 2 (Di) = 3.
        XCTAssertEqual(currentWeek(log).practiced, 3)
    }

    func testCurrentWeekSumsNewlyLearned() {
        var log = WeeklyActivity()
        log = record(log, UUID(), learned: true, on: day(2026, 7, 20))
        log = record(log, UUID(), learned: true, on: day(2026, 7, 23))
        log = record(log, UUID(), learned: false, on: day(2026, 7, 23))
        XCTAssertEqual(currentWeek(log).learned, 2)
    }

    func testCurrentWeekExcludesPreviousWeek() {
        // Eintrag der letzten abgeschlossenen Woche zählt NICHT zur laufenden Woche.
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 14))
        XCTAssertEqual(currentWeek(log).practiced, 0)
    }

    func testEmptyLogHasNoCurrentWeekProgress() {
        let totals = currentWeek(WeeklyActivity())
        XCTAssertEqual(totals.practiced, 0)
        XCTAssertEqual(totals.learned, 0)
    }

    // MARK: - Heutiger Tag (Tagesziel)

    func testDayTotalsCountsOnlyThatDay() {
        let a = UUID(), b = UUID()
        let todayDate = cal.date(from: today)! // Do 23.7.
        var log = WeeklyActivity()
        log = record(log, a, on: todayDate)
        log = record(log, b, on: day(2026, 7, 21)) // anderer Tag derselben Woche
        let totals = log.dayTotals(on: todayDate, calendar: cal)
        XCTAssertEqual(totals.practiced, 1)
    }

    func testDayTotalsIsZeroForDayWithoutEntry() {
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 21))
        let totals = log.dayTotals(on: cal.date(from: today)!, calendar: cal)
        XCTAssertEqual(totals.practiced, 0)
        XCTAssertEqual(totals.learned, 0)
    }

    // MARK: - Aufbewahrung

    func testOldEntriesArePrunedOnRecord() {
        let old = day(2026, 6, 1)
        var log = WeeklyActivity()
        log = record(log, UUID(), on: old)
        // Ein neuer Eintrag weit später prunt den alten (> retentionDays entfernt).
        let recent = cal.date(byAdding: .day, value: WeeklyActivity.retentionDays + 1, to: old)!
        log = record(log, UUID(), on: recent)
        XCTAssertFalse(log.days.contains { $0.day == CalendarDay(old, calendar: cal) },
                       "Einträge älter als retentionDays werden entfernt")
    }

    func testEntriesWithinRetentionAreKept() {
        let base = cal.date(from: today)!
        var log = WeeklyActivity()
        // Eintrag knapp innerhalb des (jetzt 91-tägigen) Fensters bleibt erhalten.
        let within = cal.date(byAdding: .day, value: -(WeeklyActivity.retentionDays - 1), to: base)!
        log = record(log, UUID(), on: within)
        log = record(log, UUID(), on: base) // prunt relativ zu heute
        XCTAssertTrue(log.days.contains { $0.day == CalendarDay(within, calendar: cal) },
                      "Einträge innerhalb retentionDays bleiben erhalten")
        XCTAssertEqual(WeeklyActivity.retentionDays, 91)
    }

    // MARK: - Wochenserie (Lernkurve #40)

    private func series(_ log: WeeklyActivity, weeks: Int) -> [WeekBucket] {
        log.weeklySeries(weeks: weeks, asOf: cal.date(from: today)!, calendar: cal)
    }

    func testWeeklySeriesReturnsRequestedNumberOfWeeksOldestFirst() {
        let buckets = series(WeeklyActivity(), weeks: 12)
        XCTAssertEqual(buckets.count, 12)
        // Aufsteigend sortiert (älteste zuerst), lückenlos im 7-Tage-Raster.
        for pair in zip(buckets, buckets.dropFirst()) {
            XCTAssertEqual(cal.date(byAdding: .day, value: 7, to: pair.0.weekStart), pair.1.weekStart)
        }
        // Letzter Bucket ist die laufende Woche (Mo 20.7.).
        XCTAssertEqual(buckets.last?.weekStart, cal.startOfWeek(for: cal.date(from: today)!))
    }

    func testWeeklySeriesFillsWeeksWithoutActivityAsZero() {
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 21)) // nur laufende Woche
        let buckets = series(log, weeks: 4)
        XCTAssertEqual(buckets.last?.practiced, 1)
        // Die drei Wochen davor ohne Aktivität → 0, keine Auslassung.
        XCTAssertEqual(buckets.dropLast().map(\.practiced), [0, 0, 0])
        XCTAssertFalse(buckets.dropLast().contains { $0.hasActivity })
    }

    func testWeeklySeriesSumsPractisedPerDay() {
        let a = UUID(), b = UUID()
        var log = WeeklyActivity()
        log = record(log, a, on: day(2026, 7, 14)) // Di: {a} → 1
        log = record(log, a, on: day(2026, 7, 15)) // Mi: dasselbe Wort zählt am neuen Tag
        log = record(log, b, on: day(2026, 7, 15)) // Mi: {a, b} → 2
        // Woche 13.–19.7.: pro-Tag distinct aufsummiert = 1 + 2 = 3.
        let week = series(log, weeks: 12).first { cal.isDate($0.weekStart, inSameDayAs: day(2026, 7, 13)) }
        XCTAssertEqual(week?.practiced, 3)
    }

    // MARK: - Trefferquote (Lernkurve #40)

    func testWeeklyAccuracyAggregatesCorrectAndWrong() {
        var log = WeeklyActivity()
        log = record(log, UUID(), correct: true, on: day(2026, 7, 14))
        log = record(log, UUID(), correct: true, on: day(2026, 7, 15))
        log = record(log, UUID(), correct: false, on: day(2026, 7, 16))
        let week = series(log, weeks: 12).first { cal.isDate($0.weekStart, inSameDayAs: day(2026, 7, 13)) }
        XCTAssertEqual(week?.correct, 2)
        XCTAssertEqual(week?.wrong, 1)
        XCTAssertEqual(week?.accuracy, 67) // 2/3 gerundet
    }

    func testWeeklyAccuracyIsNilWithoutAnswers() {
        let buckets = series(WeeklyActivity(), weeks: 4)
        XCTAssertTrue(buckets.allSatisfy { $0.accuracy == nil })
    }

    // MARK: - Tagesmengen (Heatmap #54)

    private func daily(_ log: WeeklyActivity, days: Int) -> [Date: Int] {
        log.dailyPracticed(days: days, asOf: cal.date(from: today)!, calendar: cal)
    }

    func testDailyPractisedReturnsCountsPerDay() {
        let a = UUID(), b = UUID()
        var log = WeeklyActivity()
        log = record(log, a, on: day(2026, 7, 21))
        log = record(log, b, on: day(2026, 7, 21))
        log = record(log, a, on: day(2026, 7, 22))
        let counts = daily(log, days: 91)
        XCTAssertEqual(counts[cal.startOfDay(for: day(2026, 7, 21))], 2)
        XCTAssertEqual(counts[cal.startOfDay(for: day(2026, 7, 22))], 1)
    }

    func testDailyPractisedOmitsDaysWithoutActivity() {
        var log = WeeklyActivity()
        log = record(log, UUID(), on: day(2026, 7, 21))
        let counts = daily(log, days: 91)
        XCTAssertNil(counts[cal.startOfDay(for: day(2026, 7, 20))]) // Aufrufer wertet als 0
        XCTAssertEqual(counts.count, 1)
    }

    func testDailyPractisedExcludesEntriesOutsideWindow() {
        var log = WeeklyActivity()
        // 40 Tage zurück liegt außerhalb eines 30-Tage-Fensters.
        let outside = cal.date(byAdding: .day, value: -40, to: cal.date(from: today)!)!
        log = record(log, UUID(), on: outside)
        log = record(log, UUID(), on: day(2026, 7, 21))
        XCTAssertEqual(daily(log, days: 30).count, 1)
    }

    // MARK: - Migration alter Logs (ohne Trefferquote-Felder)

    func testDecodingLegacyDayEntryDefaultsAccuracyToZero() throws {
        // Alt-JSON ohne correctCount/wrongCount (vor der Trefferquote-Erweiterung).
        let json = """
        {"days":[{"day":774316800,"practicedIDs":[],"newlyLearned":3}]}
        """
        let decoded = try JSONDecoder().decode(WeeklyActivity.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.days.count, 1)
        XCTAssertEqual(decoded.days[0].newlyLearned, 3)
        XCTAssertEqual(decoded.days[0].correctCount, 0)
        XCTAssertEqual(decoded.days[0].wrongCount, 0)
    }

    // MARK: - Zeitzonenwechsel (#199)

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ c: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testTimezoneChangeWestKeepsSameDayEntry() {
        let berlin = calendar("Europe/Berlin"), london = calendar("Europe/London")
        let a = UUID(), b = UUID()
        var log = WeeklyActivity()
        log = log.recording(wordID: a, becameLearned: false, correct: true,
                            on: at(berlin, 2026, 7, 23, 8), calendar: berlin)
        // Nachmittags in London: derselbe Kalendertag.
        let afternoon = at(london, 2026, 7, 23, 15)
        XCTAssertEqual(log.dayTotals(on: afternoon, calendar: london).practiced, 1,
                       "Der Ring darf nach dem Zonenwechsel nicht auf 0 fallen")
        log = log.recording(wordID: a, becameLearned: false, correct: true, on: afternoon, calendar: london)
        log = log.recording(wordID: b, becameLearned: false, correct: true, on: afternoon, calendar: london)
        XCTAssertEqual(log.days.count, 1, "kein zweiter Eintrag für denselben Tag")
        XCTAssertEqual(log.dayTotals(on: afternoon, calendar: london).practiced, 2)
        XCTAssertEqual(log.currentWeekTotals(asOf: afternoon, calendar: london).practiced, 2,
                       "Wochensumme zählt nicht doppelt")
    }

    func testTimezoneChangeEastKeepsWeekAssignment() {
        let berlin = calendar("Europe/Berlin"), tokyo = calendar("Asia/Tokyo")
        var log = WeeklyActivity()
        // So 19.7. abends in Berlin = Mo 20.7. früh in Tokyo; der Eintrag bleibt beim Sonntag.
        log = log.recording(wordID: UUID(), becameLearned: true, correct: true,
                            on: at(berlin, 2026, 7, 19, 21), calendar: berlin)
        let mondayTokyo = at(tokyo, 2026, 7, 20, 12)
        XCTAssertEqual(log.currentWeekTotals(asOf: mondayTokyo, calendar: tokyo).practiced, 0)
        let review = log.lastCompletedWeekReview(asOf: mondayTokyo, calendar: tokyo, streak: 0)
        XCTAssertEqual(review.practicedCount, 1)
        XCTAssertEqual(review.newlyLearnedCount, 1)
    }

    func testDailyPractisedUsesDayStartOfCurrentZone() {
        let berlin = calendar("Europe/Berlin"), london = calendar("Europe/London")
        var log = WeeklyActivity()
        log = log.recording(wordID: UUID(), becameLearned: false, correct: true,
                            on: at(berlin, 2026, 7, 22, 9), calendar: berlin)
        let result = log.dailyPracticed(days: 7, asOf: at(london, 2026, 7, 23, 12), calendar: london)
        let expected = london.startOfDay(for: at(london, 2026, 7, 22, 12))
        XCTAssertEqual(result, [expected: 1], "Heatmap ordnet den Tag nicht dem Vortag zu")
    }

    // MARK: - Migration Alt-Format (#199)

    private func decode(_ json: String, legacyZone: String) throws -> WeeklyActivity {
        let decoder = JSONDecoder()
        decoder.userInfo[WeeklyActivity.legacyCalendarKey] = calendar(legacyZone)
        return try decoder.decode(WeeklyActivity.self, from: Data(json.utf8))
    }

    /// Alt-Format: `day` = absoluter Tagesanfang als `Date` (Sekunden seit 2001).
    private func legacyValue(_ zone: String, _ y: Int, _ m: Int, _ d: Int) -> Double {
        let c = calendar(zone)
        return c.startOfDay(for: at(c, y, m, d, 12)).timeIntervalSinceReferenceDate
    }

    func testLegacyDayIsMigratedToCalendarDay() throws {
        let berlinMidnight = legacyValue("Europe/Berlin", 2026, 7, 23)
        let json = """
        {"days":[{"day":\(berlinMidnight),"practicedIDs":[],"newlyLearned":1,"correctCount":2,"wrongCount":0}]}
        """
        // Gelesen wird nach der Reise in London – trotzdem bleibt es der 23.7.
        let decoded = try decode(json, legacyZone: "Europe/London")
        XCTAssertEqual(decoded.days.map(\.day), [CalendarDay(year: 2026, month: 7, day: 23)])

        let reencoded = try JSONEncoder().encode(decoded)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        let first = try XCTUnwrap((object["days"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["dayKey"] as? String, "2026-07-23")
        XCTAssertEqual(try JSONDecoder().decode(WeeklyActivity.self, from: reencoded), decoded)
    }

    func testLegacyDuplicateDayEntriesAreMerged() throws {
        let a = UUID(), b = UUID()
        let berlin = legacyValue("Europe/Berlin", 2026, 7, 23)
        let london = legacyValue("Europe/London", 2026, 7, 23)
        let json = """
        {"days":[
          {"day":\(berlin),"practicedIDs":["\(a)"],"newlyLearned":1,"correctCount":1,"wrongCount":1},
          {"day":\(london),"practicedIDs":["\(a)","\(b)"],"newlyLearned":1,"correctCount":2,"wrongCount":0}
        ]}
        """
        let decoded = try decode(json, legacyZone: "Europe/London")
        XCTAssertEqual(decoded.days.count, 1)
        let entry = decoded.days[0]
        XCTAssertEqual(entry.practicedIDs, [a, b])
        XCTAssertEqual(entry.newlyLearned, 2)
        XCTAssertEqual(entry.correctCount, 3)
        XCTAssertEqual(entry.wrongCount, 1)
    }

    func testInvalidEntryIsSkippedOthersSurvive() throws {
        let json = """
        {"days":[
          {"dayKey":"2026-02-31","day":0,"practicedIDs":[],"newlyLearned":0},
          {"dayKey":"2026-07-22","day":0,"practicedIDs":[],"newlyLearned":2},
          {"dayKey":"2026-07-23","practicedIDs":"kaputt","newlyLearned":1}
        ]}
        """
        let decoded = try JSONDecoder().decode(WeeklyActivity.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.days.map(\.day), [CalendarDay(year: 2026, month: 7, day: 22)])
        XCTAssertEqual(decoded.days[0].newlyLearned, 2)
    }

    /// Ältere Builds lesen `day` als `Date` – das neue Format muss für sie lesbar bleiben.
    func testEncodedLogStaysReadableForOlderBuilds() throws {
        struct OldEntry: Decodable { let day: Date; let practicedIDs: Set<UUID>; let newlyLearned: Int }
        struct OldLog: Decodable { let days: [OldEntry] }
        let london = calendar("Europe/London")
        var log = WeeklyActivity()
        log = log.recording(wordID: UUID(), becameLearned: true, correct: true,
                            on: at(london, 2026, 7, 23, 15), calendar: london)
        let encoder = JSONEncoder()
        encoder.userInfo[WeeklyActivity.legacyCalendarKey] = london
        let old = try JSONDecoder().decode(OldLog.self, from: encoder.encode(log))
        XCTAssertEqual(old.days.map(\.day), [london.startOfDay(for: at(london, 2026, 7, 23, 12))])
        XCTAssertEqual(old.days[0].newlyLearned, 1)
    }
}
