import CoreLocation
import Foundation
import MapKit

public final class MapKitClient: MapsClient, @unchecked Sendable {
    public init() {}

    public func search(_ query: PlaceQuery) async throws -> PlaceSearchResult {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query.naturalLanguage
        if let region = query.region {
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: region.center.latitude, longitude: region.center.longitude),
                span: MKCoordinateSpan(latitudeDelta: region.latitudeDelta, longitudeDelta: region.longitudeDelta)
            )
        }
        let response = try await MKLocalSearch(request: request).start()
        let places = response.mapItems.compactMap(place(from:)).prefix(query.limit)
        return PlaceSearchResult(places: Array(places), boundingRegion: searchRegion(response.boundingRegion))
    }

    public func route(_ query: RouteQuery) async throws -> RoutePlan {
        let request = MKDirections.Request()
        request.source = mapItem(query.origin)
        request.destination = mapItem(query.destination)
        switch query.timing {
        case .departNow:
            break
        case .departAt(let date):
            request.departureDate = date
        case .arriveBy(let date):
            request.arrivalDate = date
        }
        switch query.transport {
        case .transit:
            request.transportType = .transit
            let response = try await MKDirections(request: request).calculateETA()
            return .eta(TravelEstimate(
                distanceMeters: response.distance,
                expectedTravelTimeSeconds: response.expectedTravelTime,
                expectedDeparture: response.expectedDepartureDate,
                expectedArrival: response.expectedArrivalDate
            ))
        case .routed(let mode):
            request.transportType = try mapTransport(mode)
            request.requestsAlternateRoutes = true
            let response = try await MKDirections(request: request).calculate()
            let routes = response.routes.map(route(from:))
            guard !routes.isEmpty else {
                throw MapsFailure(code: "not_found", message: "MapKit returned no route for these coordinates.")
            }
            return .routes(mode, routes)
        }
    }
}

private func mapTransport(_ mode: RoutedTransport) throws -> MKDirectionsTransportType {
    switch mode {
    case .automobile: return .automobile
    case .walking: return .walking
    case .cycling:
        // MKDirectionsTransportType.cycling is part of the macOS 26 SDK.
        #if compiler(>=6.2)
        return .cycling
        #else
        throw MapsFailure(code: "unsupported", message: "Cycling routes require the macOS 26 SDK.")
        #endif
    }
}

private func mapItem(_ coordinate: Coordinate) -> MKMapItem {
    let core = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    // MKMapItem(location:address:) is part of the macOS 26 SDK.
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        return MKMapItem(location: CLLocation(latitude: core.latitude, longitude: core.longitude), address: nil)
    }
    #endif
    return MKMapItem(placemark: MKPlacemark(coordinate: core))
}

private func place(from item: MKMapItem) -> Place? {
    guard !item.isCurrentLocation, let coordinate = coordinate(of: item) else { return nil }
    return Place(
        name: item.name,
        coordinate: coordinate,
        address: addressLine(of: item),
        phone: item.phoneNumber,
        url: item.url?.absoluteString,
        timeZone: item.timeZone?.identifier,
        category: item.pointOfInterestCategory?.rawValue
    )
}

private func coordinate(of item: MKMapItem) -> Coordinate? {
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        return Coordinate(item.location.coordinate.latitude, item.location.coordinate.longitude)
    }
    #endif
    return Coordinate(item.placemark.coordinate.latitude, item.placemark.coordinate.longitude)
}

private func addressLine(of item: MKMapItem) -> String? {
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        if let line = item.addressRepresentations?.fullAddress(includingRegion: true, singleLine: true), !line.isEmpty {
            return line
        }
    }
    #endif
    return joinedAddress(item.placemark)
}

private func joinedAddress(_ placemark: MKPlacemark) -> String? {
    let parts = [
        placemark.subThoroughfare,
        placemark.thoroughfare,
        placemark.locality,
        placemark.administrativeArea,
        placemark.postalCode,
        placemark.country
    ].compactMap { $0 }.filter { !$0.isEmpty }
    guard !parts.isEmpty else { return nil }
    return parts.joined(separator: ", ")
}

private func searchRegion(_ region: MKCoordinateRegion) -> SearchRegion? {
    guard let center = Coordinate(region.center.latitude, region.center.longitude) else { return nil }
    return SearchRegion(center: center, latitudeDelta: region.span.latitudeDelta, longitudeDelta: region.span.longitudeDelta)
}

private func route(from item: MKRoute) -> Route {
    Route(
        name: item.name.isEmpty ? nil : item.name,
        distanceMeters: item.distance,
        expectedTravelTimeSeconds: item.expectedTravelTime,
        hasTolls: item.hasTolls,
        hasHighways: item.hasHighways,
        advisoryNotices: item.advisoryNotices,
        steps: item.steps.map { step in
            RouteStep(instructions: step.instructions, notice: step.notice, distanceMeters: step.distance)
        }
    )
}
