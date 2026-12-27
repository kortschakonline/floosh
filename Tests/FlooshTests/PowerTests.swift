import IOKit.ps
import XCTest
@testable import Floosh

final class PowerTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func testHistoryKeepsOnePointPerStepButEverySwitch() {
        var h = BatteryHistory()
        XCTAssertTrue(h.record(percent: 50, pluggedIn: false, at: at(0)))
        XCTAssertFalse(h.record(percent: 50, pluggedIn: false, at: at(1)))
        XCTAssertTrue(h.record(percent: 50, pluggedIn: true, at: at(1.1)))
        XCTAssertEqual(h.points.count, 2)
    }

    func testHistoryDropsPointsOlderThanADay() {
        var h = BatteryHistory()
        h.record(percent: 50, pluggedIn: false, at: at(0))
        h.record(percent: 40, pluggedIn: false, at: at(24 * 60 + 1))
        XCTAssertEqual(h.points.map(\.percent), [40])
    }

    func testClockSetBackDoesNotBlockRecording() {
        var h = BatteryHistory()
        h.record(percent: 50, pluggedIn: false, at: at(100))
        XCTAssertTrue(h.record(percent: 49, pluggedIn: false, at: at(0)))
        XCTAssertEqual(h.points.map(\.percent), [49])
    }

    func testSegmentsSplitAtGapAndConnectAtSwitch() {
        var h = BatteryHistory()
        h.record(percent: 80, pluggedIn: false, at: at(0))
        h.record(percent: 79, pluggedIn: false, at: at(2))
        h.record(percent: 79, pluggedIn: true, at: at(4))
        h.record(percent: 90, pluggedIn: true, at: at(60))
        let s = h.segments
        XCTAssertEqual(s.map(\.pluggedIn), [false, true, true])
        XCTAssertEqual(s[0].points.last?.date, at(4), "Linie läuft bis zum Wechsel durch")
        XCTAssertEqual(s[2].points.count, 1, "nach der Lücke neu")
        XCTAssertEqual(Set(s.map(\.id)).count, 3)
    }

    func testSinceSwitch() {
        var h = BatteryHistory()
        h.record(percent: 80, pluggedIn: true, at: at(0))
        XCTAssertNil(h.sinceSwitch, "ohne Wechsel keine geratene Dauer")
        h.record(percent: 80, pluggedIn: false, at: at(2))
        h.record(percent: 62, pluggedIn: false, at: at(122))
        XCTAssertEqual(h.sinceSwitch?.duration, 7200)
        XCTAssertEqual(h.sinceSwitch?.change, -18)
        XCTAssertEqual(h.sinceSwitch?.pluggedIn, false)
    }

    func testAccessoryFromPowerSource() throws {
        let a = try XCTUnwrap(AccessoryBattery([kIOPSNameKey: "MX Master 4 ", "Accessory Category": "Mouse",
                                                kIOPSCurrentCapacityKey: 20, "Low Warn Level": 20]))
        XCTAssertEqual(a.name, "MX Master 4")
        XCTAssertTrue(a.isLow)
        XCTAssertEqual(a.symbol, "computermouse")
        XCTAssertEqual(AccessoryBattery.symbol(category: "Mouse", name: "Keychron K0 Max"), "keyboard")
        XCTAssertNil(AccessoryBattery([kIOPSNameKey: "X"]))
    }

    func testHelpersCountTowardsOuterApp() {
        XCTAssertEqual(EnergySampler.appPath(for: "/Applications/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper"),
                       "/Applications/A.app")
        XCTAssertEqual(EnergySampler.appPath(for: "/usr/bin/ssh"), "/usr/bin/ssh")
        XCTAssertEqual(AppPower(id: "/Applications/A.app", watts: 1).name, "A")
    }

    func testTopConsumers() {
        let top = EnergySampler.top(["a": 0.05, "b": 2, "c": 0.5, "d": 3, "e": 1])
        XCTAssertEqual(top.map(\.id), ["d", "b", "e"])
    }

    func testSmoothingLetsOldLoadFade() {
        var w = EnergySampler.smooth([:], with: ["a": 5])
        XCTAssertEqual(w["a"], 5)
        for _ in 0..<20 { w = EnergySampler.smooth(w, with: ["b": 1]) }
        XCTAssertNil(w["a"])
    }

    func testTemperatureOnlyWhenPlausible() {
        XCTAssertEqual(BatterySampler.celsius(3045), 30.45)
        XCTAssertNil(BatterySampler.celsius(0))
        XCTAssertNil(BatterySampler.celsius(65535))
        XCTAssertNil(BatterySampler.celsius(nil))
    }

    func testHourMarksStayInsideTheChart() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Vienna"))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12, minute: 30)))
        let hours = BatteryHistorySection.hourMarks(until: end, calendar: calendar).map { calendar.component(.hour, from: $0) }
        XCTAssertEqual(hours, [18, 0, 6])
    }

    func testSummaryText() {
        var h = BatteryHistory()
        h.record(percent: 80, pluggedIn: true, at: at(0))
        h.record(percent: 80, pluggedIn: false, at: at(2))
        h.record(percent: 62, pluggedIn: false, at: at(132))
        XCTAssertEqual(BatteryHistorySection.summary(h), "seit 2:10 h ohne Netzteil, −18 %")
    }
}
