import XCTest
@testable import Floosh

final class FanSafetyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testEinzelnerFehlerIstKeineVeralteteRegistrierung() {
        var link = HelperLink()
        link.failed(now: t0)
        XCTAssertFalse(link.isStale)
        XCTAssertFalse(link.mayRetry(now: t0 + 4))
        XCTAssertTrue(link.mayRetry(now: t0 + 5))
        link.failed(now: t0 + 5)
        XCTAssertTrue(link.isStale)
        XCTAssertTrue(link.mayRetry(now: t0 + 35))
        link.succeeded()
        XCTAssertFalse(link.isStale)
        XCTAssertTrue(link.mayRetry(now: t0))
    }

    func testSensorausfallErstNachFrist() {
        var watch = SensorWatch()
        XCTAssertFalse(watch.isLost(hasValue: false, now: t0))
        XCTAssertFalse(watch.isLost(hasValue: false, now: t0 + 9))
        XCTAssertFalse(watch.isLost(hasValue: true, now: t0 + 9.5))
        XCTAssertFalse(watch.isLost(hasValue: false, now: t0 + 11))
        XCTAssertTrue(watch.isLost(hasValue: false, now: t0 + 21))
    }

    func testHitzeschutzMitVerzoegerungUndHysterese() {
        var heat = HeatGuard()
        func step(_ temp: Double, _ s: Double, ready: Bool = true) {
            heat.update(temp: temp, on: 90, off: 75, canStart: ready, now: t0 + s)
        }
        step(95, 0); step(80, 2); step(95, 3); step(95, 7)
        XCTAssertFalse(heat.isActive, "kurze Spitzen zählen nicht")
        step(95, 8, ready: false)
        XCTAssertFalse(heat.isActive)
        step(95, 9)
        XCTAssertTrue(heat.isActive)
        step(76, 20)
        XCTAssertTrue(heat.isActive)
        step(75, 21)
        XCTAssertFalse(heat.isActive)
    }

    func testKurveInterpoliert() {
        let curve = FanCurve.standard
        XCTAssertEqual(curve.percent(at: 20), 0)
        XCTAssertEqual(curve.percent(at: 57.5), 15, accuracy: 0.001)
        XCTAssertEqual(curve.percent(at: 80), 70, accuracy: 0.001)
        XCTAssertEqual(curve.percent(at: 120), 100)
    }

    func testKurveHaeltUnsortiertePunkteAus() {
        var curve = FanCurve.standard
        curve.points.reverse()
        XCTAssertEqual(curve.percent(at: 65), 30, accuracy: 0.001)
    }

    func testSensorwahl() {
        var curve = FanCurve.standard
        XCTAssertEqual(curve.temperature(cpu: 60, gpu: 70), 70)
        XCTAssertEqual(curve.temperature(cpu: 60, gpu: nil), 60)
        curve.source = .gpu
        XCTAssertNil(curve.temperature(cpu: 60, gpu: nil))
    }

    @MainActor
    func testVersionsvergleich() {
        XCTAssertTrue(UpdateChecker.isNewer("1.15.1", than: "1.15.0"))
        XCTAssertTrue(UpdateChecker.isNewer("v1.10.0", than: "1.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.15", than: "1.15.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.14.6", than: "1.15.0"))
    }
}
