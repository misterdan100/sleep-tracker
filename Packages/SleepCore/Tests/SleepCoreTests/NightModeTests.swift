import Foundation
import Testing
@testable import SleepCore

// MARK: Config

@Test func nightModeDefaultsWhenTheSectionIsMissing() throws {
    let config = try Config.decode(Data(#"{"capture": {"windowSeconds": 2}}"#.utf8))
    #expect(config.nightMode == NightModeConfig())
    #expect(config.capture.windowSeconds == 2)
}

@Test func nightModeKeepsDefaultsForMissingKeys() throws {
    let config = try Config.decode(Data(#"{"nightMode": {"holdSeconds": 3}}"#.utf8))
    #expect(config.nightMode.holdSeconds == 3)
    #expect(config.nightMode.controlsSeconds == 10)
    #expect(config.nightMode.brightness == 0)
    #expect(config.nightMode.controlsBrightness == 0.3)
    #expect(config.nightMode.controlsOpacity == 0.8)
}

@Test func nightModeValuesAreClamped() {
    var c = NightModeConfig()
    c.holdSeconds = 0
    c.controlsSeconds = .infinity
    c.brightness = 4
    c.indicatorMoveSeconds = -1
    c.dimOpacity = .nan
    c.controlsBrightness = -2
    c.controlsOpacity = .nan
    let s = c.sanitized()
    #expect(s.holdSeconds == 0.5)
    #expect(s.controlsSeconds == 10)
    #expect(s.brightness == 1)
    #expect(s.indicatorMoveSeconds == 10)
    #expect(s.dimOpacity == 0.35)
    #expect(s.controlsBrightness == 0)
    #expect(s.controlsOpacity == 0.8)
    var unset = NightModeConfig()
    unset.holdSeconds = .nan
    #expect(unset.sanitized().holdSeconds == 1)
}

@Test func nightModeRoundTrips() throws {
    var config = Config()
    config.nightMode.controlsSeconds = 15
    #expect(try Config.decode(config.encoded()) == config)
}

// MARK: Burn-in guard

@Test func consecutiveSlotsNeverShareACell() {
    for seed: UInt64 in [0, 1, 42, 0xDEAD_BEEF, .max] {
        for slot in -100..<500 {
            #expect(BurnInGuard.cell(slot: slot, seed: seed) != BurnInGuard.cell(slot: slot + 1, seed: seed))
        }
    }
}

@Test func everyCellIsVisitedOncePerCycle() {
    let count = BurnInGuard.columns * BurnInGuard.rows
    for cycle in [-2, 0, 1, 7] {
        let cells = (0..<count).map { BurnInGuard.cell(slot: cycle * count + $0, seed: 9) }
        #expect(Set(cells).count == count)
    }
}

@Test func positionsStayInsideTheSafeArea() {
    let a = BurnInGuard.area
    for slot in 0..<300 {
        let p = BurnInGuard.position(slot: slot, seed: 123)
        #expect(p.x > a.minX && p.x < a.maxX)
        #expect(p.y > a.minY && p.y < a.maxY)
    }
}

@Test func positionsAreDeterministic() {
    let a = BurnInGuard.position(slot: 77, seed: 5)
    let b = BurnInGuard.position(slot: 77, seed: 5)
    #expect(a.x == b.x && a.y == b.y)
}

@Test func slotFollowsTheClock() {
    let t = Date(timeIntervalSince1970: 6_000)
    #expect(BurnInGuard.slot(at: t, moveSeconds: 60) == 100)
    #expect(BurnInGuard.slot(at: t.addingTimeInterval(59.9), moveSeconds: 60) == 100)
    #expect(BurnInGuard.slot(at: t.addingTimeInterval(60), moveSeconds: 60) == 101)
}

@Test func controlsShiftIsBoundedAndNeverZero() {
    for reveal in 0..<500 {
        let s = BurnInGuard.controlsShift(reveal: reveal, seed: 31, limit: 24)
        #expect(abs(s.dx) <= 24 && abs(s.dy) <= 24)
        #expect(abs(s.dx) >= 2 || abs(s.dy) >= 2)
    }
}

// MARK: Session text

@Test func durationsReadNaturally() {
    #expect(SessionText.duration(0) == "0 s")
    #expect(SessionText.duration(45.4) == "45 s")
    #expect(SessionText.duration(725) == "12 min 05 s")
    #expect(SessionText.duration(3600) == "1 h 00 min")
    #expect(SessionText.duration(27_720) == "7 h 42 min")
    #expect(SessionText.duration(-5) == "0 s")
    #expect(SessionText.duration(.nan) == "0 s")
}

@Test func percentUsesACommaAndOneDecimal() {
    #expect(SessionText.percent(12, of: 7800) == "0,2 %")
    #expect(SessionText.percent(1, of: 2) == "50,0 %")
    #expect(SessionText.percent(0, of: 0) == "0 %")
}

@Test func statusOfARecordingNight() {
    let s = SessionSnapshot(phase: .recording, audioSeconds: 3900, windows: 7800, unclassifiedWindows: 12, interruptions: 1)
    #expect(SessionText.status(s) == "Grabando. 1 h 05 min de audio, 7800 ventanas (12 sin clases, 0,2 %), 1 interrupción.")
}

@Test func statusWithoutANight() {
    #expect(SessionText.status(SessionSnapshot(phase: .idle)) == "No hay ninguna noche en curso.")
}

@Test func endedReportCountsInterruptions() {
    let s = SessionSnapshot(phase: .recording, audioSeconds: 20, windows: 0, interruptions: 3)
    #expect(SessionText.ended(s) == "Noche terminada. 20 s de audio, 0 ventanas, 3 interrupciones.")
}
