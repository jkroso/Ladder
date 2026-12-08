# 18 Lochiel St — Hillside Earthworks & Soil Removal Quote

> **Replaces:** Civil 3D / QGIS (site survey & cut/fill surfaces) → Excel (bulking, truck loads & rates) → Mail (quarry disposal quote) → MS Project (crew dispatch) → DocuSign (builder sign-off)

Estimating soil removal on a sloping block usually means exporting contours from GIS, measuring pads in CAD, typing volumes into a haulage spreadsheet, and emailing disposal quotes back and forth. Here Ladder's **Geo** extension computes cut-and-fill volumes live from the interactive site map and flows them straight into truck loads, disposal costs, compliance checks, and the excavation schedule.

## 1. Site & Project Contacts

```contact
Mark Kowalski
role: Construction Manager
company: Ridgeview Homes
email: mark@ridgeviewhomes.example
mobile: 0414 555 318
address: 18 Lochiel Street, Karabar NSW 2620
note: Needs bulk excavation cleared before slab crew arrives Monday.

Samira Patel
role: Earthworks Estimator
company: Redline Civil & Excavation
email: samira@redlinecivil.example
mobile: 0419 555 904
address: 9 Stephens Road, Queanbeyan NSW 2620
```
## 2. Interactive Site Survey & Cut/Fill (`geo`)

Set the finished floor levels to !`upper_rl = 594.4m` for the **Upper Pad** and !`lower_rl = 592.4m` for the **Lower Pad**.

*Try it: drag `594.4m` or `592.4m` above — or drag any pad corner vertex on the map — to watch cut/fill shading, truck loads, cost breakdown, and compliance checks recalculate live.*

```geo
{
      "type": "FeatureCollection",
      "name": "Hillside Parcel",
      "features": [
        {
          "type": "Feature",
          "id": "lot_101",
          "properties": {
            "dp": "DP1261884",
            "name": "Lot 101",
            "zoning": "R2",
            "layer": "parcel",
            "address": "18 Lochiel Street, Karabar NSW 2620"
          },
          "geometry": {
            "coordinates": [
              [
                [149.2364057, -35.3722024, 597.0],
                [149.2361524, -35.3721644, 601.0],
                [149.2360536, -35.3727067, 590.0],
                [149.236306, -35.3727337, 589.0],
                [149.2364057, -35.3722024, 597.0]
              ]
            ],
            "type": "Polygon"
          }
        },
        {
          "type": "Feature",
          "id": "upper_pad",
          "properties": {
            "floor_elevation": "upper_rl",
            "constraints": [
              {"edge1": 1.0, "edge2": 2.0, "type": "perpendicular"},
              {"edge1": 2.0, "edge2": 3.0, "type": "perpendicular"},
              {"edge1": 3.0, "edge2": 4.0, "type": "perpendicular"},
              {"edge1": 4.0, "edge2": 1.0, "type": "perpendicular"}
            ],
            "name": "Upper Pad",
            "layer": "building"
          },
          "geometry": {
            "coordinates": [
              [
                [149.2361396, -35.3723728, 595.02],
                [149.236281, -35.3723912, 593.53],
                [149.2362619, -35.3724892, 591.99],
                [149.2361205, -35.3724708, 592.74],
                [149.2361396, -35.3723728, 595.02]
              ]
            ],
            "type": "Polygon"
          }
        },
        {
          "type": "Feature",
          "id": "lower_pad",
          "properties": {
            "floor_elevation": "lower_rl",
            "constraints": [
              {"edge1": 1.0, "edge2": 2.0, "type": "perpendicular"},
              {"edge1": 2.0, "edge2": 3.0, "type": "perpendicular"},
              {"edge1": 3.0, "edge2": 4.0, "type": "perpendicular"},
              {"edge1": 4.0, "edge2": 1.0, "type": "perpendicular"},
              {"edge1": 1.0, "edge2": 3.0, "type": "equal"},
              {"edge1": 2.0, "edge2": 4.0, "type": "equal"}
            ],
            "name": "Lower Pad",
            "layer": "building"
          },
          "geometry": {
            "coordinates": [
              [
                [149.2361357, -35.3724726, 592.64],
                [149.2362666, -35.3724893, 591.98],
                [149.2362513, -35.3725694, 590.84],
                [149.2361204, -35.3725527, 591.15],
                [149.2361357, -35.3724726, 592.64]
              ]
            ],
            "type": "Polygon"
          }
        },
        {
          "type": "Feature",
          "id": "driveway",
          "properties": {
            "name": "Access Track",
            "layer": "track"
          },
          "geometry": {
            "coordinates": [
              [149.2361546, -35.3727584, 589.7],
              [149.2362197, -35.372658, 590.5],
              [149.2362392, -35.3725672, 592.1]
            ],
            "type": "LineString"
          }
        },
        {
          "type": "Feature",
          "id": "contour_592",
          "properties": {"name": "592m Contour", "layer": "contour", "elevation": 592.0},
          "geometry": {
            "coordinates": [
              [149.23603, -35.372644, 592.0],
              [149.236194, -35.372581, 592.0],
              [149.236362, -35.372516, 592.0]
            ],
            "type": "LineString"
          }
        },
        {
          "type": "Feature",
          "id": "contour_595",
          "properties": {"name": "595m Contour", "layer": "contour", "elevation": 595.0},
          "geometry": {
            "coordinates": [
              [149.236063, -35.372476, 595.0],
              [149.236228, -35.372412, 595.0],
              [149.236396, -35.372348, 595.0]
            ],
            "type": "LineString"
          }
        },
        {
          "type": "Feature",
          "id": "contour_598",
          "properties": {"name": "598m Contour", "layer": "contour", "elevation": 598.0},
          "geometry": {
            "coordinates": [
              [149.236097, -35.372307, 598.0],
              [149.236261, -35.372244, 598.0],
              [149.23643, -35.372179, 598.0]
            ],
            "type": "LineString"
          }
        },
        {
          "type": "Feature",
          "id": "bm_1",
          "properties": {"name": "Survey Benchmark", "layer": "benchmark", "elevation": 600.5},
          "geometry": {
            "coordinates": [149.23616, -35.372216, 600.5],
            "type": "Point"
          }
        }
      ]
    }
```

Parcel area: !`hillside_parcel.features.lot_101.area` · total pad footprint: !`hillside_parcel.building_area` · bulk soil cut: **!`hillside_parcel.cut`** · on-site fill: **!`hillside_parcel.fill`** · access track: !`hillside_parcel.features.access_track.length` (max grade !`hillside_parcel.features.access_track.max_slope`%).

### Cut & Fill by Pad Level

```chart
title: Cut vs fill volumes by floor pad (m³)
kind: bars
from: Earthworks
show: Cut, Fill
```

### Driveway Elevation Profile

```chart
title: Access track ground elevation profile
kind: lines
from: Access Track Profile
show: Elevation
```

## 3. Soil Removal, Haulage & Cost Estimate

Plant wet-hire, cartage, and disposal unit rates load from [plant-rates.csv](plant-rates.csv), paired with the quarry confirmation email in [tip-quote.eml](tip-quote.eml).

```load
from: plant-rates.csv
```

*Try it: drag `Clay bulking factor`, `Truck capacity`, or `VENM tip fee` below — or nudge a pad's floor elevation on the map above — to watch loose spoil volume, truck loads, and total quote recalculate live.*

%%wide%%
```sheet
Soil cut =            hillside_parcel.cut
Soil fill =           hillside_parcel.fill
Net bank cut =        max(0m^3, soil cut - soil fill)
Clay bulking factor = 1.50
Loose soil to haul =  net bank cut * clay bulking factor
Truck capacity =      10m^3
Truck loads =         ceil(loose soil to haul / truck capacity)
Excavation rate =     68AUD / m^3
Excavation cost =     soil cut * excavation rate
Haulage cost =        truck loads * 265AUD
VENM tip fee =        42AUD / m^3
Disposal cost =       loose soil to haul * venm tip fee
Driveway width =      3.2m
Driveway paving =     hillside_parcel.features.access_track.length * driveway width * (95AUD / m^2)
Survey and compaction = 1450AUD + 620AUD
Total earthworks =    excavation cost + haulage cost + disposal cost + driveway paving + survey and compaction
```

After reusing !`soil_fill` of excavated material on-site for the lower fill apron, Redline Civil needs to cart **!`round(loose_soil_to_haul.value, digits=1)` m³** of bulked clay off-site — **!`Int(truck_loads)` bogie tipper loads** — for a fixed-price earthworks quote of **!`total_earthworks`**.

### Quote Breakdown

| Stage | Cost (AUD) |
|---|---|
| Bulk Excavation | !`excavation_cost` |
| Bogie Tipper Haulage | !`haulage_cost` |
| VENM Quarry Disposal | !`disposal_cost` |
| Driveway Base & Grading | !`driveway_paving` |
| Survey & Pad Compaction | !`survey_and_compaction` |

```chart
title: Earthworks quote breakdown (AUD)
kind: bars
```

### Floor Level Sensitivity

*Hover along either curve to see how raising or lowering a pad's finished floor level trades off bulk excavation against fill import.*

%%wide%%
```sheet
Upper pad RL = 592.8m to 595.5m
Upper cut =    hillside_parcel.features.upper_pad.cut_at(upper pad rl)
Upper fill =   hillside_parcel.features.upper_pad.fill_at(upper pad rl)
```

```chart
title: Upper pad cut vs fill across finished floor elevation (m³)
kind: lines
```

%%wide%%
```sheet
Lower pad RL = 591.8m to 594.2m
Lower cut =    hillside_parcel.features.lower_pad.cut_at(lower pad rl)
Lower fill =   hillside_parcel.features.lower_pad.fill_at(lower pad rl)
```

```chart
kind: lines
title: Lower pad cut vs fill across finished floor elevation (m³)
colours: Lower cut = purple, Lower fill = yellow
```

%%wide%%
```sheet
Fill import rate = 110AUD / m^3
Compaction rate =  22AUD / m^3
Upper net cut =    max(0m^3, upper cut - upper fill)
Upper net fill =   max(0m^3, upper fill - upper cut)
Upper loose soil = upper net cut * clay bulking factor
Upper loads =      ceil(upper loose soil / truck capacity)
Upper pad cost =   upper cut * excavation rate + upper loads * 265AUD + upper loose soil * venm tip fee + upper net fill * fill import rate + upper fill * compaction rate
```

%%wide%%
```sheet
Lower net cut =    max(0m^3, lower cut - lower fill)
Lower net fill =   max(0m^3, lower fill - lower cut)
Lower loose soil = lower net cut * clay bulking factor
Lower loads =      ceil(lower loose soil / truck capacity)
Lower pad cost =   lower cut * excavation rate + lower loads * 265AUD + lower loose soil * venm tip fee + lower net fill * fill import rate + lower fill * compaction rate
```

```chart
kind: lines
title: Pad earthworks cost across finished floor elevation (AUD)
show: Upper pad cost, Lower pad cost
from: Floor Level Sensitivity 3, Floor Level Sensitivity 4
x: Floor RL
colours: Lower pad cost = purple
```

### Site & Council Compliance Checks

```check
hillside_parcel.features.access_track.max_slope <= 20  # max 20% residential driveway grade
hillside_parcel.building_area <= hillside_parcel.features.lot_101.area * 0.45  # 45% R2 site coverage cap
truck_loads <= 40  # 20 loads/day quarry cap × 2 pad-cut days (tip-quote.eml)
```

## 4. Excavation Schedule & Builder Sign-Off

- [x] Lodge Dial Before You Dig & confirm VENM bore log with Samira
- [x] Confirm Bungendore Quarry tipper slot allocation (`tip-quote.eml`)
- [ ] Erect sediment fence & surveyor batter peg-out
- [ ] Cut Upper & Lower house pads and load out bogie tippers
- [ ] Compact fill apron to 98% MDD & spread DGB20 driveway base
- [ ] Final level verification & slab handover with Mark

```schedule
start: 2026-12-08

Erect sediment fence & surveyor batter peg-out | after Lodge Dial Before You Dig & confirm VENM bore log with Samira
Cut Upper & Lower house pads and load out bogie tippers | 2 days | after Erect sediment fence & surveyor batter peg-out
Compact fill apron to 98% MDD & spread DGB20 driveway base | after Cut Upper & Lower house pads and load out bogie tippers
Final level verification & slab handover with Mark | after Compact fill apron to 98% MDD & spread DGB20 driveway base
```

By signing below, Ridgeview Homes approves the bulk excavation, haulage of **!`Int(truck_loads)` loads** (!`round(loose_soil_to_haul.value, digits=1)` m³ loose VENM), and driveway base works at 18 Lochiel St for **!`total_earthworks`**.

```signature
name: Mark Kowalski
```
