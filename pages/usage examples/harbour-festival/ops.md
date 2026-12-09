# Harbour Lights Night Market — Operations Plan

Producing a waterfront night market usually means juggling CAD layouts, vendor spreadsheets, poster proofs, and shift rosters across five apps. Here the site takeoff, crew contacts, unpaid-vendor filter, live crowd-capacity and budget sheet, layered poster, and run-of-show schedule stay connected in one folder.

## 1. Venue Site Plan Takeoff (`site-plan.pdf`)

Measure the perimeter crowd-control fencing, net standing crowd area (with the 5 × 5 m FOH Mix tower cut out), and lighting tower positions directly on [site-plan.pdf](site-plan.pdf) (1:500 @ A1).

*Try it: drag a corner of `Main crowd zone` or add a lighting tower — the capacity and budget sheet in Section 3 updates live.*

```takeoff
plan: site-plan.pdf
page: 1
scale: 1:500

area | Main crowd zone
  1242.6,848.2 1205.6,801.4 1277.1,718.4 1504.2,534.8 1682.0,757.0 1598.0,820.9 1574.7,849.0 1369.8,1010.2
  cut 1371.0,790.9 1391.4,771.2 1411.0,791.6 1390.6,811.3
length | Perimeter fencing
  1125.9,895.5 1117.3,884.5 1161.9,800.5 1239.7,665.8 1278.8,621.2 1529.4,421.3 1571.1,393.9 1648.6,364.2 1738.4,352.6 1809.2,361.5 1861.5,379.0 1915.5,406.4 1906.4,427.0 2071.5,521.4 1959.7,736.5 1853.5,913.4 1702.8,1030.5 1731.4,1075.8 1648.2,1157.6 1497.1,1277.4 1344.3,1474.2 899.6,1253.6 965.8,1140.8 1115.4,949.3 1096.2,918.1 1125.9,895.5
count | Lighting towers
  1185.0,815.0 1365.0,625.0 1555.0,470.0 1785.0,455.0 1965.0,560.0 1865.0,825.0 1660.0,865.0 1445.0,1005.0 1315.0,1210.0 1080.0,1165.0
```

## 2. Precinct Map & Key Leads

```contact
show: table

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

## 3. Vendor Compliance & Live Budget

Filter [vendors.csv](vendors.csv) to chase stallholders with unpaid fees, and review live site economics below.

```filter
from: vendors.csv
where: Paid is No
sort: Fee_AUD, largest first
```

*Try it: drag `Space per guest`, `Stall fees revenue`, or `Sponsor grant` to test crowd capacity and net surplus — `main crowd zone`, `perimeter fencing`, and `lighting towers` all flow in automatically.*

%%wide%%
```sheet
Space per guest = 1.5m^2
Safe crowd capacity = floor(main crowd zone / space per guest)
Fencing hire = perimeter fencing * (18AUD / m)
Lighting hire = lighting towers * 340AUD
Generator and stage = 6800AUD
Total costs = fencing hire + lighting hire + generator and stage
Stall fees revenue = 4130AUD
Bar and ticket revenue = 16500AUD
Sponsor grant = 6500AUD
Total revenue = stall fees revenue + bar and ticket revenue + sponsor grant
Net surplus = total revenue - total costs
```

The promenade supports **!`Int(safe_crowd_capacity)`** concurrent guests in the main stage zone (!`round(main_crowd_zone.value, digits=1)` m² net). With !`lighting_towers` lighting towers and !`round(perimeter_fencing.value, digits=1)` m of fencing, the event projects a net surplus of **!`net_surplus`**.

### Budget Summary

| Line | Amount (AUD) |
|---|---|
| Fencing Hire | !`fencing_hire` |
| Lighting Towers | !`lighting_hire` |
| Generator & Stage | !`generator_and_stage` |
| Projected Surplus | !`net_surplus` |

```chart
kind: doughnut
title: Event cost structure & projected surplus (AUD)
```

## 4. Event Poster (`poster/`)

Click the top-right button on the poster preview to adjust typography, colour grading, or layout layers in Ladder's image editor (or press ⌘E on `project.art` to edit layers as text).

```view
poster/project.art
aspect: 16:10
```

## 5. Run-of-Show Schedule & Crew Board

- [x] Confirm council waterfront permit with Tessa
- [x] Finalise 60 kVA generator load plan with Owen
- [ ] Chase unpaid stall fees from 3 pending vendors
- [ ] Erect perimeter fencing and lighting towers
- [ ] Run electrical test-and-tag across Food Row with Owen
- [ ] Open Main Entry Gate for Harbour Lights Night Market
- [ ] Pack down stage, fencing, and waterfront sweep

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

```timelog
task: Erect perimeter fencing and lighting towers

2026-12-18 13:17-17:30 Tessa Nguyen
2026-12-19 08:30-12:00 Owen Gallagher
2026-12-19 13:00-16:30 Tessa Nguyen
```

### Crew Expenses

```sheet
Crew hours logged = erect perimeter fencing and lighting towers
Crew rate = 65AUD / hr
Crew labour = crew hours logged * crew rate
```

Logged crew shifts total **!`crew_hours_logged`** (**!`crew_labour`** at !`crew_rate`).
