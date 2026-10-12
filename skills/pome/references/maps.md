# Maps decisions

Use `maps_search_places` for a name or address. Copy the latitude and longitude from the place you chose into `maps_directions`. A place name is not a directions argument. Pass `region` when the area is known.

`transport` defaults to `automobile`. `walking` and `cycling` also return written steps. `transit` returns travel time only, with no steps. Pass `departure` or `arrival`, not both. A timestamp needs seconds and an explicit offset or `Z`.

These tools send the query, region, and coordinates to Apple's Maps service. They do not read this Mac's location, start a location session, or read significant-location history. Do not ask for location permission. `pm doctor` does not construct a location manager.

There is no saved-place, favorite, or guide write. MapKit does not expose one. Do not invent a tool call for it.

Pome does not start turn-by-turn navigation. Report the place name, coordinates, and the travel time or step instructions the tool returned. An empty `places` array means nothing matched. `not_found` means no route.
