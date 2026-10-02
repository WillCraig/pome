import XCTest
@testable import MacpcCore

final class ProcessSupportTests: XCTestCase {
    func testAwaitMainReturnsValueOffTheMainThread() throws {
        let later = Later<Int>()
        let done = expectation(description: "value")
        DispatchQueue.global(qos: .userInitiated).async {
            do { later.set(.success(try awaitMain(2) { 7 })) }
            catch { later.set(.failure(error)) }
            done.fulfill()
        }
        wait(for: [done], timeout: 4)
        XCTAssertEqual(try later.get()?.get(), 7)
    }

    func testAwaitMainTimesOutWhileWorkIsStillRunning() throws {
        let later = Later<(Error?, TimeInterval)>()
        let done = expectation(description: "timeout")
        DispatchQueue.global(qos: .userInitiated).async {
            let start = Date()
            var thrown: Error?
            do {
                _ = try awaitMain(0.2) {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
            } catch {
                thrown = error
            }
            later.set(.success((thrown, Date().timeIntervalSince(start))))
            done.fulfill()
        }
        wait(for: [done], timeout: 4)
        let outcome = try XCTUnwrap(later.get()?.get())
        XCTAssertTrue(outcome.0 is MainActorTimeout)
        XCTAssertLessThan(outcome.1, 2)
    }

    func testCurrentExecutableURLIsAbsoluteExistingFile() throws {
        let url = try currentExecutableURL()
        XCTAssertTrue(url.isFileURL)
        XCTAssertTrue(url.path.hasPrefix("/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testPipeCaptureReadsPayloadClosedBeforeSubscription() throws {
        let pipe = Pipe()
        let payload = Data(String(repeating: "{\"ok\":true}", count: 300).utf8)
        try pipe.fileHandleForWriting.write(contentsOf: payload)
        try pipe.fileHandleForWriting.close()
        let capture = PipeCapture(pipe.fileHandleForReading)
        capture.finish()
        XCTAssertEqual(capture.data, payload)
    }

    func testPipeCapturePreservesChunkOrder() throws {
        let pipe = Pipe()
        let capture = PipeCapture(pipe.fileHandleForReading)
        let payload = Data("start-".utf8) + Data((0..<1500).map { UInt8($0 % 251) }) + Data("-end".utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            for byte in payload {
                pipe.fileHandleForWriting.write(Data([byte]))
            }
            try? pipe.fileHandleForWriting.close()
        }
        capture.finish()
        XCTAssertEqual(capture.data, payload)
    }
}

private final class Later<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<T, Error>?

    func set(_ value: Result<T, Error>) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func get() -> Result<T, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
