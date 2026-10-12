import XCTest
@testable import MapsBridge
import PomeCore

final class MapsTests: XCTestCase {
    func testSearchReturnsTheFixturePlaces() async {
        let coordinate = Coordinate(48.8606, 2.3376)!
        let place = Place(name: "Louvre Museum", coordinate: coordinate, address: "75001 Paris, France", phone: nil, url: nil, timeZone: "Europe/Paris", category: nil)
        let region = SearchRegion(center: coordinate, latitudeDelta: 0.02, longitudeDelta: 0.02)!
        let client = FixtureMapsClient(searchResult: PlaceSearchResult(places: [place], boundingRegion: region))
        let value = await mapKitResult(
            operation: "maps_search_places",
            arguments: ["query": .string("Louvre Museum"), "limit": .int(3)],
            client: client
        )
        XCTAssertEqual(value, .object([
            "ok": .bool(true),
            "limit": .int(3),
            "bounding_region": .object([
                "latitude": .double(48.8606),
                "longitude": .double(2.3376),
                "latitude_delta": .double(0.02),
                "longitude_delta": .double(0.02)
            ]),
            "places": .array([.object([
                "name": .string("Louvre Museum"),
                "latitude": .double(48.8606),
                "longitude": .double(2.3376),
                "address": .string("75001 Paris, France"),
                "phone": .null,
                "url": .null,
                "time_zone": .string("Europe/Paris"),
                "category": .null
            ])])
        ]))
        XCTAssertEqual(client.searches.count, 1)
        XCTAssertTrue(client.routes.isEmpty)
    }

    func testWalkingDirectionsReturnWrittenSteps() async {
        let client = FixtureMapsClient(plan: .routes(.walking, [Route(
            name: nil,
            distanceMeters: 3200,
            expectedTravelTimeSeconds: 2400,
            hasTolls: false,
            hasHighways: false,
            advisoryNotices: [],
            steps: [RouteStep(instructions: "Head south", notice: nil, distanceMeters: 120)]
        )]))
        let value = await mapKitResult(operation: "maps_directions", arguments: [
            "origin_latitude": .double(48.8606),
            "origin_longitude": .double(2.3376),
            "destination_latitude": .double(48.8584),
            "destination_longitude": .double(2.2945),
            "transport": .string("walking")
        ], client: client)
        XCTAssertEqual(value["ok"], .bool(true))
        XCTAssertEqual(value["detail"], .string("route"))
        XCTAssertEqual(value["transport"], .string("walking"))
        XCTAssertEqual(value["routes"]?.array?.count, 1)
        XCTAssertEqual(value["routes"]?.array?.first?["steps"]?.array?.first?["instructions"], .string("Head south"))
        XCTAssertEqual(value["routes"]?.array?.first?["distance_meters"], .int(3200))
        XCTAssertNil(value["eta"])
        XCTAssertEqual(client.routes.count, 1)
        XCTAssertTrue(client.searches.isEmpty)
    }

    func testTransitReturnsTravelTimeWithoutSteps() async {
        let departure = Date(timeIntervalSince1970: 1_791_392_400)
        let arrival = Date(timeIntervalSince1970: 1_791_394_200)
        let client = FixtureMapsClient(plan: .eta(TravelEstimate(
            distanceMeters: 12000,
            expectedTravelTimeSeconds: 1800,
            expectedDeparture: departure,
            expectedArrival: arrival
        )))
        let value = await mapKitResult(operation: "maps_directions", arguments: [
            "origin_latitude": .int(40),
            "origin_longitude": .int(-73),
            "destination_latitude": .int(40),
            "destination_longitude": .int(-74),
            "transport": .string("transit"),
            "departure": .string("2026-10-07T13:00:00-04:00")
        ], client: client)
        XCTAssertEqual(value["detail"], .string("eta"))
        XCTAssertEqual(value["transport"], .string("transit"))
        XCTAssertNil(value["routes"])
        XCTAssertEqual(value["eta"]?["distance_meters"], .int(12000))
        XCTAssertEqual(value["eta"]?["expected_travel_time_seconds"], .int(1800))
        XCTAssertEqual(value["eta"]?["expected_departure"], .string("2026-10-07T17:00:00Z"))
        XCTAssertEqual(value["eta"]?["expected_arrival"], .string("2026-10-07T17:30:00Z"))
    }

    func testEmptySearchIsSuccessAndAMissingRouteIsNotFound() async {
        let empty = await mapKitResult(operation: "maps_search_places", arguments: ["query": .string("nowhere")], client: FixtureMapsClient(searchResult: PlaceSearchResult(places: [], boundingRegion: nil)))
        XCTAssertEqual(empty["ok"], .bool(true))
        XCTAssertEqual(empty["places"], .array([]))
        XCTAssertEqual(empty["bounding_region"], .null)

        let missing = await mapKitResult(operation: "maps_directions", arguments: [
            "origin_latitude": .int(1),
            "origin_longitude": .int(2),
            "destination_latitude": .int(3),
            "destination_longitude": .int(4)
        ], client: ThrowingMapsClient(failure: MapsFailure(code: "not_found", message: "MapKit returned no route for these coordinates.")))
        XCTAssertEqual(missing["error"]?["code"], .string("not_found"))
    }

    func testInvalidCoordinatesAndBothTimesNeverCallTheClient() async {
        let client = FixtureMapsClient()
        let latitude = await mapKitResult(operation: "maps_search_places", arguments: [
            "query": .string("cafe"),
            "region": .object([
                "latitude": .double(91),
                "longitude": .int(0),
                "latitude_delta": .int(1),
                "longitude_delta": .int(1)
            ])
        ], client: client)
        XCTAssertEqual(latitude["error"]?["code"], .string("invalid_argument"))
        let span = await mapKitResult(operation: "maps_search_places", arguments: [
            "query": .string("cafe"),
            "region": .object([
                "latitude": .int(0),
                "longitude": .int(0),
                "latitude_delta": .int(0),
                "longitude_delta": .int(1)
            ])
        ], client: client)
        XCTAssertEqual(span["error"]?["code"], .string("invalid_argument"))
        let both = await mapKitResult(operation: "maps_directions", arguments: [
            "origin_latitude": .int(1),
            "origin_longitude": .int(2),
            "destination_latitude": .int(3),
            "destination_longitude": .int(4),
            "departure": .string("2026-10-07T13:00:00Z"),
            "arrival": .string("2026-10-07T14:00:00Z")
        ], client: client)
        XCTAssertEqual(both["error"]?["code"], .string("invalid_argument"))
        let bare = await mapKitResult(operation: "maps_directions", arguments: [
            "origin_latitude": .int(1),
            "origin_longitude": .int(2),
            "destination_latitude": .int(3),
            "destination_longitude": .int(4),
            "departure": .string("2026-10-07T13:00:00")
        ], client: client)
        XCTAssertEqual(bare["error"]?["code"], .string("invalid_argument"))
        XCTAssertTrue(client.searches.isEmpty)
        XCTAssertTrue(client.routes.isEmpty)
    }

    func testMapsSourcesDoNotStartALocationSessionOrScript() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/MapsBridge")
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), Set(["Maps.swift", "MapKitClient.swift"]))
        let banned = [
            "CLLocationManager",
            "mapItemForCurrentLocation",
            "forCurrentLocation",
            "startUpdatingLocation",
            "requestLocation",
            "startMonitoringSignificantLocationChanges",
            "requestWhenInUseAuthorization",
            "openInMaps",
            "NSAppleScript",
            "osascript"
        ]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for symbol in banned {
                XCTAssertFalse(source.contains(symbol), "\(file.lastPathComponent) contains \(symbol)")
            }
        }
    }
}

private extension JSONValue {
    var array: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }
}

private final class FixtureMapsClient: MapsClient, @unchecked Sendable {
    var searches: [PlaceQuery] = []
    var routes: [RouteQuery] = []
    var searchResult: PlaceSearchResult
    var plan: RoutePlan

    init(searchResult: PlaceSearchResult = PlaceSearchResult(places: [], boundingRegion: nil), plan: RoutePlan = .routes(.automobile, [])) {
        self.searchResult = searchResult
        self.plan = plan
    }

    func search(_ query: PlaceQuery) async throws -> PlaceSearchResult {
        searches.append(query)
        return searchResult
    }

    func route(_ query: RouteQuery) async throws -> RoutePlan {
        routes.append(query)
        return plan
    }
}

private struct ThrowingMapsClient: MapsClient {
    var failure: MapsFailure

    func search(_ query: PlaceQuery) async throws -> PlaceSearchResult { throw failure }
    func route(_ query: RouteQuery) async throws -> RoutePlan { throw failure }
}
