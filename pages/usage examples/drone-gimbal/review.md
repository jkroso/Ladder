# Mk4 Drone Gimbal — EVT Design Freeze Review

> **Replaces:** SolidWorks (parametric CAD) → ANSYS (3D structural FEA) → Excel (BOM & lead times) → Mail (vendor quote) → Jira (EVT sign-off)

Hardware reviews usually splinter across five apps and stale screenshots. Here the parametric 3D SolidCraft yoke, live tetrahedral FEA solver, load & mass margin sheet, filterable BOM, CNC supplier email, tolerance sketch, and EVT release board live in one versioned folder.

## 1. Parametric 3D Assembly (`gimbal-yoke.sc`)

The 7075-T6 CNC yoke spans !`span = 118mm` with !`arm_height = 64mm` fork arms, !`wall = 8mm` wall thickness, !`gusset = 12mm` corner gussets, and !`bore = 24mm` pitch bearing bores.

*Try it: drag `12mm` (`gusset`) or `24mm` (`bore`) above and watch both the 3D SolidCraft model and the FEA stress study below update live — or click the top-right button on the view to open the full parametric CAD editor.*

```view
gimbal-yoke.sc
aspect: 16:9
```

## 2. 3D Structural FEA

Compute the 6g hard-landing load split across the two pitch bearing bores (`Load per arm`), then solve the 3D von Mises stress directly on `gimbal-yoke.sc` using Ladder's **FEA** extension.

*Try it: drag `Camera payload` or `Shock load factor` below — `Load per arm` recalculates and triggers a fresh 3D finite-element solve automatically.*

%%wide%%
```sheet
Camera payload = 5.00kg
Shock load factor = 6.0
Peak inertial load = camera payload * 1gravity * shock load factor
Load per arm = peak inertial load / 2
```

During a !`shock_load_factor`g landing, a !`camera_payload` payload places **!`round(load_per_arm.value, digits=1)` N** downward on each pitch bearing bore.

*Hover over any face to read local von Mises stress, click a face to inspect or change fixtures/loads, or press ⌘E on the block to inspect the plain-text study.*

```fea
name: yoke
part: gimbal-yoke.sc
material: E = 71.7GPa, nu = 0.33, fy = 503MPa, density = 2810kg/m^3
mesh: normal
span = span
arm_height = arm_height
wall = wall
gusset = gusset
bore = bore
fix face 9
load face 23: load_per_arm down
load face 24: load_per_arm down
gravity
show: stress
```

### Payload Sensitivity Curve

*Hover any point on the chart to inspect the inertial load at that payload mass.*

%%wide%%
```sheet
Test payload = 0.8kg to 2.2kg
Shock multiplier = 6.0
Design load = test payload * 1gravity * shock multiplier
```

```chart
title: 6g landing load vs camera payload
kind: lines
```

## 3. Long-Lead BOM, Mass & EVT Budget

Filter [bom.csv](bom.csv) down to parts with more than two weeks of lead time, inspect their cost profile, and export the supplier RFQ slice with one click.

*Try it: click any column header to change the sort or filter chips, or click Save to write `rfq-long-lead.csv`.*

```filter
from: bom.csv
where: Lead_Days > 14
sort: Lead_Days, largest first
```

```chart
title: Long-lead parts — unit cost (USD)
show: Unit_USD
by: Part
```

```save
to: rfq-long-lead.csv
```

### Mass & EVT Cost Budget

*Try it: drag `EVT batch size` or `Unit BOM cost` — `Camera payload` carries down live from Section 2.*

%%wide%%
```sheet
Gimbal assembly mass = 0.584kg
Total suspended mass = camera payload + gimbal assembly mass
Max airframe budget = 6.50kg
Mass headroom = max airframe budget - total suspended mass
Unit BOM cost = 589USD
EVT batch size = 25
EVT hardware spend = unit bom cost * evt batch size
```

At !`total_suspended_mass` all-up weight (!`round(convert(g, mass_headroom).value, digits=0)` g under the airframe limit), the EVT run of !`evt_batch_size` units totals **!`evt_hardware_spend`**.

## 4. Supplier Quote & Bearing Tolerance Callout

Open [supplier-quote.eml](supplier-quote.eml) directly in Ladder. Apex Precision CNC confirmed `±0.015 mm` on the pitch bearing bores.

```sketch
box 60,44 370,178
text 74,34 7075-T6 Yoke Fork (Rev C)
oval blue 102,82 178,158
text blue 86,198 Pitch bore 24.00 +-0.015 mm
oval blue 254,82 330,158
text blue 328.4,197.8 Coaxial within 0.02 mm
arrow red 438,76 374,108
text red 444,82 Add 12 mm corner gusset
```

## 5. EVT Release Checklist

*Drag a card to **Verified** to tick its checklist item automatically.*

- [x] Run 6g landing FEA on 7075-T6 Rev C yoke
- [x] Confirm ±0.015 mm bearing bore tolerance with Apex CNC
- [ ] Approve Moflon 12-channel slip ring backup vendor
- [ ] Release PO for 25-unit EVT machined batch
- [ ] Run sine-sweep vibration test on first-article yoke

```board
columns: Design, Prototype, Verified

Approve Moflon 12-channel slip ring backup vendor | Prototype
Release PO for 25-unit EVT machined batch | Design
Run sine-sweep vibration test on first-article yoke | Design
```
