import Darwin
import Foundation

public struct MainActorTimeout: Error {}

private final class MainResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<T, Error>?

    func store(_ result: Result<T, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func current() -> Result<T, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

/// Schedules `work` on the main actor, then blocks the caller until it finishes or `timeout` elapses.
/// A result stored before cancellation is returned; cancellation itself is not treated as completion.
public func awaitMain<T: Sendable>(_ timeout: TimeInterval, _ work: @escaping @MainActor () async throws -> T) throws -> T {
    let box = MainResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    let task = Task { @MainActor in
        let result: Result<T, Error>
        do { result = .success(try await work()) }
        catch { result = .failure(error) }
        box.store(result)
        semaphore.signal()
    }
    if semaphore.wait(timeout: .now() + timeout) == .timedOut {
        let existing = box.current()
        task.cancel()
        if let existing { return try existing.get() }
        throw MainActorTimeout()
    }
    guard let result = box.current() else { throw MainActorTimeout() }
    return try result.get()
}

public func currentExecutableURL() throws -> URL {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    guard size > 0 else {
        throw ToolError(code: "backend_unavailable", message: "Cannot resolve the running pm executable.")
    }
    var buffer = [CChar](repeating: 0, count: Int(size))
    let status = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
        guard let base = pointer.baseAddress else { return -1 }
        return _NSGetExecutablePath(base, &size)
    }
    let path = buffer.withUnsafeBufferPointer { pointer -> String? in
        guard let base = pointer.baseAddress else { return nil }
        return String(validatingUTF8: base)
    }
    guard status == 0, let path, path.hasPrefix("/") else {
        throw ToolError(code: "backend_unavailable", message: "Cannot resolve the running pm executable.")
    }
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    guard url.isFileURL, url.path.hasPrefix("/") else {
        throw ToolError(code: "backend_unavailable", message: "Cannot resolve the running pm executable.")
    }
    return url
}

/// The readability handler is the only reader. `finish` waits for its EOF and does not read the handle.
public final class PipeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    private var finished = false
    private let done = DispatchSemaphore(value: 0)
    private let handle: FileHandle

    public init(_ handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] handle in
            guard let self else {
                handle.readabilityHandler = nil
                return
            }
            let chunk = handle.availableData
            if chunk.isEmpty {
                self.lock.lock()
                let shouldSignal = !self.finished
                self.finished = true
                self.lock.unlock()
                handle.readabilityHandler = nil
                if shouldSignal { self.done.signal() }
                return
            }
            self.lock.lock()
            self.storage.append(chunk)
            self.lock.unlock()
        }
    }

    public func finish() {
        finish(within: nil)
    }

    /// `nil` waits until the pipe closes. A timeout invalidates the handler so a killed process cannot leave it installed.
    public func finish(within timeout: TimeInterval?) {
        lock.lock()
        let already = finished
        lock.unlock()
        if already { return }
        if let timeout {
            if done.wait(timeout: .now() + timeout) == .timedOut {
                lock.lock()
                finished = true
                lock.unlock()
                handle.readabilityHandler = nil
            }
        } else {
            done.wait()
        }
    }

    public var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
