# Harbour Lights Night Market — Operations Plan

> **Replaces:** AutoCAD / PDF (venue takeoff) → Google Maps (precinct & contacts) → Excel (vendor roster & budget) → Illustrator (wayfinding poster) → Notion / Gantt (run-of-show & shifts)

Producing a waterfront night market usually means juggling CAD layouts, vendor spreadsheets, poster proofs, and shift rosters across five apps. Here the site takeoff, crew contacts, unpaid-vendor filter, live crowd-capacity and budget sheet, layered poster, and run-of-show schedule stay connected in one folder.

## 1. Venue Site Plan Takeoff (`site-plan.pdf`)

Measure the perimeter crowd-control fencing, net standing crowd area (with the main stage deck cut out), and lighting tower positions directly on [site-plan.pdf](site-plan.pdf).

*Try it: drag a corner of `Main crowd zone` or add a lighting tower — the capacity and budget sheet in Section 3 updates live.*

```takeoff
plan: site-plan.pdf
page: 1
scale: 1:200

area | Main crowd zone
  68.0,82.0 380.0,82.0 380.0,252.0 68.0,252.0
  cut 68.0,110.0 153.0,110.0 153.0,224.0 68.0,224.0
length | Perimeter fencing
  54.0,54.0 54.0,280.8 507.5,280.8 507.5,54.0
count | Lighting towers
  72.0,68.0 230.0,68.0 388.0,68.0 72.0,268.0 388.0,268.0 492.0,170.0
```

## 2. Precinct Map & Key Leads

```contact
Tessa Nguyen
role: Event Operations Director
company: Harbour Events Co
email: tessa@harbourevents.example
mobile: 0415 555 620
address: 1 Honeysuckle Drive, Newcastle NSW 2300

Owen Gallagher
role: Site Electrical Lead
company: Hunter Event Power
email: owen@eventpower.example
mobile: 0409 555 712
address: 22 Steel Street, Newcastle West NSW 2302
```

```map
-32.9261, 151.7734
```

## 3. Vendor Compliance, Shift Hours & Live Budget

Filter [vendors.csv](vendors.csv) to chase stallholders with unpaid fees, then track bump-in crew hours and live site economics below.

```filter
from: vendors.csv
where: Paid is No
sort: Fee_AUD, largest first
```

```timelog
2026-12-18 13:00-17:30 Tessa Nguyen | Site bump in
2026-12-19 08:30-12:00 Owen Gallagher | Electrical test
2026-12-19 13:00-16:30 Tessa Nguyen | Stall check in
```

*Try it: drag `Space per guest`, `Stall fees revenue`, or `Sponsor grant` to test crowd capacity and net surplus — `main crowd zone`, `perimeter fencing`, `lighting towers`, and logged crew hours all flow in automatically.*

```sheet
Space per guest = 1.5m^2
Safe crowd capacity = floor(main crowd zone / space per guest)
Fencing hire = perimeter fencing * (18AUD / m)
Lighting hire = lighting towers * 340AUD
Generator and stage = 3200AUD
Crew hours logged = site bump in + electrical test + stall check in
Crew labour = crew hours logged * (65AUD / hr)
Total costs = fencing hire + lighting hire + generator and stage + crew labour
Stall fees revenue = 4130AUD
Sponsor grant = 4500AUD
Total revenue = stall fees revenue + sponsor grant
Net surplus = total revenue - total costs
```

The promenade supports **!`Int(safe_crowd_capacity)`** concurrent guests in the main stage zone (!`round(main_crowd_zone.value, digits=1)` m² net). With !`lighting_towers` lighting towers, !`round(perimeter_fencing.value, digits=1)` m of fencing, and !`crew_hours_logged` of logged crew shifts, the event projects a net surplus of **!`net_surplus`**.

### Budget Summary

| Line | Amount (AUD) |
|---|---|
| Fencing Hire | !`fencing_hire` |
| Lighting Towers | !`lighting_hire` |
| Generator & Stage | !`generator_and_stage` |
| Crew Labour | !`crew_labour` |
| Projected Surplus | !`net_surplus` |

```chart
title: Event cost structure & projected surplus (AUD)
kind: bars
```

## 4. Event Poster (`poster/`)

Click the top-right button on the poster preview to adjust typography, colour grading, or layout layers in Ladder's image editor (or press ⌘E on `project.art` to edit layers as text).

```view
poster/project.art
aspect: 16:10
```

## 5. Run-of-Show Schedule & Crew Board

*Try it: scrub the `day` slider from Dec 17 to Dec 20 to watch bump-in, show day, and pack-down move across both the Gantt schedule and crew board.*

- [x] Confirm council waterfront permit with Tessa
- [x] Finalise 60 kVA generator load plan with Owen
- [ ] Chase unpaid stall fees from 3 pending vendors
- [ ] Erect perimeter fencing and lighting towers
- [ ] Run electrical test-and-tag across Food Row with Owen
- [ ] Open Main Entry Gate for Harbour Lights Night Market
- [ ] Pack down stage, fencing, and waterfront sweep

```day
```

```board
columns: Prep, Bump-In, Done

Chase unpaid stall fees from 3 pending vendors | Prep
Erect perimeter fencing and lighting towers | Bump-In
Run electrical test-and-tag across Food Row with Owen | Bump-In
Open Main Entry Gate for Harbour Lights Night Market | Prep
Pack down stage, fencing, and waterfront sweep | Prep
```

```schedule
start: 2026-12-17

Confirm council waterfront permit with Tessa | 1 day
Finalise 60 kVA generator load plan with Owen | 1 day
Chase unpaid stall fees from 3 pending vendors | 1 day | after Confirm council waterfront permit with Tessa
Erect perimeter fencing and lighting towers | 1 day | after Chase unpaid stall fees from 3 pending vendors
Run electrical test-and-tag across Food Row with Owen | 1 day | after Erect perimeter fencing and lighting towers
Open Main Entry Gate for Harbour Lights Night Market | 1 day | after Run electrical test-and-tag across Food Row with Owen
Pack down stage, fencing, and waterfront sweep | 1 day | after Open Main Entry Gate for Harbour Lights Night Market
```
