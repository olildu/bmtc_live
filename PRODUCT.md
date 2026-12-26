# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

New design work targets the Flutter iPhone app in `mobile/`. The website (`public/index.html`, live at https://bmtc.olildu.dpdns.org) is its sibling: the app should end up with all of the website's features.

## Users

The owner and their friends, riding BMTC buses in Bengaluru. It is a personal tool first: it can assume regular routes and tolerate rough edges.

## Product Purpose

Show where my bus is. On the first screen, seeing the bus move live on a map wins over every other job. Knowing when to leave and planning how to get somewhere come after it.

It works when a rider can open the app, find their bus and trust what it shows.

## Positioning

- Shows live buses under every route ID that Chalo uses for a route, including duplicates and short runs. The trip planner's own ID alone missed about half of a route's live buses when compared with BMTC's portal (2026-11-01).
- Follows several buses at once, with one Live Activity per tracked bus.
- Combines live buses with the scheduled metro in one journey.

## Operating Context

- Used on the move: walking to a stop, waiting at one, or riding.
- A tracked bus is followed from the lock screen while the phone is locked.
- Main workflows: Nearby, Plan trip, Track a route, and Tracking (the buses being followed).

## Capabilities and Constraints

**Data**
- Live positions and ETAs come from Chalo's unofficial backend, which can change or block access.
- There is no citywide live feed. Buses are found per area or per route.
- Some vehicles in the feed have stopped reporting, sometimes for weeks. A frozen position must not be shown as live.
- Metro times and train positions are scheduled, not live. The BMTC timetable is also scheduled, and its coverage is uneven. Both must be labelled as scheduled.
- BMTC sends no crowding data.

**iPhone app**
- Flutter 3.50.2 through fvm, Clean Architecture, iOS 17 or later.
- Free Apple account: no push notifications and no TestFlight, and the app must be re-signed from Xcode every 7 days.
- Tracking in the background relies on background location keeping the app running. Not yet tested on a physical iPhone.
- iOS shows one Dynamic Island activity per app, and stacks an app's activities on the lock screen.

**Terms**
- Route number (500-D), route ID (Chalo's internal ID), route group (all IDs of one route), boarding stop, passed bus.

**Undecided**
- Whether to add a server `/api/journeys` endpoint so the app only does live scoring.

## Brand Commitments

- The iPhone app is map first, with the pixel street on Tracking. The clickable mock in `mobile/design/mock/` is settled before the Flutter screens are built.
- Name: BMTC Live.
- Dark theme only.
- The owner's portfolio (olildu.github.io, design system in its `HANDOFF.md`) is the binding reference for the iPhone app.
- Copy is plain and factual.

## Evidence on Hand

- Live API: `/api/nearby`, `/api/plan`, `/api/route` and the others listed in `AGENTS.md`.
- Feed and endpoint research: `reverse-engineering/FINDINGS.md`.
- Metro and timetable data: `public/metro.json`, `data/timetable.json.gz`.
- There are no testimonials, user numbers or press. Do not invent any.

## Product Principles

1. The bus comes first. Where it is now should be visible without a tap.
2. Never pass off old or scheduled data as live. Say when a bus was last seen.
3. Show only what matters: the ride, the walk, and buses that are still coming.
4. Speed over ceremony.
