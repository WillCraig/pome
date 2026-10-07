import Foundation
import PomeCore

public enum MapsOperation: String, CaseIterable, Sendable {
    case searchPlaces = "maps_search_places"
    case directions = "maps_directions"
}

public struct Coordinate: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init?(_ latitude: Double, _ longitude: Double) {
        guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct SearchRegion: Equatable, Sendable {
    public let center: Coordinate
    public let latitudeDelta: Double
    public let longitudeDelta: Double

    public init?(center: Coordinate, latitudeDelta: Double, longitudeDelta: Double) {
        guard latitudeDelta.isFinite, longitudeDelta.isFinite, latitudeDelta > 0, latitudeDelta <= 180, longitudeDelta > 0, longitudeDelta <= 360 else { return nil }
        self.center = center
        self.latitudeDelta = latitudeDelta
        self.longitudeDelta = longitudeDelta
    }
}

public struct Place: Equatable, Sendable {
    public var name: String?
    public var coordinate: Coordinate
    public var address: String?
    public var phone: String?
    public var url: String?
    public var timeZone: String?
    public var category: String?

    public init(name: String?, coordinate: Coordinate, address: String?, phone: String?, url: String?, timeZone: String?, category: String?) {
        self.name = name
        self.coordinate = coordinate
        self.address = address
        self.phone = phone
        self.url = url
        self.timeZone = timeZone
        self.category = category
    }
}

public struct PlaceQuery: Equatable, Sendable {
    public var naturalLanguage: String
    public var region: SearchRegion?
    public var limit: Int

    public init(arguments: [String: JSONValue]) throws {
        guard case .string(let query) = arguments["query"] else {
            throw MapsFailure(code: "invalid_argument", message: "query must be a string.")
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 300 else {
            throw MapsFailure(code: "invalid_argument", message: "query must be 1...300 characters.")
        }
        let limit = intValue(arguments["limit"]) ?? 5
        guard (1...10).contains(limit) else {
            throw MapsFailure(code: "invalid_argument", message: "limit must be an integer from 1 to 10.")
        }
        let region: SearchRegion?
        if arguments["region"] == nil {
            region = nil
        } else {
            guard case .object(let fields) = arguments["region"] else {
                throw MapsFailure(code: "invalid_argument", message: "region must be an object.")
            }
            guard let center = coordinate(fields["latitude"], fields["longitude"]),
                  let latitudeDelta = finiteDouble(fields["latitude_delta"]),
                  let longitudeDelta = finiteDouble(fields["longitude_delta"]),
                  let parsed = SearchRegion(center: center, latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta) else {
                throw MapsFailure(code: "invalid_argument", message: "region spans must be greater than zero, with latitude_delta at most 180 and longitude_delta at most 360.")
            }
            region = parsed
        }
        self.naturalLanguage = trimmed
        self.region = region
        self.limit = limit
    }
}

public enum RoutedTransport: String, Equatable, Sendable {
    case automobile
    case walking
    case cycling
}

public enum Transport: Equatable, Sendable {
    case routed(RoutedTransport)
    case transit

    var rawValue: String {
        switch self {
        case .routed(let mode): return mode.rawValue
        case .transit: return "transit"
        }
    }

    static func parse(_ value: JSONValue?) throws -> Transport {
        let name = value?.string ?? "automobile"
        switch name {
        case "transit": return .transit
        case "automobile": return .routed(.automobile)
        case "walking": return .routed(.walking)
        case "cycling": return .routed(.cycling)
        default:
            throw MapsFailure(code: "invalid_argument", message: "transport must be automobile, walking, cycling, or transit.")
        }
    }
}

public enum RouteTiming: Equatable, Sendable {
    case departNow
    case departAt(Date)
    case arriveBy(Date)
}

public struct RouteQuery: Equatable, Sendable {
    public var origin: Coordinate
    public var destination: Coordinate
    public var transport: Transport
    public var timing: RouteTiming

    public init(arguments: [String: JSONValue]) throws {
        guard let origin = coordinate(arguments["origin_latitude"], arguments["origin_longitude"]) else {
            throw MapsFailure(code: "invalid_argument", message: "origin_latitude and origin_longitude must be finite coordinates.")
        }
        guard let destination = coordinate(arguments["destination_latitude"], arguments["destination_longitude"]) else {
            throw MapsFailure(code: "invalid_argument", message: "destination_latitude and destination_longitude must be finite coordinates.")
        }
        let transport = try Transport.parse(arguments["transport"])
        let departure = arguments["departure"]
        let arrival = arguments["arrival"]
        if departure != nil && arrival != nil {
            throw MapsFailure(code: "invalid_argument", message: "Provide departure or arrival, not both.")
        }
        let timing: RouteTiming
        if let departure {
            guard let date = timestamp(departure) else {
                throw MapsFailure(code: "invalid_argument", message: "departure must be an ISO 8601 timestamp with seconds and an explicit offset or Z.")
            }
            timing = .departAt(date)
        } else if let arrival {
            guard let date = timestamp(arrival) else {
                throw MapsFailure(code: "invalid_argument", message: "arrival must be an ISO 8601 timestamp with seconds and an explicit offset or Z.")
            }
            timing = .arriveBy(date)
        } else {
            timing = .departNow
        }
        self.origin = origin
        self.destination = destination
        self.transport = transport
        self.timing = timing
    }
}

public struct RouteStep: Equatable, Sendable {
    public var instructions: String
    public var notice: String?
    public var distanceMeters: Double
}

public struct Route: Equatable, Sendable {
    public var name: String?
    public var distanceMeters: Double
    public var expectedTravelTimeSeconds: Double
    public var hasTolls: Bool
    public var hasHighways: Bool
    public var advisoryNotices: [String]
    public var steps: [RouteStep]
}

public struct TravelEstimate: Equatable, Sendable {
    public var distanceMeters: Double
    public var expectedTravelTimeSeconds: Double
    public var expectedDeparture: Date
    public var expectedArrival: Date
}

public enum RoutePlan: Equatable, Sendable {
    case routes(RoutedTransport, [Route])
    case eta(TravelEstimate)
}

public struct PlaceSearchResult: Equatable, Sendable {
    public var places: [Place]
    public var boundingRegion: SearchRegion?

    public init(places: [Place], boundingRegion: SearchRegion?) {
        self.places = places
        self.boundingRegion = boundingRegion
    }
}

public protocol MapsClient: Sendable {
    func search(_ query: PlaceQuery) async throws -> PlaceSearchResult
    func route(_ query: RouteQuery) async throws -> RoutePlan
}

public struct MapsFailure: Error, Equatable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public func mapKitResult(operation: String, arguments: [String: JSONValue], client: any MapsClient) async -> JSONValue {
    guard let operation = MapsOperation(rawValue: operation) else {
        return ToolError(code: "invalid_argument", message: "Unknown maps operation.").result()
    }
    do {
        switch operation {
        case .searchPlaces:
            let query = try PlaceQuery(arguments: arguments)
            let result = try await client.search(query)
            return encodeSearch(query: query, result: result)
        case .directions:
            let query = try RouteQuery(arguments: arguments)
            let plan = try await client.route(query)
            return encodeDirections(query: query, plan: plan)
        }
    } catch let failure as MapsFailure {
        return ToolError(code: failure.code, message: failure.message).result()
    } catch {
        return ToolError(code: "mapkit_error", message: error.localizedDescription).result()
    }
}

private func encodeSearch(query: PlaceQuery, result: PlaceSearchResult) -> JSONValue {
    .object([
        "ok": .bool(true),
        "limit": .int(Int64(query.limit)),
        "bounding_region": result.boundingRegion.map(regionJSON) ?? .null,
        "places": .array(result.places.prefix(query.limit).map(placeJSON))
    ])
}

private func encodeDirections(query: RouteQuery, plan: RoutePlan) -> JSONValue {
    var object: [String: JSONValue] = [
        "ok": .bool(true),
        "transport": .string(query.transport.rawValue)
    ]
    switch plan {
    case .routes(let mode, let routes):
        object["detail"] = .string("route")
        object["transport"] = .string(mode.rawValue)
        object["routes"] = .array(routes.map(routeJSON))
    case .eta(let estimate):
        object["detail"] = .string("eta")
        object["transport"] = .string("transit")
        object["eta"] = estimateJSON(estimate)
    }
    return .object(object)
}

private func placeJSON(_ place: Place) -> JSONValue {
    .object([
        "name": place.name.map(JSONValue.string) ?? .null,
        "latitude": jsonNumber(place.coordinate.latitude),
        "longitude": jsonNumber(place.coordinate.longitude),
        "address": place.address.map(JSONValue.string) ?? .null,
        "phone": place.phone.map(JSONValue.string) ?? .null,
        "url": place.url.map(JSONValue.string) ?? .null,
        "time_zone": place.timeZone.map(JSONValue.string) ?? .null,
        "category": place.category.map(JSONValue.string) ?? .null
    ])
}

private func regionJSON(_ region: SearchRegion) -> JSONValue {
    .object([
        "latitude": jsonNumber(region.center.latitude),
        "longitude": jsonNumber(region.center.longitude),
        "latitude_delta": jsonNumber(region.latitudeDelta),
        "longitude_delta": jsonNumber(region.longitudeDelta)
    ])
}

private func routeJSON(_ route: Route) -> JSONValue {
    .object([
        "name": route.name.map(JSONValue.string) ?? .null,
        "distance_meters": jsonNumber(route.distanceMeters),
        "expected_travel_time_seconds": jsonNumber(route.expectedTravelTimeSeconds),
        "has_tolls": .bool(route.hasTolls),
        "has_highways": .bool(route.hasHighways),
        "advisory_notices": .array(route.advisoryNotices.map(JSONValue.string)),
        "steps": .array(route.steps.map { step in
            .object([
                "instructions": .string(step.instructions),
                "notice": step.notice.map(JSONValue.string) ?? .null,
                "distance_meters": jsonNumber(step.distanceMeters)
            ])
        })
    ])
}

private func estimateJSON(_ estimate: TravelEstimate) -> JSONValue {
    .object([
        "distance_meters": jsonNumber(estimate.distanceMeters),
        "expected_travel_time_seconds": jsonNumber(estimate.expectedTravelTimeSeconds),
        "expected_departure": .string(utcTimestamp(estimate.expectedDeparture)),
        "expected_arrival": .string(utcTimestamp(estimate.expectedArrival))
    ])
}

func jsonNumber(_ value: Double) -> JSONValue {
    if value.rounded() == value, abs(value) < 1e15, let int = Int64(exactly: value) {
        return .int(int)
    }
    return .double(value)
}

private func utcTimestamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.string(from: date)
}

private func coordinate(_ latitude: JSONValue?, _ longitude: JSONValue?) -> Coordinate? {
    guard let latitude = finiteDouble(latitude), let longitude = finiteDouble(longitude) else { return nil }
    return Coordinate(latitude, longitude)
}

private func finiteDouble(_ value: JSONValue?) -> Double? {
    switch value {
    case .int(let int):
        return Double(int)
    case .double(let double) where double.isFinite:
        return double
    default:
        return nil
    }
}

private func intValue(_ value: JSONValue?) -> Int? {
    switch value {
    case .int(let int):
        return Int(exactly: int)
    case .double(let double):
        return Int(exactly: double)
    default:
        return nil
    }
}

private func timestamp(_ value: JSONValue) -> Date? {
    guard case .string(let text) = value else { return nil }
    guard text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text)
}

private extension JSONValue {
    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
