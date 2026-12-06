import XCTest
@testable import MiraNoteKit

final class RepeatTuningTests: XCTestCase {
    private var file: URL!

    override func setUp() {
        file = FileManager.default.temporaryDirectory
            .appendingPathComponent("tuning-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("repeat-tuning.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func testTuningDefaultsWhenFileMissing() {
        XCTAssertEqual(RepeatTuningStore(file: file).load(), .standard)
        XCTAssertEqual(RepeatTuning.standard,
                       RepeatTuning(cooldownDays: 60, stepDays: 20, siblingDays: 30, rotationN: 3, tryCooldownDays: 7))
    }

    func testTuningRoundTripsAndClampsBelowOne() throws {
        let store = RepeatTuningStore(file: file)
        let tuned = RepeatTuning(cooldownDays: 10, stepDays: 5, siblingDays: 2, rotationN: 4, tryCooldownDays: 1)
        try store.save(tuned)
        XCTAssertEqual(store.load(), tuned)
        try store.save(RepeatTuning(cooldownDays: 0, stepDays: -3, siblingDays: 0, rotationN: 0, tryCooldownDays: -1))
        XCTAssertEqual(store.load(),
                       RepeatTuning(cooldownDays: 1, stepDays: 1, siblingDays: 1, rotationN: 1, tryCooldownDays: 1))
        try store.reset()
        XCTAssertEqual(store.load(), .standard)
    }

    func testTuningFileWithoutAFieldKeepsTheOthers() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"cooldownDays":90,"rotationN":5}"#.utf8).write(to: file)
        XCTAssertEqual(RepeatTuningStore(file: file).load(),
                       RepeatTuning(cooldownDays: 90, stepDays: 20, siblingDays: 30, rotationN: 5, tryCooldownDays: 7))
    }

    func testTuningDamagedFileLoadsStandard() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: file)
        XCTAssertEqual(RepeatTuningStore(file: file).load(), .standard)
    }
}
