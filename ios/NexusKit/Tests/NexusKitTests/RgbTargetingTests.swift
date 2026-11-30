import XCTest
@testable import NexusKit

final class RgbTargetingTests: XCTestCase {
    private let devices = [
        RgbDevice(index: 0, name: "Keyboard", modes: ["Direct", "Static", "Breathing", "Rainbow Wave"]),
        RgbDevice(index: 1, name: "Mouse", modes: ["static", "breathing", "Spectrum Cycle", "Off"]),
        RgbDevice(index: 2, name: "RAM", modes: []),
    ]

    // MARK: - Params

    func testApplyParamsForAllHasNoDevices() {
        let params = RgbTargeting.applyParams(color: "#FF0000", brightness: 80, effect: "static", target: .all)
        XCTAssertNil(params["devices"])
        XCTAssertEqual(params["color"] as? String, "#FF0000")
        XCTAssertEqual(params["brightness"] as? Int, 80)
        XCTAssertEqual(params["effect"] as? String, "static")
        XCTAssertEqual(params.count, 3)
    }

    func testApplyParamsForDeviceHasIndex() throws {
        let params = RgbTargeting.applyParams(color: "#00FF00", brightness: 50, effect: "Breathing", target: .device(index: 1, name: "Mouse"))
        XCTAssertEqual(params["devices"] as? [Int], [1])
        XCTAssertEqual(params["effect"] as? String, "Breathing")
        let data = try JSONSerialization.data(withJSONObject: params)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(back["devices"] as? [Int], [1])
    }

    // MARK: - Effects

    func testAllMergesModesWithoutRepeatsAndBuiltIns() {
        XCTAssertEqual(RgbTargeting.deviceEffects(for: .all, devices: devices), ["Breathing", "Rainbow Wave", "Spectrum Cycle"])
    }

    func testDeviceUsesOnlyItsModes() {
        XCTAssertEqual(RgbTargeting.deviceEffects(for: .device(index: 1, name: "Mouse"), devices: devices), ["breathing", "Spectrum Cycle"])
        XCTAssertEqual(RgbTargeting.deviceEffects(for: .device(index: 2, name: "RAM"), devices: devices), [])
        XCTAssertEqual(RgbTargeting.deviceEffects(for: .device(index: 1, name: "Other"), devices: devices), [])
    }

    func testUnsupportedEffectFallsBackToStatic() {
        let ram = RgbTarget.device(index: 2, name: "RAM")
        XCTAssertEqual(RgbTargeting.effect("Rainbow Wave", for: ram, devices: devices), "static")
        XCTAssertEqual(RgbTargeting.effect("off", for: ram, devices: devices), "off")
        XCTAssertEqual(RgbTargeting.effect("BREATHING", for: .device(index: 1, name: "Mouse"), devices: devices), "BREATHING")
        XCTAssertEqual(RgbTargeting.effect("Rainbow Wave", for: .all, devices: devices), "Rainbow Wave")
    }

    // MARK: - Results

    func testResultsAllOk() {
        let result = RgbApplyResult(result: ["applied": 2, "results": [
            ["index": 0, "name": "Keyboard", "ok": true],
            ["index": 1, "name": "Mouse", "ok": true],
        ]])
        XCTAssertEqual(result.outcome, .ok)
        XCTAssertEqual(result.applied, 2)
        XCTAssertEqual(result.total, 2)
        XCTAssertTrue(result.failures.isEmpty)
    }

    func testResultsPartial() {
        let result = RgbApplyResult(result: ["applied": 1, "results": [
            ["index": 0, "name": "Keyboard", "ok": true],
            ["index": 1, "name": "Mouse", "ok": false, "error": "not responding"],
            ["index": 2, "name": "RAM", "ok": false, "error": "  "],
        ]])
        XCTAssertEqual(result.outcome, .partial)
        XCTAssertEqual(result.applied, 1)
        XCTAssertEqual(result.total, 3)
        XCTAssertEqual(result.failures.map(\.name), ["Mouse", "RAM"])
        XCTAssertEqual(result.failures[0].error, "not responding")
        XCTAssertNil(result.failures[1].error)
    }

    func testResultsNoneAndEmpty() {
        let none = RgbApplyResult(result: ["results": [["index": 0, "name": "Keyboard", "ok": false]]])
        XCTAssertEqual(none.outcome, .none)
        let empty = RgbApplyResult(result: [:])
        XCTAssertEqual(empty.outcome, .none)
        XCTAssertEqual(empty.total, 0)
    }

    func testVisibleFailuresLimit() {
        let items = (0..<5).map { RgbApplyResult.Item(index: $0, name: "D\($0)", ok: false, error: nil) }
        let (shown, more) = RgbApplyResult(items: items).visibleFailures()
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(more, 2)
    }

    // MARK: - Target reconciliation

    func testReconcileKeepsMatchingDevice() {
        let target = RgbTarget.device(index: 1, name: "Mouse")
        let (kept, lost) = RgbTargeting.reconcile(target, devices: devices)
        XCTAssertEqual(kept, target)
        XCTAssertFalse(lost)
    }

    func testReconcileResetsWhenIndexOrNameChanges() {
        let renamed = RgbTargeting.reconcile(.device(index: 1, name: "Mouse"), devices: [RgbDevice(index: 1, name: "Headset")])
        XCTAssertEqual(renamed.target, .all)
        XCTAssertTrue(renamed.lost)
        let moved = RgbTargeting.reconcile(.device(index: 1, name: "Mouse"), devices: [RgbDevice(index: 0, name: "Mouse")])
        XCTAssertEqual(moved.target, .all)
        XCTAssertTrue(moved.lost)
        let all = RgbTargeting.reconcile(.all, devices: [])
        XCTAssertEqual(all.target, .all)
        XCTAssertFalse(all.lost)
    }
}
