import XCTest
@testable import MoleCore

final class MoleCoreTests: XCTestCase {

    func testAllUnitChecksPass() {
        let failures = MoleSelfTest.unitChecks().filter { !$0.passed }
        XCTAssertTrue(failures.isEmpty,
                      "失败的契约断言：\n" + failures.map { "  ✗ \($0.name) — \($0.detail)" }.joined(separator: "\n"))
    }

    func testDestructiveCommandsAreRejectedByRunner() throws {
        guard let exe = MoleBinary.resolve() else {
            throw XCTSkip("本机未安装 mo，跳过执行器测试")
        }
        let runner = MoleProcessRunner(executablePath: exe)
        XCTAssertThrowsError(try runner.run(["clean"], timeout: 5)) { error in
            XCTAssertTrue(error is MoleSafetyError)
        }
        XCTAssertThrowsError(try runner.run(["uninstall", "Slack"], timeout: 5))
        XCTAssertThrowsError(try runner.run(["remove", "--dry-run"], timeout: 5))
    }

    func testReadOnlyIntegrationWithoutSideEffects() throws {
        guard let exe = MoleBinary.resolve() else {
            throw XCTSkip("本机未安装 mo，跳过集成测试")
        }
        let checks = MoleSelfTest.integrationChecks(executablePath: exe, includeSlow: false)
        let failures = checks.filter { !$0.passed }
        XCTAssertTrue(failures.isEmpty,
                      "集成检查失败：\n" + failures.map { "  ✗ \($0.name) — \($0.detail)" }.joined(separator: "\n"))
    }

    func testRunnerTimesOutAndDoesNotHang() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("moledesk_timeout_\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("sleeper.sh")
        try "#!/bin/sh\necho start\nsleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let runner = MoleProcessRunner(executablePath: script.path)
        let t0 = Date()
        let result = try runner.run([], timeout: 1.0, validate: false)
        let elapsed = Date().timeIntervalSince(t0)
        XCTAssertTrue(result.timedOut, "应标记为超时")
        XCTAssertFalse(result.hasUsableOutput)
        XCTAssertLessThan(elapsed, 6.0, "超时后必须在宽限期内返回")
    }

    func testCancelStopsProcess() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("moledesk_cancel_\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("sleeper.sh")
        try "#!/bin/sh\nsleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let runner = MoleProcessRunner(executablePath: script.path)
        let expectation = expectation(description: "run returns")
        var captured: CommandResult?
        DispatchQueue.global().async {
            captured = try? runner.run([], timeout: 30, validate: false)
            expectation.fulfill()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { runner.cancel() }
        wait(for: [expectation], timeout: 8)
        XCTAssertNotNil(captured)
        XCTAssertTrue(captured?.cancelled == true || captured?.hasUsableOutput == false)
    }

    func testFormatRoundTrip() {
        let values: [Int64] = [0, 1, 1024, 1_048_576, 1_073_741_824, 5_368_709_120]
        for v in values {
            let text = MoleFormat.bytes(v)
            let back = MoleFormat.parseBytes(text)
            XCTAssertNotNil(back, "\(v) -> \(text) 应可回解析")
            if let b = back { XCTAssertLessThanOrEqual(abs(b - v), max(1, v / 100)) }
        }
    }
}
