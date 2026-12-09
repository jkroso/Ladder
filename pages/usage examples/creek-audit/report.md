# Blackwood Creek — Quarterly Water Quality Audit

> **Replaces:** ArcGIS (site corridor map) → Photos (station log) → Excel (lab exceedances & forms) → Word (remediation plan) → PDF Signer (inspector sign-off)

Field inspections usually mean exporting GPS pins, matching camera rolls to spreadsheets, and pasting screenshots into a Word report. Here the corridor map, station photo gallery, live threshold filter, field-entry form, dilution math, logged hours, remediation schedule, and signed sign-off live in one file.

## 1. Corridor Map & Field Team

```contact
Dr. Priya Nair
role: Senior Environmental Inspector
company: Hunter Catchment Authority
email: priya.nair@catchment.example
mobile: 0421 555 390
address: 120 Hunter Street, Newcastle NSW 2300

Samira Haddad
role: Stormwater Compliance Engineer
company: Lake Macquarie Council
email: s.haddad@council.example
address: 126 Main Road, Speers Point NSW 2284
```

```map
-32.9614, 151.6172
```

## 2. Sampling Station Photo Log

*Click any station photo to inspect full-screen and step downstream with →.*

```gallery
in: photos
```

## 3. Lab Exceedances & Live Field Log

[samples.csv](samples.csv) holds six laboratory grab samples from the 7.2 km creek corridor. The filter below isolates stations exceeding the **25 NTU** EPA sediment guideline and plots them automatically.

*Try it: click the `Turbidity_NTU` column header or remove the chip to see all six stations on the chart.*

```filter
from: samples.csv
where: Turbidity_NTU > 25
sort: Turbidity_NTU, largest first
```

```chart
title: Stations exceeding 25 NTU sediment guideline
show: Turbidity_NTU
by: Site
```

### Additional Spot Readings (Field Entry Form)

*Try it: type a new spot check in the form below and press Return — Ladder appends a validated row straight into the table.*

| Station | Date | Turbidity_NTU | Status | Followup |
|---|---|---|---|---|
| BC-03 | 2026-12-04 | 46.8 | Exceedance | Yes |
| BC-04 | 2026-12-04 | 61.5 | Exceedance | Yes |
| BC-05 | 2026-12-04 | 29.4 | Exceedance | Yes |
| BC-06 | 2026-12-04 | 17.8 | Pass | No |

```form
title: Log follow-up spot reading
```

## 4. Field Hours & Sediment Basin Sizing

Logged inspection hours below feed directly into the audit fee calculation alongside the temporary sediment-trap volume calculator.

```timelog
2026-12-04 07:30-11:00 Dr. Priya Nair | Field sampling
2026-12-04 12:00-14:30 Samira Haddad | Lab QA review
2026-12-05 09:00-11:30 Dr. Priya Nair | Report drafting
```

*Try it: drag `Peak runoff flow` or `Retention time` to resize the temporary silt-trap basin at Station BC-04.*

```sheet
Peak runoff flow = 180litre / s
Retention time = 25minute
Basin volume = convert(m^3, peak runoff flow * retention time)
Basin depth = 1.5m
Basin footprint = basin volume / basin depth
Field audit hours = field sampling + lab qa review + report drafting
Audit fee = field audit hours * (145AUD / hr)
```

Station BC-04 requires a temporary sediment basin of **!`round(basin_volume.value, digits=1)` m³** (!`round(basin_footprint.value, digits=1)` m² footprint at !`basin_depth` depth). Total billable inspection effort to date is !`field_audit_hours` (**!`audit_fee`**).

## 5. Remediation Action Plan

- [x] Field sampling across stations BC-01 through BC-06
- [x] Lab QA review and exceedance verification with Priya
- [ ] Install silt curtains downstream of Quarry Culvert BC-03
- [ ] Issue stormwater rectification notice via Samira
- [ ] Excavate temporary sediment basin at Outfall BC-04
- [ ] Re-sample stations BC-03, BC-04, and BC-05 after rain event

```schedule
start: 2026-12-07

Field sampling across stations BC-01 through BC-06 | 1 day
Lab QA review and exceedance verification with Priya | 1 day | after Field sampling across stations BC-01 through BC-06
Install silt curtains downstream of Quarry Culvert BC-03 | 2 days | after Lab QA review and exceedance verification with Priya
Issue stormwater rectification notice via Samira | 1 day | after Lab QA review and exceedance verification with Priya
Excavate temporary sediment basin at Outfall BC-04 | 3 days | after Install silt curtains downstream of Quarry Culvert BC-03
Re-sample stations BC-03, BC-04, and BC-05 after rain event | 1 day | after Excavate temporary sediment basin at Outfall BC-04
```

## 6. Inspector Sign-Off

I certify that the field observations, laboratory readings, and remediation milestones above accurately reflect the Q4 2026 Blackwood Creek inspection.

```signature
name: Dr. Priya Nair
```
