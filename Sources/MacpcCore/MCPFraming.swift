import Foundation

public enum MCPLineDisposition: Equatable {
    case accept
    case reject(drainRemainder: Bool)
}

public func mcpLineDisposition(_ line: Data, limit: Int) -> MCPLineDisposition {
    guard line.count > limit else { return .accept }
    return .reject(drainRemainder: line.last != 10)
}
