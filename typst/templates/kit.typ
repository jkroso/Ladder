// What Ladder puts before the text of a Ladder page: the parts that a
// page of Markdown has and Typst has no word for, and the four templates.
// The text of the page comes after one line: #show: article.with(...)

// --- parts of a page ---------------------------------------------------------

// A to-do item: a box, with a tick when it's done, and the item's words
#let todo(done, depth: 0, body) = block(above: 0.65em, below: 0.65em, inset: (left: depth * 1.4em), grid(
  columns: (1.4em, 1fr),
  box(baseline: 0.12em, width: 0.78em, height: 0.78em, stroke: 0.5pt + luma(90), radius: 1.5pt,
      if done { align(center + horizon, text(size: 0.7em, weight: "bold", sym.checkmark)) }),
  body,
))

// A note that stands out of the text: a callout of Markdown
#let callout-colours = (
  note: rgb("#2f6fb5"), tip: rgb("#2e8555"), important: rgb("#7a4fb5"),
  warning: rgb("#b5791f"), caution: rgb("#b5362f"),
)
#let callout(kind, title, body) = {
  let colour = callout-colours.at(kind, default: luma(90))
  block(width: 100%, breakable: true, above: 1.2em, below: 1.2em,
        stroke: (left: 2pt + colour), inset: (left: 0.9em, rest: 0.35em), {
    set par(first-line-indent: 0pt)
    text(fill: colour, weight: "bold", size: 0.92em, title)
    parbreak()
    body
  })
}

// A table with a line over it, a line under its headings and a line under it
#let ruled(columns: 1, align: left, head: (), ..cells) = table(
  columns: columns, align: align, stroke: none, inset: (x: 0.6em, y: 0.38em),
  table.hline(stroke: 0.8pt),
  table.header(..head.map(c => strong(c))),
  table.hline(stroke: 0.45pt),
  ..cells,
  table.hline(stroke: 0.8pt),
)

// A drawing of a part of the page that Ladder made: a chart, a diagram, a sheet
// It's as wide as the text, but never taller than the room on a page
#let drawn(path) = layout(room => {
  let tall = measure(image(path, width: room.width)).height
  if tall > 0.92 * room.height { image(path, height: 0.92 * room.height) } else { image(path, width: room.width) }
})

// --- what the templates share --------------------------------------------------

#let founts = ("New Computer Modern", "Libertinus Serif")

#let dress(paper: "a4", margin: 2.5cm, font: none, size: 10pt, numbered: false, lang: "en", body) = {
  set page(paper: paper, margin: margin)
  set text(font: if font == none { founts } else { (font, ..founts) }, size: size, lang: lang)
  set par(justify: true, leading: 0.62em, spacing: 1.1em)
  set heading(numbering: if numbered { "1.1" } else { none })
  show heading: set block(above: 1.5em, below: 0.8em)
  show heading.where(level: 1): set text(size: 1.25em)
  show heading.where(level: 2): set text(size: 1.08em)
  show heading.where(level: 3): set text(size: 1em, style: "italic", weight: "regular")
  set list(indent: 0.6em, body-indent: 0.6em)
  set enum(indent: 0.6em, body-indent: 0.6em)
  show raw: set text(font: ("DejaVu Sans Mono", "Menlo"), size: 0.86em)
  show raw.where(block: true): it => block(width: 100%, fill: luma(246), inset: 0.75em, radius: 2pt, breakable: true, it)
  show link: it => if type(it.dest) == str { text(fill: rgb("#1f4e8c"), it) } else { it }
  show quote.where(block: true): it => block(inset: (left: 1em), stroke: (left: 1.5pt + luma(190)), text(style: "italic", it.body))
  set figure(gap: 0.8em)
  show figure: set block(above: 1.4em, below: 1.4em)
  show figure.caption: set text(size: 0.9em)
  show figure.where(kind: table): set figure.caption(position: top)
  set footnote.entry(gap: 0.5em)
  set outline(indent: auto)
  body
}

#let names(authors) = authors.join(", ", last: " and ")
#let folio = context counter(page).display("1")

// --- article: one column, its title over the text ------------------------------

#let article(title: none, subtitle: none, authors: (), date: none, abstract: none, paper: "a4", columns: 1, font: none,
             size: 10pt, contents: false, numbered: false, lang: "en", body) = {
  show: dress.with(paper: paper, margin: (x: 2.6cm, top: 2.6cm, bottom: 2.8cm), font: font, size: size, numbered: numbered, lang: lang)
  set page(numbering: "1", columns: columns)
  set document(title: title, author: authors.map(a => if type(a) == str { a } else { "" }).filter(a => a != ""))
  let head = {
    if title != none { align(center, text(size: 1.75em, weight: "bold", hyphenate: false, title)) }
    if subtitle != none { v(-0.4em); align(center, text(size: 1.15em, subtitle)) }
    if authors.len() > 0 { v(0.3em); align(center, text(size: 1.05em, names(authors))) }
    if date != none { v(-0.2em); align(center, text(size: 0.95em, date)) }
    if abstract != none {
      v(0.9em)
      pad(x: if columns > 1 { 3em } else { 2em }, {
        align(center, text(size: 0.9em, weight: "bold", "Abstract"))
        set text(size: 0.92em)
        abstract
      })
    }
    v(1.4em)
  }
  if title != none or abstract != none {
    if columns > 1 { place(top + center, scope: "parent", float: true, clearance: 0.6em, head) } else { head }
  }
  if contents { outline(); v(1.2em) }
  body
}

// --- report: a cover, the contents, and each chapter on a new page --------------

#let report(title: none, subtitle: none, authors: (), date: none, abstract: none, paper: "a4", columns: 1, font: none,
            size: 10.5pt, contents: true, numbered: true, lang: "en", body) = {
  show: dress.with(paper: paper, margin: (x: 2.8cm, top: 3cm, bottom: 3cm), font: font, size: size, numbered: numbered, lang: lang)
  set document(title: title, author: authors.map(a => if type(a) == str { a } else { "" }).filter(a => a != ""))
  page(numbering: none, {
    v(1fr)
    line(length: 100%, stroke: 1.2pt)
    v(0.6em)
    if title != none { text(size: 2.6em, weight: "bold", hyphenate: false, title) }
    if subtitle != none { v(-0.6em); text(size: 1.4em, subtitle) }
    v(0.6em)
    line(length: 100%, stroke: 0.5pt)
    v(1.2em)
    if authors.len() > 0 { text(size: 1.15em, names(authors)); linebreak() }
    if date != none { text(size: 1.05em, date) }
    v(2fr)
    if abstract != none { block(width: 78%, { text(weight: "bold", "Summary"); parbreak(); abstract }) }
    v(1fr)
  })
  set page(numbering: "1", columns: columns,
           header: context if counter(page).get().first() > 1 and title != none {
             text(size: 0.85em, fill: luma(90), title); v(-0.75em); line(length: 100%, stroke: 0.4pt + luma(140))
           })
  counter(page).update(1)
  show heading.where(level: 1): it => { pagebreak(weak: true); v(1.5em); set text(size: 1.5em); it; v(0.6em) }
  if contents { show heading.where(level: 1): it => { set text(size: 1.2em); block(it.body) }; outline(); pagebreak(weak: true) }
  body
}

// --- paper: two columns, as a journal sets one ----------------------------------

#let paper(title: none, subtitle: none, authors: (), date: none, abstract: none, paper: "a4", columns: 2, font: none,
           size: 9.5pt, contents: false, numbered: true, lang: "en", body) = {
  show: dress.with(paper: paper, margin: (x: 1.9cm, top: 2.2cm, bottom: 2.4cm), font: font, size: size, numbered: numbered, lang: lang)
  set page(numbering: "1", columns: columns)
  set std.columns(gutter: 1.6em)
  set par(leading: 0.56em, spacing: 0.56em, first-line-indent: 1.2em)
  set document(title: title, author: authors.map(a => if type(a) == str { a } else { "" }).filter(a => a != ""))
  show heading.where(level: 1): it => { set text(size: 0.88em, weight: "regular"); block(smallcaps(it)) }
  show heading.where(level: 2): set text(size: 0.95em, style: "italic", weight: "regular")
  let head = {
    if title != none { align(center, text(size: 2em, weight: "bold", hyphenate: false, title)) }
    if subtitle != none { v(-0.3em); align(center, text(size: 1.2em, subtitle)) }
    if authors.len() > 0 { v(0.4em); align(center, text(size: 1.1em, names(authors))) }
    if date != none { v(-0.1em); align(center, date) }
    if abstract != none {
      v(0.8em)
      pad(x: 3.5em, { set par(first-line-indent: 0pt); text(weight: "bold", "Abstract. "); abstract })
    }
    v(1.6em)
  }
  if title != none or abstract != none { place(top + center, scope: "parent", float: true, clearance: 0.4em, head) }
  if contents { outline() }
  body
}

// --- letter: who it's from, who it's to, and a name under it --------------------

#let letter(title: none, subtitle: none, authors: (), date: none, abstract: none, paper: "a4", columns: 1, font: none,
            size: 11pt, contents: false, numbered: false, lang: "en", from: (), to: (), closing: [Yours sincerely,], body) = {
  show: dress.with(paper: paper, margin: (x: 2.8cm, top: 2.8cm, bottom: 3cm), font: font, size: size, numbered: false, lang: lang)
  set par(justify: false)
  show heading: set text(size: 1em)
  if from.len() > 0 { align(right, block(align(left, from.join(linebreak())))) }
  if date != none { v(0.8em); align(right, date) }
  if to.len() > 0 { v(1.4em); to.join(linebreak()) }
  v(1.8em)
  if title != none { strong(title); v(0.4em) }
  body
  v(1.4em)
  block(breakable: false, { closing; v(2.6em); names(authors) })
}
