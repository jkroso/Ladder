# 48 Banksia Rd — Solar & Battery Proposal

> **Replaces:** Bluebeam (PDF takeoff) → Excel (costing & payback) → MS Project (install schedule) → DocuSign (client sign-off)

One project folder takes this retrofit from roof survey to signed contract. Measure the roof plan, drag an assumption in the cost sheet, or slide the schedule day — every downstream figure, chart, and task follows live.

## 1. Site & Contacts

```contact
Elena Ross
role: Homeowner
email: elena.ross@example.com
mobile: 0412 555 204
address: 48 Banksia Road, Newcastle NSW 2300
note: Prefers weekday install; dog in backyard.

Dan Brooks
role: Lead Estimator & CEC Installer
company: Coastal Solar & Storage
email: dan@coastalsolar.example
mobile: 0418 555 811
address: 14 Industrial Drive, Mayfield NSW 2304
```

```map
-32.9267, 151.7789
```

### Site Inspection Photos

*Click any photo to view full-screen and step through with ← / →.*

```gallery
in: site-photos
```

## 2. Roof Takeoff (`roof-plan.pdf`)

Measure the north roof pitch straight off [roof-plan.pdf](roof-plan.pdf) with the skylight cut out, count the 450 W array layout, and trace the DC conduit run to the east-wall switchboard.

*Try it: click the plan, add or delete a panel mark, or drag a corner of the north pitch — the cost sheet below updates immediately.*

```takeoff
plan: roof-plan.pdf
page: 1
scale: 1:100

area | North roof pitch
  92.0,56.0 426.5,56.0 426.5,158.0 92.0,158.0
  cut 182.7,71.6 245.1,71.6 245.1,108.4 182.7,108.4
count | Solar panels
  112.0,84.0 142.0,84.0 168.0,84.0 262.0,84.0 292.0,84.0 322.0,84.0 352.0,84.0 382.0,84.0 410.0,84.0 112.0,132.0 148.0,132.0 184.0,132.0 220.0,132.0 256.0,132.0 292.0,132.0 328.0,132.0 364.0,132.0 400.0,132.0
length | DC conduit run | +10%
  120.0,158.0 426.5,158.0 426.5,224.0
```

## 3. Supplier Catalogue & Live Quote

The equipment schedule loads live from [materials.csv](materials.csv), and the sheet below pulls `solar panels`, `north roof pitch`, and `dc conduit run` straight from the takeoff above.

```load
from: materials.csv
```

*Try it: drag `Battery price`, `Electricity tariff`, or `Panel wattage` left and right to watch the total quote, payback period, and breakdown chart recalculate live.*

```sheet
Panel wattage = 450W
Array size = solar panels * panel wattage
Roof coverage = solar panels * 1.95m^2 / north roof pitch
Panel cost = solar panels * 215AUD
Inverter and protection = 2890AUD + 490AUD
Battery price = 7450AUD
Mounting and conduit = 12 * 68AUD + dc conduit run * (14AUD / m)
Installation labour = 2150AUD
Gross total = panel cost + inverter and protection + battery price + mounting and conduit + installation labour
STC rebate = 3650AUD
Net customer price = gross total - stc rebate
Daily sun hours = 4.4hr
Annual generation = array size * daily sun hours * 365
Electricity tariff = 0.36AUD / kWh
Annual savings = annual generation * electricity tariff
Simple payback = net customer price / annual savings
```

With !`solar_panels` panels covering !`round(roof_coverage * 100, digits=1)`% of the usable north pitch, this !`convert(kW, array_size)` system generates roughly !`round(Int, convert(kWh, annual_generation).value)` kWh per year — paying itself back in **!`round(simple_payback, digits=1)` years** at a net installed price of **!`net_customer_price`**.

### Quote Breakdown

| Component | Cost (AUD) |
|---|---|
| Solar Panels | !`panel_cost` |
| Hybrid Inverter & Protection | !`inverter_and_protection` |
| 13.5 kWh Home Battery | !`battery_price` |
| Mounting & DC Conduit | !`mounting_and_conduit` |
| CEC Installation Crew | !`installation_labour` |

```chart
title: Installed cost breakdown (before STC rebate)
kind: bars
```

## 4. Installation Schedule

One task list powers the day slider, Kanban board, and Gantt schedule. Hover any task to see it highlight across all three blocks.

- [x] Site survey and switchboard audit with Elena
- [x] Submit Ausgrid export approval
- [ ] Order panels, inverter, and battery from SolarDirect
- [ ] Mount north-pitch rails and flashings
- [ ] Install 18 panels and run DC conduit to MSB
- [ ] Mount inverter, battery, and bi-directional meter
- [ ] Grid commissioning and handover walk-through with Elena

*Try it: drag the day slider across December to preview the install crew's progress, or drag a card across the board.*

```day
```

```board
columns: Planned, On Site, Complete

Order panels, inverter, and battery from SolarDirect | On Site
```

```schedule
start: 2026-12-07

Site survey and switchboard audit with Elena | 1 day
Submit Ausgrid export approval | 2 days | after Site survey and switchboard audit with Elena
Order panels, inverter, and battery from SolarDirect | 3 days | after Submit Ausgrid export approval
Mount north-pitch rails and flashings | 1 day | after Order panels, inverter, and battery from SolarDirect
Install 18 panels and run DC conduit to MSB | 1 day | after Mount north-pitch rails and flashings
Mount inverter, battery, and bi-directional meter | 1 day | after Install 18 panels and run DC conduit to MSB
Grid commissioning and handover walk-through with Elena | 1 day | after Mount inverter, battery, and bi-directional meter
```

## 5. Client Acceptance

By signing below, the homeowner approves the !`convert(kW, array_size)` solar + 13.5 kWh battery installation at 48 Banksia Rd for **!`net_customer_price`** (incl. GST, after STC assignment).

```signature
name: Elena Ross
```
