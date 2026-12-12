# Painting the hall

This page is a normal Ladder page. The block at its end shows it as a publication, which [Typst](https://typst.app) sets. Change a word or a number, and the pages are set again.

## What we need

The hall has four walls and no windows. We paint it twice.[^coats]

```sheet
Wall length = 12m
Wall height = 2.4m
Area = wall length * wall height
Coats = 2
Coverage = 16m^2 / litre
Litres = area * coats / coverage
```

The paint covers !`area` with each coat. We need !`litres` of it.

> [!TIP] Buy one tin more
> A second tin of the same batch has the same colour. A tin from another batch may not.

## What it costs

| Item | Each | Count | Cost |
|:--|--:|--:|--:|
| Paint, 4 litres | $42.50 | 1 | $42.50 |
| Roller | $8.00 | 2 | $16.00 |
| Tape | $3.20 | 3 | $9.60 |
Table: The price of each thing ^prices

The paint is most of the cost, as [[#^prices]] and [[#^shares]] show.

```chart
show: Cost
title: The cost of each thing
```
Figure: Where the money goes ^shares

## The order of the work

1. Cover the floor.
2. Tape the edges.
3. Paint the ceiling, then the walls.

- [x] Measure the hall
- [ ] Buy the paint
- [ ] Paint

The area of a wall is its length times its height:

$$
A = l \times h
$$

[^coats]: One coat shows the old colour through it.

```typeset
template: article
author: Jo Bloggs
date: 10 December 2026
```
