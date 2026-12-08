# Relay v2 — Product Launch War Room

> **Replaces:** Loom / Otter (customer voice note) → Looker / SQL (beta funnel) → Lucidchart (launch diagram) → Premiere (promo cut) → Illustrator (campaign poster) → Asana (launch calendar & board)

A product launch normally scatters customer quotes, SQL metrics, diagrams, video cuts, posters, and launch checklists across six tools. Here the whole launch lives in one folder where every asset stays editable in place.

## 1. Customer Discovery Note (`customer-call.m4a`)

Listen to the beta customer clip directly inline (hover to transcribe on-device on macOS 26+):

![Beta customer call — Northstar Labs](customer-call.m4a)

> *"Cutting sync lag down to 14 ms meant our Sydney and Berlin engineers stopped colliding on branches — onboarding took five minutes."* — CTO, Northstar Labs

## 2. Beta Funnel Performance (`funnel.db`)

Live SQL over [funnel.db](funnel.db) aggregates signups, activation rate, and recurring revenue by acquisition channel — feeding the chart right beneath it.

*Try it: click any heading to sort, or open [funnel.db](funnel.db) to inspect or edit rows directly.*

```query
from: funnel.db
select
  c.channel as Channel,
  count(s.id) as Teams,
  sum(s.activated) as Activated,
  sum(s.plan_mrr) as Beta_MRR_USD,
  c.spend_usd as Spend_USD
from campaigns c
join signups s on s.campaign_id = c.id
group by c.id
sort: Beta_MRR_USD, largest first
```

```chart
title: Beta MRR vs campaign spend by channel (USD)
show: Beta_MRR_USD, Spend_USD
by: Channel
```

## 3. Launch & Activation Architecture (`architecture.d2`)

Open [architecture.d2](architecture.d2) to edit the full diagram or inspect the inline view below:

```d2
direction: right
ph: Product Hunt
docs: Docs & Changelog
webinar: Partner Webinar
sandbox: Instant Sandbox {shape: hexagon}
edge: Global Sync Edge (14 ms) {shape: cloud}
paid: Paid Workspace {shape: person}
ph -> sandbox
docs -> sandbox
webinar -> sandbox
sandbox -> edge: live trial
edge -> paid: upgrade
```

## 4. Launch Creative — Promo Video & Campaign Poster

Both creative projects live directly inside this folder. Click the top-right button on either preview to jump into Ladder's timeline video editor ([promo/](promo)) or layered image editor ([poster/](poster)), then press ⌘⌥← to return.

### Promo Teaser (`promo/`)

```view
promo/project.cut
aspect: 16:9
```

### Campaign Poster (`poster/`)

```view
poster/project.art
aspect: 16:10
```

## 5. Launch Week Calendar & Readiness Board

Every dated to-do item populates both the month calendar and the launch board automatically. Drag an item to another day on the calendar or move a card to **Ready** to tick it off.

- [x] Lock beta funnel benchmarks in `funnel.db` 2026-12-08
- [x] Finalise 15-second teaser cut in `promo/` 2026-12-10
- [ ] Export high-res social cards from `poster/` 2026-12-11
- [ ] Publish Relay v2 docs & migration guide 2026-12-14
- [ ] Go live on Product Hunt & send launch email 2026-12-15
- [ ] Host live partner Q&A webinar 2026-12-17

```calendar
month: 2026-12

2026-12-12 | Press embargo briefing
2026-12-15 | Relay v2 Public Launch
```

```board
columns: Draft, Review, Ready

Export high-res social cards from `poster/` 2026-12-11 | Review
Publish Relay v2 docs & migration guide 2026-12-14 | Draft
Go live on Product Hunt & send launch email 2026-12-15 | Draft
Host live partner Q&A webinar 2026-12-17 | Draft
```
