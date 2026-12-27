# BMTC Live

Tells you where your bus is in Bengaluru, and how to get where you're going by bus and metro.

**Website:** https://bmtc.olildu.dpdns.org · **Video and write-up:** https://olildu.github.io/work/bmtc-live/

[![A trip on the iPhone lock screen, from when to leave to when to get off, then in the Dynamic Island](docs/trip.gif)](https://olildu.github.io/work/bmtc-live/)

*A scripted test trip in the real app. Click it for the full video.*

## What it does

- **Nearby:** the buses coming to the stops around you, how many minutes away they are, and when to start walking.
- **Plan a trip:** by bus, metro or both, sorted by fastest, cheapest or less walking, with fares. It can add a bike taxi or auto for the part that is too far to walk.
- **Track a route:** every live bus on a route, on the map and against the stop list.
- **Follow a trip (iPhone app):** the lock screen and Dynamic Island show when to leave, how far the bus is, how many stops are left and when to get off.

The website works on phones and desktop. The iPhone app is not on the App Store, so you have to build it yourself.

![Trips to the airport on the website](docs/website.jpg)

## How it works

- **Live buses** come from the realtime feed behind the official BMTC app, which is run by Chalo. The website and the app read it directly.
- **Trips** come from my own planner, a RAPTOR search over the BMTC timetable and the metro schedule. It is written in Dart for the iPhone app and compiled to JavaScript for the website, so both use the same code. Chalo's planner is still there as a choice in Settings.
- **Arrival times** use the live bus you can still catch. When there isn't one, they fall back to the timetable.
- **Metro times** are scheduled, not live. Namma Metro has no public live feed.

The bus feed is unofficial and undocumented, so it can change or stop at any time. This project is not connected to BMTC, Chalo or BMRCL.

## What's where

| Path | What |
|---|---|
| `public/app/` | The website: plain JavaScript modules, no build step |
| `functions/api/` | The API handlers |
| `functions/planner/` | The trip planner, compiled from the app's Dart code |
| `server.js` | A Node server with no dependencies that serves the website and the API |
| `mobile/` | The iPhone app, in Flutter |
| `scripts/` | Builds the timetable, metro and planner files |
| `AGENTS.md` | The details: endpoints, data quirks and design decisions |

## Run it

The website needs Node 22:

```
node server.js   # http://localhost:3000
```

The iPhone app needs Flutter 3.50 and Xcode, and runs on iOS 17 or later:

```
cd mobile
flutter run
```

To run it on your own iPhone, set your own team under Signing in Xcode first.

## Data and credits

- BMTC timetable: [Vonter/bmtc-gtfs](https://github.com/Vonter/bmtc-gtfs) (ODbL)
- Metro schedule: [Vonter/bmrcl-gtfs](https://github.com/Vonter/bmrcl-gtfs) (ODbL)
- Map: [OpenFreeMap](https://openfreemap.org) and [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors
- Place search: [Photon](https://photon.komoot.io)
