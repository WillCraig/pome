# Search places

Search places lets a user look up a place by name or address and read back coordinates. It does not save a favorite, start navigation, or read this Mac's location. The default-branch catalog in this checkout does not register the Maps tools. Drive this feature only when the binary's `pm tools` output lists `maps_search_places`.

## Sub-features

- `places-catalog` requires the Maps tool to be present before any query.
- `places-search` returns places for a specific query, or an empty `places` array when Apple Maps has no match.
- `places-fields` exposes name and coordinates the user would copy into directions.
- `places-network` performs a real Maps lookup rather than a dry run. These tools have no `dry_run` argument.

## How to get to it (user POV)

- Run `pm tools` and see `maps_search_places`.
- Run `pm call maps_search_places --json '{"query":"Ferry Building San Francisco","limit":1}'`.
- If the tool name is absent, the user cannot search from this binary.

## Driving it with verify-pome

Preconditions:

- `verify-pome doctor` reported `worth_driving=yes`.
- `doctor/tools.names.txt` contains `maps_search_places`. If it does not, write `unreachable=unknown_tool` to `$VERIFY_POME_EVIDENCE_DIR/search-places/skip.txt` and stop. Do not call the tool, and do not substitute a Reminders or Calendar command.

- **Search.** Look up one well-known place. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature search-places --name ferry --dest scratch -- call maps_search_places --json '{"query":"Ferry Building San Francisco","limit":1}'`. `ferry.exit` is `0`. Stdout has `ok` true, `limit` 1, and a `places` array whose length is 0 or 1.
- **Fields.** When `places` has one object, it has `name`, `latitude`, and `longitude`. `latitude` is between -90 and 90. `longitude` is between -180 and 180.
- **Empty is a result.** A `places` array of length 0 with `ok` true means the lookup finished and Apple Maps returned nothing. That is not a `not_found` error. `not_found` is the directions failure when MapKit has no route.
- **Count proof.** Write the count and whether coordinates came back, not the address. Run `python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); rows=d["places"]; row=rows[0] if rows else {}; open(sys.argv[2],"w").write("place_count=%s\nhas_coordinates=%s\n" % (len(rows), "yes" if rows and isinstance(row.get("latitude"), (int, float)) and isinstance(row.get("longitude"), (int, float)) else "no"))' "$VERIFY_POME_SCRATCH/search-places/ferry.stdout" "$VERIFY_POME_EVIDENCE_DIR/search-places/count.txt"`.
- **Proof.** Keep `count.txt`. Leave `ferry.stdout` in scratch. The full payload can include an address, phone, and URL.

## Gotchas

- A binary built from this checkout's default branch returns `unknown_tool` for `maps_search_places`. Report `skip.txt` and stop.
- There is no `dry_run` on this tool. The command contacts Apple's Maps service. It still does not read this Mac's location. Do not request location permission for it.
- `pm doctor` does not start a location session and does not list Maps permission. Missing Maps tools are a catalog gap, not a Calendar or Reminders grant.
- Pass `region` only when the recipe is checking a bounded area. Omitting `region` lets Apple Maps bias the query without using this Mac's location.
- Copy coordinates into `maps_directions` only in a later feature. A place name is not a directions argument. This recipe stops at the search result.
