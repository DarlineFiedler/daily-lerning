@testable import DailyHangul
import XCTest

/// Tests der abgeleiteten Ziel-Statistik (`GoalStats`): Tages-Status, Ziel-Streak,
/// Erfüllungsquote und Wochenziel/Stern – aus Aktivität + Ziel-Historie kombiniert.
final class GoalStatsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Montag
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    // Referenz-„heute": Do 23.7.2026 (aktuelle Woche ab Mo 20.7.).
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 10))!
    }

    private var today: Date { day(2026, 7, 23) }

    /// Verbucht `count` distinct geübte Wörter am `date` (Tageswert = `count`).
    private func practiced(_ activity: WeeklyActivity, count: Int, learned: Int = 0,
                           on date: Date) -> WeeklyActivity {
        var a = activity
        for i in 0 ..< count {
            a = a.recording(wordID: UUID(), becameLearned: i < learned, correct: true,
                            on: date, calendar: cal)
        }
        return a
    }

    private func snap(_ history: GoalHistory, daily: Int, weekly: Int,
                      metric: GoalMetric = .practiced, on date: Date) -> GoalHistory {
        history.recordingSnapshot(dailyTarget: daily, weeklyTarget: weekly,
                                  metric: metric, on: date, calendar: cal)
    }

    private func stats(activity: WeeklyActivity = WeeklyActivity(),
                       history: GoalHistory = GoalHistory(),
                       metric: GoalMetric = .practiced) -> GoalStats {
        GoalStats(activity: activity, history: history, currentMetric: metric, calendar: cal)
    }

    /// Historie mit einem einzigen Snapshot: Tagesziel `daily` gilt ab `date`.
    private func goal(daily: Int, weekly: Int = 0, from date: Date) -> GoalHistory {
        snap(GoalHistory(), daily: daily, weekly: weekly, on: date)
    }

    // MARK: - Tagesziel & Fallback

    func testDailyTargetUsesHistoryWhenPresent() {
        let h = snap(GoalHistory(), daily: 7, weekly: 0, on: day(2026, 7, 21))
        let s = stats(history: h)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 21)), 7)
    }

    func testDailyTargetIsZeroWithoutHistory() {
        // Kein Rückfall auf das aktuelle Ziel (#198): ohne Snapshot galt kein Ziel.
        let s = stats()
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 21)), 0)
        XCTAssertEqual(s.status(on: day(2026, 7, 21), asOf: today), .noGoal)
    }

    func testDailyTargetCarriesForwardUntilNextSnapshot() {
        // Ziel 4 ab 10.7., Änderung auf 6 am 20.7. → dazwischen gilt 4, danach 6.
        var h = snap(GoalHistory(), daily: 4, weekly: 0, on: day(2026, 7, 10))
        h = snap(h, daily: 6, weekly: 0, on: day(2026, 7, 20))
        let s = stats(history: h)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 9)), 0)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 10)), 4)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 15)), 4)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 20)), 6)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 23)), 6)
    }

    func testDaysBeforeFirstGoalAreNotCountedRetroactively() {
        // Repro A aus #198: drei Wochen ohne Ziel geübt, heute Ziel 5 gesetzt → die
        // Vergangenheit zählt weder in Status, Quote noch Streak.
        var a = WeeklyActivity()
        for d in 1 ... 22 { a = practiced(a, count: d.isMultiple(of: 2) ? 6 : 1, on: day(2026, 7, d)) }
        let s = stats(activity: a, history: goal(daily: 5, from: today))
        XCTAssertEqual(s.status(on: day(2026, 7, 21), asOf: today), .noGoal)
        XCTAssertEqual(s.status(on: day(2026, 7, 22), asOf: today), .noGoal)
        XCTAssertNil(s.completionRate(inMonthOf: today, asOf: today)) // heute noch offen
        XCTAssertEqual(s.bestGoalStreak(asOf: today), 0)
        XCTAssertEqual(s.goalStreak(asOf: today), 0)
    }

    func testPausedGoalIsNotCountedAfterReEnabling() {
        // Repro B aus #198: Ziel 2 am 14., am 16. ausgeschaltet, am 22. auf 10 wieder an.
        var h = snap(GoalHistory(), daily: 2, weekly: 0, on: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 0, on: day(2026, 7, 16))
        h = snap(h, daily: 10, weekly: 0, on: day(2026, 7, 22))
        let a = practiced(WeeklyActivity(), count: 2, on: day(2026, 7, 14))
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.status(on: day(2026, 7, 14), asOf: today), .reached)
        XCTAssertEqual(s.status(on: day(2026, 7, 15), asOf: today), .missed)
        for d in 16 ... 21 {
            XCTAssertEqual(s.status(on: day(2026, 7, d), asOf: today), .noGoal, "Tag \(d)")
        }
        XCTAssertEqual(s.status(on: day(2026, 7, 22), asOf: today), .missed)
        // Quote: 14. erreicht, 15. und 22. verfehlt, heute offen → 1/3.
        XCTAssertEqual(s.completionRate(inMonthOf: today, asOf: today), 1.0 / 3.0)
    }

    func testFirstTrackedDayIsOldestSnapshot() {
        var h = snap(GoalHistory(), daily: 3, weekly: 0, on: day(2026, 7, 20))
        h = snap(h, daily: 4, weekly: 0, on: day(2026, 7, 12))
        XCTAssertEqual(stats(history: h).firstTrackedDay, cal.startOfDay(for: day(2026, 7, 12)))
        XCTAssertNil(stats().firstTrackedDay)
    }

    func testValueUsesMetricOfTheDay() {
        // 2 geübt, davon 1 neu gelernt. Historie-Metrik = learned → Tageswert 1.
        let a = practiced(WeeklyActivity(), count: 2, learned: 1, on: day(2026, 7, 22))
        let h = snap(GoalHistory(), daily: 1, weekly: 0, metric: .learned, on: day(2026, 7, 22))
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.value(on: day(2026, 7, 22)), 1)
    }

    func testActivityFromOtherTimezoneStaysOnItsDay() {
        // In Berlin geübt, Statistik in London angesehen (#199): Wert bleibt am 22.
        let a = practiced(WeeklyActivity(), count: 2, on: day(2026, 7, 22))
        var london = cal
        london.timeZone = TimeZone(identifier: "Europe/London")!
        let s = GoalStats(activity: a, history: GoalHistory(), currentMetric: .practiced, calendar: london)
        let noonLondon = london.date(from: DateComponents(year: 2026, month: 7, day: 22, hour: 12))!
        XCTAssertEqual(s.value(on: noonLondon), 2)
        XCTAssertEqual(s.value(on: london.date(byAdding: .day, value: -1, to: noonLondon)!), 0)
    }

    func testValueIsZeroForDayWithoutActivity() {
        // Aktivität nur am 21., Abfrage am 22. → Default-Tageswert 0 (aus dem Index).
        let a = practiced(WeeklyActivity(), count: 3, on: day(2026, 7, 21))
        let s = stats(activity: a)
        XCTAssertEqual(s.value(on: day(2026, 7, 22)), 0)
    }

    func testDayLookupsPickCorrectDayAcrossMultipleEntries() {
        // Mehrere Historie- und Aktivitätstage: jeder Tages-Lookup trifft seinen eigenen
        // Eintrag (statt des ersten) – sichert die Tages-Index-Projektion ab.
        var a = WeeklyActivity()
        a = practiced(a, count: 1, on: day(2026, 7, 20))
        a = practiced(a, count: 5, on: day(2026, 7, 21))
        a = practiced(a, count: 3, on: day(2026, 7, 22))
        var h = GoalHistory()
        h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, 20))
        h = snap(h, daily: 7, weekly: 0, on: day(2026, 7, 21))
        h = snap(h, daily: 4, weekly: 0, on: day(2026, 7, 22))
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 20)), 2)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 21)), 7)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 22)), 4)
        XCTAssertEqual(s.value(on: day(2026, 7, 20)), 1)
        XCTAssertEqual(s.value(on: day(2026, 7, 21)), 5)
        XCTAssertEqual(s.value(on: day(2026, 7, 22)), 3)
    }

    func testDayLookupPicksNewestEntryOnDuplicateDay() {
        // Zwei von Hand gebaute Einträge desselben Tages: Wie beim Laden (#199) gewinnt der
        // zuletzt angehängte – er gilt auch für die Folgetage weiter.
        let d = CalendarDay(day(2026, 7, 21), calendar: cal)
        var h = GoalHistory()
        h.days = [
            GoalHistory.Entry(day: d, dailyTarget: 3, weeklyTarget: 0,
                              metricRaw: GoalMetric.practiced.rawValue),
            GoalHistory.Entry(day: d, dailyTarget: 9, weeklyTarget: 0,
                              metricRaw: GoalMetric.practiced.rawValue)
        ]
        let s = stats(history: h)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 21)), 9)
        XCTAssertEqual(s.dailyTarget(on: day(2026, 7, 22)), 9)
    }

    // MARK: - Tages-Status

    func testStatusReachedPartialMissedNoGoalUpcoming() {
        var a = practiced(WeeklyActivity(), count: 3, on: day(2026, 7, 21)) // erreicht (>=2)
        a = practiced(a, count: 1, on: day(2026, 7, 22)) // teilweise (0<1<2)
        var h = snap(GoalHistory(), daily: 2, weekly: 0, on: day(2026, 7, 21))
        h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, 22))
        h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, 23)) // heute, keine Aktivität → verpasst
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.status(on: day(2026, 7, 21), asOf: today), .reached)
        XCTAssertEqual(s.status(on: day(2026, 7, 22), asOf: today), .partial)
        XCTAssertEqual(s.status(on: day(2026, 7, 23), asOf: today), .missed)
        XCTAssertEqual(s.status(on: day(2026, 7, 20), asOf: today), .noGoal) // vor dem ersten Ziel
        XCTAssertEqual(s.status(on: day(2026, 7, 24), asOf: today), .upcoming)
    }

    // MARK: - Ziel-Streak

    func testGoalStreakCountsConsecutiveReachedDays() {
        var a = WeeklyActivity()
        for d in 21 ... 23 { a = practiced(a, count: 1, on: day(2026, 7, d)) }
        let s = stats(activity: a, history: goal(daily: 1, from: day(2026, 7, 1)))
        XCTAssertEqual(s.goalStreak(asOf: today), 3) // 21,22,23
    }

    func testGoalStreakAllowsTodayPendingAndStartsYesterday() {
        var a = WeeklyActivity()
        a = practiced(a, count: 1, on: day(2026, 7, 21))
        a = practiced(a, count: 1, on: day(2026, 7, 22))
        // heute (23.) keine Aktivität → offen; Streak zählt ab gestern.
        let s = stats(activity: a, history: goal(daily: 1, from: day(2026, 7, 1)))
        XCTAssertEqual(s.goalStreak(asOf: today), 2)
    }

    func testGoalStreakIsZeroWhenGapBreaksIt() {
        var a = WeeklyActivity()
        a = practiced(a, count: 1, on: day(2026, 7, 23)) // nur heute
        // 22. fehlt → gestern nicht erreicht; da heute erreicht ist, Streak = 1.
        let s = stats(activity: a, history: goal(daily: 1, from: day(2026, 7, 1)))
        XCTAssertEqual(s.goalStreak(asOf: today), 1)
    }

    func testBestGoalStreakFindsLongestRun() {
        var a = WeeklyActivity()
        // Lauf 1: 14.,15. (2). Lücke 16. Lauf 2: 17.,18.,19. (3).
        for d in [14, 15, 17, 18, 19] { a = practiced(a, count: 1, on: day(2026, 7, d)) }
        let s = stats(activity: a, history: goal(daily: 1, from: day(2026, 7, 1)))
        XCTAssertEqual(s.bestGoalStreak(asOf: today), 3)
    }

    // MARK: - Erfüllungsquote

    func testCompletionRateForMonth() {
        var a = WeeklyActivity()
        a = practiced(a, count: 2, on: day(2026, 7, 20)) // erreicht
        a = practiced(a, count: 2, on: day(2026, 7, 21)) // erreicht
        a = practiced(a, count: 1, on: day(2026, 7, 22)) // verfehlt (Ziel 2)
        var h = GoalHistory()
        for d in [20, 21, 22] { h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, d)) }
        // Ziel gilt ab 20. → nur 20.–22. zählen; heute (23.) ist noch offen.
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.completionRate(inMonthOf: today, asOf: today), 2.0 / 3.0)
    }

    func testCompletionRateIsNilWithoutAnyGoalDay() {
        let s = stats()
        XCTAssertNil(s.completionRate(inMonthOf: today, asOf: today))
    }

    func testCompletionRatePendingTodayIsNeutral() {
        // Heute (23.) hat ein Ziel, ist aber noch nicht erreicht → zählt weder als
        // Treffer noch als Fehlschlag. Gestern (22.) erreicht → Quote 1/1, nicht 1/2.
        var a = WeeklyActivity()
        a = practiced(a, count: 2, on: day(2026, 7, 22)) // erreicht (Ziel 2)
        var h = GoalHistory()
        h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, 22))
        h = snap(h, daily: 2, weekly: 0, on: day(2026, 7, 23)) // heute, keine Aktivität
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.completionRate(inMonthOf: today, asOf: today), 1.0)
    }

    func testCompletionRateCountsTodayOnceReached() {
        // Sobald das heutige Ziel erreicht ist, zählt der Tag ganz normal mit.
        let a = practiced(WeeklyActivity(), count: 2, on: day(2026, 7, 23))
        let h = snap(GoalHistory(), daily: 2, weekly: 0, on: day(2026, 7, 23))
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.completionRate(inMonthOf: today, asOf: today), 1.0)
    }

    // MARK: - Wochenziel / Stern

    func testWeekReachedWhenWeeklyTargetMet() {
        var a = WeeklyActivity()
        a = practiced(a, count: 3, on: day(2026, 7, 20)) // Mo
        a = practiced(a, count: 2, on: day(2026, 7, 21)) // Di → Woche gesamt 5
        let h = snap(GoalHistory(), daily: 0, weekly: 5, on: day(2026, 7, 21))
        let s = stats(activity: a, history: h)
        XCTAssertTrue(s.weekReached(weekStarting: cal.startOfWeek(for: today)))
    }

    func testWeekNotReachedBelowTarget() {
        let a = practiced(WeeklyActivity(), count: 3, on: day(2026, 7, 20))
        let h = snap(GoalHistory(), daily: 0, weekly: 5, on: day(2026, 7, 20))
        let s = stats(activity: a, history: h)
        XCTAssertFalse(s.weekReached(weekStarting: cal.startOfWeek(for: today)))
    }

    func testWeekNotReachedWithoutTarget() {
        let a = practiced(WeeklyActivity(), count: 3, on: day(2026, 7, 20))
        let s = stats(activity: a) // nie ein Wochenziel gesetzt
        XCTAssertFalse(s.weekReached(weekStarting: cal.startOfWeek(for: today)))
    }

    func testWeeklyGoalsReachedCountAcrossWeeks() {
        var a = WeeklyActivity()
        // Laufende Woche (ab 20.7.): 5 geübt → erreicht.
        a = practiced(a, count: 5, on: day(2026, 7, 20))
        // Letzte Woche (13.–19.): 5 geübt → erreicht.
        a = practiced(a, count: 5, on: day(2026, 7, 14))
        var h = GoalHistory()
        h = snap(h, daily: 0, weekly: 5, on: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 5, on: day(2026, 7, 20))
        let s = stats(activity: a, history: h)
        XCTAssertEqual(s.weeklyGoalsReachedCount(weeks: 4, asOf: today), 2)
    }

    func testWeeklyTargetCarriesForwardFromEarlierWeek() {
        // Wochenziel 5 in der Vorwoche gesetzt, diese Woche kein Snapshot → gilt weiter.
        let a = practiced(WeeklyActivity(), count: 5, on: day(2026, 7, 21))
        let s = stats(activity: a, history: goal(daily: 0, weekly: 5, from: day(2026, 7, 14)))
        let thisWeek = cal.startOfWeek(for: today)
        XCTAssertEqual(s.weeklyTarget(forWeekStarting: thisWeek), 5)
        XCTAssertTrue(s.weekReached(weekStarting: thisWeek))
        // Woche vor dem ersten Snapshot: kein Wochenziel.
        let twoWeeksAgo = cal.date(byAdding: .day, value: -14, to: thisWeek)!
        XCTAssertEqual(s.weeklyTarget(forWeekStarting: twoWeeksAgo), 0)
    }

    func testSwitchingWeeklyGoalOffLaterKeepsReachedWeek() {
        // Wochenziel 5 seit der Vorwoche, bis Di erreicht, am Do (heute) abgeschaltet →
        // die Woche bleibt erreicht; das Abschalten wirkt erst ab der Folgewoche.
        let a = practiced(WeeklyActivity(), count: 5, on: day(2026, 7, 21))
        var h = goal(daily: 0, weekly: 5, from: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 0, on: today)
        let s = stats(activity: a, history: h)
        let thisWeek = cal.startOfWeek(for: today)
        XCTAssertEqual(s.weeklyTarget(forWeekStarting: thisWeek), 5)
        XCTAssertTrue(s.weekReached(weekStarting: thisWeek))
        let nextWeek = cal.date(byAdding: .day, value: 7, to: thisWeek)!
        XCTAssertEqual(s.weeklyTarget(forWeekStarting: nextWeek), 0)
    }

    func testWeeklyTargetRaisedMidWeekUsesHigherTarget() {
        var h = goal(daily: 0, weekly: 5, from: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 8, on: day(2026, 7, 22))
        XCTAssertEqual(stats(history: h).weeklyTarget(forWeekStarting: cal.startOfWeek(for: today)), 8)
    }

    func testFirstTrackedDayIgnoresSwitchedOffEntries() {
        // Altdaten können mit einem 0/0-Eintrag beginnen – der zählt nicht als Ziel-Beginn.
        var h = GoalHistory()
        h.days = [
            GoalHistory.Entry(day: CalendarDay(day(2026, 6, 3), calendar: cal), dailyTarget: 0,
                              weeklyTarget: 0, metricRaw: GoalMetric.practiced.rawValue),
            GoalHistory.Entry(day: CalendarDay(day(2026, 7, 10), calendar: cal), dailyTarget: 5,
                              weeklyTarget: 0, metricRaw: GoalMetric.practiced.rawValue)
        ]
        XCTAssertEqual(stats(history: h).firstTrackedDay, cal.startOfDay(for: day(2026, 7, 10)))
    }

    func testWeeklyTargetLoweredMidWeekUsesLowerTarget() {
        // Wie auf Home: gesenktes Ziel gilt für die Woche (7 von 5 → erreicht).
        let a = practiced(WeeklyActivity(), count: 7, on: day(2026, 7, 22))
        var h = goal(daily: 0, weekly: 10, from: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 5, on: day(2026, 7, 22))
        let s = stats(activity: a, history: h)
        let thisWeek = cal.startOfWeek(for: today)
        XCTAssertEqual(s.weeklyTarget(forWeekStarting: thisWeek), 5)
        XCTAssertTrue(s.weekReached(weekStarting: thisWeek))
    }

    func testSwitchingWeeklyGoalOffOnWeekStartKeepsReachedWeek() {
        // Abschalten am Montag selbst: das Vorwochen-Ziel gilt für diese Woche weiter.
        let monday = day(2026, 7, 20)
        let a = practiced(WeeklyActivity(), count: 3, on: monday)
        var h = goal(daily: 0, weekly: 3, from: day(2026, 7, 14))
        h = snap(h, daily: 0, weekly: 0, on: monday)
        let s = stats(activity: a, history: h)
        XCTAssertTrue(s.weekReached(weekStarting: cal.startOfWeek(for: today)))
    }

    func testWeekMetricComesFromGoverningSnapshot() {
        let s = stats(history: goal(daily: 0, weekly: 3, from: day(2026, 7, 14)), metric: .practiced)
        let thisWeek = cal.startOfWeek(for: today)
        XCTAssertEqual(s.metric(forWeekStarting: thisWeek), .practiced)
        let learned = snap(GoalHistory(), daily: 0, weekly: 3, metric: .learned, on: day(2026, 7, 14))
        XCTAssertEqual(stats(history: learned).metric(forWeekStarting: thisWeek), .learned)
        XCTAssertEqual(stats(metric: .learned).metric(forWeekStarting: thisWeek), .learned) // Rückfall
    }
}
