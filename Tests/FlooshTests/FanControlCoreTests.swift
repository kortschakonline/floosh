import XCTest
@testable import FlooshShared

private final class FakeFans: FanHardware {
    struct Failure: Error {}
    var fanCount = 2
    var manual: [Int: Double] = [:]
    var failManual: Set<Int> = []
    var failAuto = false

    func setManual(fan: Int, percent: Double) throws {
        // Wie im SMC: der Modus kann schon umgestellt sein, wenn es scheitert
        manual[fan] = percent
        if failManual.contains(fan) { throw Failure() }
    }
    func setAuto(fan: Int) throws {
        if failAuto { throw Failure() }
        manual[fan] = nil
    }
}

private final class FakeStore: FanOwnershipStore {
    private var value = false
    var isOwned: Bool { get { value } set { value = newValue } }
}

final class FanControlCoreTests: XCTestCase {
    private let fans = FakeFans()
    private let store = FakeStore()
    private func makeCore(now: TimeInterval = 0) -> FanControlCore {
        FanControlCore(hardware: fans, store: store, now: now)
    }

    func testOhneLebenszeichenZurueckAufAutomatik() {
        let core = makeCore()
        XCTAssertNil(core.setManual(percent: 40, now: 0))
        XCTAssertFalse(core.watchdogTick(now: 180))
        XCTAssertEqual(fans.manual, [0: 40, 1: 40])
        XCTAssertTrue(core.watchdogTick(now: 181))
        XCTAssertTrue(fans.manual.isEmpty)
        XCTAssertFalse(core.manualActive)
        XCTAssertFalse(store.isOwned)
    }

    func testLebenszeichenVerlaengert() {
        let core = makeCore()
        _ = core.setManual(percent: 40, now: 0)
        core.ping(now: 100)
        XCTAssertFalse(core.watchdogTick(now: 250))
        _ = core.setManual(percent: 40, now: 260)
        XCTAssertFalse(core.watchdogTick(now: 430))
    }

    func testNeuGestarteterHelferRaeumtAuf() {
        _ = makeCore().setManual(percent: 10, now: 0)
        let restarted = makeCore(now: 50)
        XCTAssertTrue(restarted.manualActive)
        XCTAssertFalse(restarted.watchdogTick(now: 200))
        XCTAssertTrue(restarted.watchdogTick(now: 231))
        XCTAssertTrue(fans.manual.isEmpty)
    }

    func testFremdeEinstellungBleibtUnberuehrt() {
        fans.manual = [0: 70] // anderes Programm
        XCTAssertFalse(makeCore().watchdogTick(now: 9999))
        XCTAssertEqual(fans.manual, [0: 70])
    }

    func testAbbruchMittendrinGibtAlleZurueck() {
        fans.failManual = [1]
        let core = makeCore()
        XCTAssertNotNil(core.setManual(percent: 10, now: 0))
        XCTAssertTrue(fans.manual.isEmpty)
        XCTAssertFalse(core.manualActive)
    }

    func testGescheiterteRueckgabeWirdWiederholt() {
        fans.failManual = [1]
        fans.failAuto = true
        let core = makeCore()
        XCTAssertNotNil(core.setManual(percent: 10, now: 0))
        XCTAssertTrue(core.manualActive)
        XCTAssertTrue(core.watchdogTick(now: 181))
        XCTAssertTrue(core.manualActive)
        fans.failAuto = false
        XCTAssertTrue(core.watchdogTick(now: 211))
        XCTAssertTrue(fans.manual.isEmpty)
        XCTAssertFalse(core.manualActive)
    }

    func testUnlesbareLuefterzahlGiltNichtAlsErledigt() {
        let core = makeCore()
        _ = core.setManual(percent: 10, now: 0)
        fans.fanCount = 0
        XCTAssertNotNil(core.setAuto())
        XCTAssertTrue(core.manualActive)
    }

    func testEndeGibtNurEigeneLuefterZurueck() {
        fans.manual = [0: 70]
        makeCore().shutdown()
        XCTAssertEqual(fans.manual, [0: 70])
        let core = makeCore()
        _ = core.setManual(percent: 10, now: 0)
        core.shutdown()
        XCTAssertTrue(fans.manual.isEmpty)
    }

    func testMerkdatei() {
        let path = NSTemporaryDirectory() + "floosh-\(UUID().uuidString)"
        let file = FileOwnershipStore(path: path)
        XCTAssertFalse(file.isOwned)
        file.isOwned = true
        XCTAssertTrue(FileOwnershipStore(path: path).isOwned)
        file.isOwned = false
        XCTAssertFalse(file.isOwned)
    }
}
