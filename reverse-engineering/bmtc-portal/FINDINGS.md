# BMTC web portal (AVLS): findings

Source: BMTC's own commuter site, https://nammabmtcapp.karnataka.gov.in/commuter/ (page title "BMTC-AVLS"). It's an Angular 12 app (`main.50ac63eab887427a0df7.js`, saved here) talking to BMTC's own backend, **not** Chalo. Nothing below needs a login.

Everything here is **unofficial and undocumented**. Captured on 2026-10-31 by driving the site in headless Chrome. Status: **explored, not integrated** (see "Blocker").

## Files here

| File | What |
|---|---|
| `route-search.har` | Track a live route: search `500-D`, then route details and shape |
| `pages.har` | Loading each page (around-bus-station, time-table, journey-planner, fare-calculator, track-a-bus) |
| `timetable.har` | Timetable by stop: Hebbala Bridge → Central Silk Board |
| `planner-fare-track.har` | Journey planner, fare calculator, track bus `KA57F3669` |
| `samples/*.json` | One response per endpoint, named after it |
| `main.50ac63eab887427a0df7.js` | The app bundle. Every call is `this.http.post(\`${mobileUrl}/WebAPI/<Name>\`, ...)`, so `grep -o 'WebAPI/[A-Za-z0-9_]*'` lists them |
| `capture_*.py` | The Playwright scripts that made the HARs (needs `pip install playwright` and Google Chrome) |

## Host and headers

- Base: `https://bmtcmobileapi.karnataka.gov.in/WebAPI/<Name>`, always **POST** with a JSON body.
- Headers the app sends: `Content-Type: application/json`, `lan: en` (or `kn` for Kannada), `deviceType: WEB`. No auth token for the commuter features.
- CORS only allows `Origin: https://nammabmtcapp.karnataka.gov.in`.
- Responses look like `{data: [...], Message, Issuccess, exception, RowCount, responsecode}`. `SearchByRouteDetails_v4_web` is the exception: `{up: {data, mapData}, down: {data, mapData}, ...}`.
- Times are local IST strings in several formats: `"18:10"`, `"2026-10-31 18:26:00"`, `"10/31/2026 18:40:00"`, `"31-10-2026 18:25:07"`.

## Blocker

From the browser every call returns 200. From `curl` (same headers, plus `Origin`, `Referer` and a browser user agent) **every** request, even `GET /`, returns a bare nginx `403` with an empty body. So the server filters on something only a real browser has: other headers, the TLS fingerprint, or similar. Not investigated further, on purpose: getting past it means getting around a filter BMTC put there deliberately, and that decision is the owner's.

So right now `server.js` can't call it, and the page can't either (CORS). Ways in, if we decide to:
1. Work out what the filter checks and send it from `server.js`.
2. A headless-browser sidecar on oci-arm that calls the API from the portal page (what `capture_*.py` does).
3. A one-off offline export of static data (timetables, route list) into a JSON file, like `public/metro.json`.

## IDs

- BMTC has its own IDs, unrelated to Chalo's. Example: 500-D up is `routeid` 1795, and its parent `routeparentid` is 1066; Hebbala Bridge is `stationid` 20823.
- Route numbers are hyphenated: `500-D`, `V-500D`, `500-DG`, `500-D CSB-VNS` (variants have suffixes).
- **The join key with Chalo is the bus plate.** Chalo's `routes:` and `etas:` socket payloads carry `vNo` (e.g. `KA57F3669`), and BMTC has the same string as `vehiclenumber` / `busno` / `vehicleregno`. So BMTC data can be attached to buses we already show without mapping route or stop IDs.

## Endpoints

### Live

**`SearchRoute_v2`** `{"routetext":"50"}` → `[{routeno, routeparentid}]`. Route-number autocomplete.

**`SearchByRouteDetails_v4_web`** `{"routeid":<routeparentid>, "servicetypeid":0}` → about 1.2 MB for 500-D. `up.data` / `down.data` is one row per stop (`routeid, stationid, stationname, from, to, routeno, distance_on_station, centerlat, centerlong`), each with `vehicleDetails[]`:
```
vehicleid, vehiclenumber, servicetypeid, servicetype, centerlat, centerlong, heading,
eta ("2026-10-31 18:26:00" or ""), sch_arrivaltime, sch_departuretime,
actual_arrivaltime, actual_departuretime, sch_tripstarttime, sch_tripendtime,
currentlocationid, stopCoveredStatus (1 = passed), lastrefreshon, tripposition
```
**Scheduled and actual time for every stop of every bus**, so actual − scheduled = running delay. Chalo doesn't expose this. `mapData` holds the vehicle markers. The portal re-polls every 60 s.

**`ListVehicles`** `{"vehicleRegNo":"KA57F3669"}` → `[{vehicleid, vehicleregno}]`. Plate autocomplete.

**`VehicleTripDetails_v2_web`** `{"vehicleId":20981}` → `RouteDetails[]`, one row per stop of the bus's current trip: `tripid, routeno, busno, tripstatus ("Running"), sourcestation, destinationstation, servicetype, currentstop, nextstop, currlatitude/currlongitude, sch_arrivaltime, actual_arrivaltime, eta, tripstarttime, tripendtime, lastupdatedat, stopstatus`.

**`RoutePoints`** `{"routeid":1795}` → `[{latitude, longitude}]` (strings). The route shape.

### Planning and timetables

**`TripPlannerMSMD_OTP`** `{"fromStationId","fromLatitude","fromLongitude","toStationId","toLatitude","toLongitude","filterBy":0,"serviceTypeId":null,"fromDateTime":null,"lan":"en"}` → `{directRoutes, transferRoutes}`. Each leg has `tripId, routeno, distance, duration, fromStationName, toStationName, etaFromStation, etaToStation, approx_fare, polyline` (Google encoded), `carbon_emission_savings` and:
- `devicestatusflag` / `devicestatusnameflag`: `3` = "Tracking device is not installed". **Tells us a bus can't be tracked**, rather than leaving us to guess from silence.
- `busNo` / `vehicleId` (`"N/A"` / `0` when not assigned).

**`GetPathDetails_OTP`** `{data:[{tripId, fromStationId, toStationId, ...}]}`: the detail for a chosen leg (not captured).

**`GetTimetableByStation_v4`** `{"fromStationId","toStationId","p_startdate":"yyyy-MM-dd HH:mm","p_enddate":"yyyy-MM-dd HH:mm","p_isshortesttime":2,"p_routeid":"","p_date":"yyyy-MM-dd HH:mm"}` → scheduled trips between two stops: `routeid, routeno, routename, fromstationname, tostationname, starttime, traveltime, apptime, distance, platformnumber, baynumber`. It resolves nearby stops itself (asked for 20817 and got trips from 20823). **`fromStationId: 0` returns "Data not found"**, so it doesn't solve destination-only mode.

**`GetTimetableByRouteid_v3`** `{current_date, routeid, fromStationId, toStationId, ...}`: one route's timetable (not captured).

**`GetAllRouteList`** `null` → about 2 MB, every route: `routeid, routeno ("89-C UP"), routename, fromstationid, fromstation, tostationid, tostation`.

### Fares

**`GetFareRoutes`** `{"fromStationId","toStationId","lan":"English"}` → every route between two stops with `source_code`, `destination_code`, `fromdistance`, `todistance`, `route_direction`. Also a "routes between two stops" call, but again it needs both ends.

**`GetMobileFareData_v2`** `{routeno, routeid, route_direction, source_code, destination_code, ...}` (fields from `GetFareRoutes`) → the fare (not captured; needs a click on a result row).

**`GetFareFromRoute`** `{fromStationId, toStationId}`: older fare call.

### Search and reference

**`FindNearByBusStop_v2`** `{"stationName":"hebbal"}` → `[{routeid (actually the station id), routename (the stop name), center_lat, center_lon, routetypeid}]`. Despite the name, it's a stop search **by name**, not by location.

**`GetSearchPlaceData`** `{"placename":"hebbala bridge"}` → `[{title, placename, lat, lng}]`. Place geocoding.

**`AroundBusStops_v2_Webportal`** `{"lan":"en","deviceType":"WEB"}` → facilities near major bus stations (ATM, toilet, parking, pass counter...).

**`GetAllServiceTypes`** → `[{servicetypeid: 73, "AC"}, {72, "Non AC/Ordinary"}]`.

**`GetMapConfig`** → BMTC's Google Maps API key. **Don't use it.**

`GetHelplineData`, `CheckLogin`, `VerifyOtp`, `DeleteUser`, `getWaypoints(_v1)`, `GetAddress` exist too and don't matter for us.

## What we could use, ranked

1. **Running delay** ("8 min late" / "On time") on every bus in Track route, Nearby and Plan trip, from `SearchByRouteDetails_v4_web` scheduled vs actual times, joined to Chalo buses by plate.
2. **Scheduled departures when nothing is live**: `GetTimetableByStation_v4`. Night mode could say "next 500-D at 05:40" instead of re-planning for tomorrow 09:00 (`istTomorrow9()`). The same goes for Track route's empty state.
3. **"Runs but isn't tracked"**: `devicestatusflag` from the planner, instead of collapsing a route with no live bus as dead.
4. **Track by bus number**: `ListVehicles` → `VehicleTripDetails_v2_web`. Type the plate painted on the bus.
5. **A backup live source** if Chalo blocks the oci-arm IP (see Open work in `AGENTS.md`).

Not worth it: official fares (Chalo gives fares already), route shapes and stop search (we have both), facilities near stops, the Maps key.

1 and 2 come from the same data and fix the two weakest spots (no sense of delay, the night-time gap), so start there if this is picked up.

## Also looked at: Moovit (dead end)

- **moovitapp.com** is behind an AWS WAF JavaScript challenge (`x-amzn-waf-action: challenge`, empty 202 or 403 to plain requests). Automated browsing past it was refused, so the web app's internal API wasn't mapped.
- **The official API** (https://api-docs.moovit.com/api-docs/5.1/MoovitPublicTransitAPIs.html) is commercial: no self-signup, keys from helpdesk@moovit.com, volume-metered pricing, HMAC-SHA256 signed requests (`Authorization: hmacauth <sig>:<nonce>:<timestamp>`, plus `API_KEY` and `MOOVIT_METRO_ID` or `USER_LOC` headers). Hosts: `prod.app-lb.moovitapp.com/services-app/services`. 34 endpoints (`GetStopArrivals`, `GetLineArrivals`, `GetSuggestedRoutes`, `GetNearbyObjects`, `GetMetroServiceAlerts`, GTFS-RT feeds...).
- The only thing it has that we lack is user-reported **crowding** ("Crowdedness: Packed" in stop reviews) and service alerts. That isn't worth a paid licence.
