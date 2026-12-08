# The Wharf 4 Tender — Investigation Dossier

> **Replaces:** Premiere (hearing cut) → Acrobat (FOI PDF exhibit) → SQL / Excel (tender & donor records) → Google Maps (registered offices) → Trello (legal clearance)

When a public-interest story moves from tip-off to legal clearance, every claim must trace back to primary evidence. Here the broadcast cut, FOI exhibit PDF, SQLite tender database, entity map, evidence canvas, and fact-check board stay linked inside one folder.

## 1. Senate Hearing Cut (`hearing/`)

Press Space to play the 18-second testimony cut with exhibit overlays and captions, or click the top-right button to open the full timeline editor (and ⌘E inside `project.cut` to inspect the edit as plain text).

```view
hearing/project.cut
aspect: 16:9
```

## 2. Primary Exhibits (`foi-14b.pdf` & `tip-off.eml`)

The initial lead arrived in [tip-off.eml](tip-off.eml). Page 1 of [foi-14b.pdf](foi-14b.pdf) confirms Variation Order #07 (+$57.5M AUD) was executed on **14 October 2026** — three days before Board ratification — with Clause 14.3 waiving competitive bids.

```view
foi-14b.pdf
aspect: 4:3
```

## 3. Tender & Donor Cross-Check (`tenders.db`)

Live SQL against [tenders.db](tenders.db) joins `companies`, `bids`, and `donations` — comparing initial tender pricing, sole-source variations, and disclosed donations. Open [tenders.db](tenders.db) directly to inspect the tables or view its foreign-key diagram.

*Try it: press ⌥ and click the query block to edit the SQL, or click the chart's top-left menu to switch chart types.*

```query
from: tenders.db
select
  c.name as Company,
  round(sum(b.original_aud_m), 1) as Initial_M,
  round(sum(b.variation_aud_m), 1) as Variations_M,
  coalesce((select sum(d.amount_aud) from donations d where d.company_id = c.id), 0) as Donations_AUD
from companies c
join bids b on b.company_id = c.id
group by c.id
sort: Variations_M, largest first
```

```chart
title: Contract variations ($M) vs initial bids by company
show: Initial_M, Variations_M
by: Company
```

## 4. Entities & Locations

Each contact card below automatically pins its registered address onto the map and tracks open verification tasks that mention them.

```contact
Harbourline Maritime Group
kind: company
email: media@harbourline.example
address: 1 Macquarie Street, Sydney NSW 2000
note: Awarded W4-019 ($84.5M) + sole-source Variation #07 ($57.5M).

Pacific Dredge & Civil
kind: company
email: tenders@pacificdredge.example
address: 4 Wharf Road, Newcastle NSW 2300
note: Lowest initial W4-019 bid ($79.2M); not invited to re-bid.

Claire Okafor
role: Senior Investigative Reporter
company: Harbour Post
email: claire.okafor@harbourpost.example
```

```map
-33.8593, 151.2132
```

## 5. Evidence Map & Pre-Publication Clearance

```canvas
text size 24 0,0 Wharf 4 Evidence Trail
note 0,56 FOI-2026-14B Clause 14.3 (signed 14 Oct)
note 320,10 Board Minute 4.2 (ratified 17 Oct — 3 days late)
note 320,126 tenders.db: $425k donations to 2 policy trusts
note 640,68 Legal clearance & right-of-reply letter
join 2 3
join 2 4
join 3 5
join 4 5
```

*Try it: tick a verification item or drag a card across the legal board — both update the same Markdown lines.*

- [x] Verify FOI-2026-14B execution date against Hansard transcript
- [x] Reconcile `tenders.db` donations with NSW Electoral Commission filings
- [ ] Send right-of-reply questions to Harbourline Maritime Group
- [ ] Confirm Pacific Dredge & Civil quote exclusion with Claire
- [ ] Complete final defamation review before Sunday print deadline

```board
columns: Verify, Right of reply, Cleared

Send right-of-reply questions to Harbourline Maritime Group | Right of reply
Confirm Pacific Dredge & Civil quote exclusion with Claire | Verify
Complete final defamation review before Sunday print deadline | Verify
```
