# Writes a Markdown document as a page of HTML, so that it can go on a website
# or be read in a browser.
#
#     html(lines, title="Notes")
#
# It reads the Markdown the way the editor does, with `classify` and `spans`,
# so the page has what the editor shows: each line of text is a paragraph, and
# a footnote's number is its place among the footnotes. `block(lang, first,
# last)` gives the HTML of a code block that the editor shows as something
# else, like a sheet, or nothing to show its code. `value(code)` gives the text
# that a piece of inline code made, or nothing to show its code. `file(text)`
# gives the HTML of a line that the editor shows as something else, like the
# table of a CSV file, or nothing for a line of text. A formula goes in as
# MathML, which a browser sets itself. `columns` says which lines show side by
# side: for each group of columns, the first line, the last line and the share
# of the width of each column. ==Words== are marked, as a highlighter marks
# them, and a comment, like %%note%%, is left out.

@use "./markdown" Kind Line Span classify spans tablecells isdivider front_matter isdone MATTER TOML_MATTER MATH COMMENT callout opens_callout wikitarget widened PICTURE_ADDRESS opens_indented indented_block
@use "./blocks/math" mathml
@use "./paths" has_scheme
@use "./html_runtime" RawHtml with_html_ctx need! runtime_css runtime_js with_widened
@use Base64: base64encode

"`s` with the characters that mean something in HTML written as their names"
escape(s::AbstractString) = replace(s, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")

# A picture's path can have spaces in it, like ../images/air transport.png, brackets that pair up, like
# plan (old).png, or be between < and >
const PICTURE = Regex("!\\[([^\\]]*)\\]\\(\\s*" * PICTURE_ADDRESS * "(?:\\s+\"[^\"]*\")?\\s*\\)")
const NOTE = r"^\[\^([^\]\s]+)\]:\s*"   # the start of the line that holds a footnote's text
const LINK_END = r"^\s*\]\(\s*(?|<([^<>\n]+)>|([^\s<>()]+))(?:\s+\"[^\"]*\")?\s*\)"   # what ends a link round a picture: ](https://ci.example.com) or ](<My Plan.md>)

"""
The columns of `text` where a picture's Markdown is only text: inline code, a
formula and a comment. Each is the first column and the column after the last,
counted from `offset`.
"""
not_pictures(text::AbstractString, offset::Int=0) =
  [(s.col, s.col + length(s.text)) for s in spans(text, offset) if s.code || s.live || s.math || s.comment]

"What turns Markdown into HTML needs to know of the document: its footnotes, and what its inline code made"
struct Document
  notes::Dict{String,Int}   # the number of each footnote, by its name
  value::Function
end

"The HTML of the text `text`, which is part of a line: its bold, its links and so on"
inline(d::Document, text::AbstractString) = begin
  out = IOBuffer()
  at = 1
  # A picture isn't one of the editor's spans, so the text between the pictures is read as spans
  plain = not_pictures(text)
  for m in eachmatch(PICTURE, text)
    m.offset < at && continue
    # A picture's Markdown in inline code is code
    col = length(text, 1, prevind(text, m.offset))
    any(r -> r[1] < col + length(m.match) && col < r[2], plain) && continue
    before = SubString(text, at, prevind(text, m.offset))
    # A picture that's the text of a link, like [![build](badge.svg)](https://ci.example.com), is a link
    opens = match(r"\[\s*$", before)
    closes = match(LINK_END, SubString(text, m.offset + ncodeunits(m.match)))
    linked = opens !== nothing && closes !== nothing
    styled!(out, d, linked ? SubString(before, 1, prevind(before, opens.offset)) : before)
    picture = embed(m[2], m[1])
    print(out, linked ? "<a href=\"" * escape(href(String(closes[1]))) * "\">" * picture * "</a>" : picture)
    at = m.offset + ncodeunits(m.match) + (linked ? ncodeunits(closes.match) : 0)
  end
  styled!(out, d, SubString(text, at))
  String(take!(out))
end

const VIDEO_FILES = (".mp4", ".mov", ".m4v")
const SOUND_FILES = (".mp3", ".m4a", ".wav", ".aif", ".aiff", ".aac", ".flac", ".caf")

"""
The HTML of what a picture's Markdown names: a player for a video or a sound
file, and a picture for anything else. A browser plays only the part of the
file that a `#t=61,86` at the end of `src` names, as the editor does.
"""
embed(src, alt) = begin
  ext = lowercase(splitext(first(split(src, r"[?#]")))[2])
  # A space can't be in an address
  src = replace(src, " " => "%20")
  tag = ext in VIDEO_FILES ? "video" : ext in SOUND_FILES ? "audio" : nothing
  tag === nothing && return "<img src=\"" * escape(src) * "\" alt=\"" * escape(alt) * "\">"
  "<$tag controls preload=\"metadata\" src=\"$(escape(src))\" title=\"$(escape(alt))\"></$tag>"
end

styled!(out, d::Document, text::AbstractString) = begin
  mark = ""   # the markup that came last, which says whether a formula is between $ or $$
  for s in spans(text)
    s.markup && (mark = s.text)
    s.markup || styled!(out, d, s, mark)
  end
end

styled!(out, d::Document, s::Span, mark) = begin
  # A comment, like %%note%%, is for whoever writes the page, so the page of HTML leaves it out.
  # A CriticMarkup margin comment {>>note<<} becomes an interactive comment badge.
  if s.comment
    if mark == "{>>"
      need!(:comments)
      print(out, "<span class=\"ladder-comment\" data-ladder=\"comments\" tabindex=\"0\"><span class=\"ladder-comment-pin\">💬</span><span class=\"ladder-comment-pop\">", escape(s.text), "</span></span>")
    end
    return
  end
  # A formula between $$ is on a line of its own
  s.math && return print(out, mathml(s.text, display=mark == "\$\$"))
  if startswith(s.link, '^')
    # A footnote's number, which goes to the footnote
    name = s.link[2:end]
    n = get(d.notes, name, 0)
    print(out, "<sup><a href=\"#fn-", escape(name), "\" id=\"fnref-", escape(name), "\">", n == 0 ? escape(name) : n, "</a></sup>")
    return
  end
  body = escape(s.text)
  if s.live
    made = d.value(s.text)
    body = made isa RawHtml ? made.html : made === nothing ? "<code>" * body * "</code>" : escape(made)
  elseif s.code
    body = "<code>" * body * "</code>"
  end
  s.highlit && (body = "<mark>" * body * "</mark>")
  s.strike && (body = "<del>" * body * "</del>")
  s.italic && (body = "<em>" * body * "</em>")
  s.bold && (body = "<strong>" * body * "</strong>")
  isempty(s.link) || (body = "<a href=\"" * escape(href(s.link)) * "\">" * body * "</a>")
  print(out, body)
end

"""
Where a link goes in a page of HTML. A wiki link goes to the file of its page,
beside this page: [[Ideas#My plans]] goes to `Ideas.md#my-plans`. A name that
ends with a file's extension, like [[plan.pdf]], is the name of that file.
"""
href(link) = begin
  target = wikitarget(link)
  target === nothing && return replace(link, ' ' => "%20")   # a space can't be in an address
  name, heading = occursin('#', target) ? split(target, '#', limit=2) : (target, "")
  name = strip(name)
  file = isempty(name) || occursin(r"\.[A-Za-z][A-Za-z0-9]{0,4}$", name) ? name : name * ".md"
  slug = strip(replace(lowercase(heading), r"[^\p{L}\p{N}]+" => "-"), '-')
  replace(file, ' ' => "%20") * (isempty(slug) ? "" : "#" * slug)
end

"The number of each footnote of `lines`, by name: the footnotes that the text points to, in that order, then the rest"
footnotes(lines) = begin
  notes = Dict{String,Int}()
  add(name) = get!(notes, String(name), length(notes) + 1)
  for line in lines
    occursin("[^", line) || continue
    body = startswith(line, "[^") ? replace(line, NOTE => "") : line
    occursin("[^", body) || continue
    for m in eachmatch(r"\[\^([^\]\s]+)\]", body)
      add(m[1])
    end
  end
  for line in lines
    startswith(line, "[^") || continue
    m = match(NOTE, line)
    m === nothing || add(m[1])
  end
  notes
end

"The cells of a row of a table, as text"
cells(text) = [strip(String(collect(text)[c.lo+1:c.hi])) for c in tablecells(text)]

"Which side each column of a table puts its text on, from its line of dashes, like `:---:`"
sides(divider) = map(cells(divider)) do cell
  startswith(cell, ':') && endswith(cell, ':') ? "center" : endswith(cell, ':') ? "right" : ""
end

"The picture that the `cover` key of front matter, whose lines between its fences are `lines`, names, or nothing"
matter_cover(lines) = begin
  for l in lines
    m = match(r"^cover\s*[:=]\s*(.*?)\s*$"i, l)
    m === nothing && continue
    src = strip(m[1], ['"', '\'', ' '])
    return isempty(src) ? nothing : String(src)
  end
  nothing
end

# The page's colours have names, so that the rules for each part of a page use the same ones. Their
# values here are those of the sepia theme. `html` takes the values of another theme in `style`.
const STYLE = """
:root {
  --ld-bg: #f3ecda; --ld-ink: #3c342a; --ld-dim: #807462; --ld-faint: #b0a48c; --ld-marker: #968870;
  --ld-line: #d4cbb4; --ld-chip: #eae3ce; --ld-chip-line: #d9d0b9; --ld-block: #ece5d1; --ld-head: #eae3cf;
  --ld-stripe: #eee7d4; --ld-accent: #9c5626; --ld-surface: #f8f3e5; --ld-hover: #e4dcc6; --ld-active: #ded5bd;
  --ld-comment: #968a73; --ld-string: #54742c; --ld-number: #aa6214; --ld-keyword: #963a6c; --ld-call: #30628c;
  --ld-type: #24746e; --ld-ok: #288038; --ld-bad: #ba3428; --ld-tip: #37373a; --ld-tip-ink: #f0f0f0;
  --ld-font: Charter, "Bitstream Charter", Georgia, serif;
  --ld-sans: -apple-system, BlinkMacSystemFont, "Helvetica Neue", Helvetica, Arial, sans-serif;
  --ld-mono: "Source Code Pro", ui-monospace, "SF Mono", Menlo, Consolas, monospace;
  --ld-size: 17px; --ld-width: 780px;
}
img.cover { display: block; width: 100%; height: 16em; object-fit: cover; border-radius: 8px; margin: 0 0 1.5em; }
body { font: var(--ld-size)/1.65 var(--ld-font); color: var(--ld-ink); background: var(--ld-bg); max-width: var(--ld-width); margin: 3.4em auto 0; padding: 0 32px 6em; -webkit-text-size-adjust: 100%; }
p { margin: 0.9em 0; }
h1, h2, h3, h4, h5, h6 { line-height: 1.3; font-weight: bold; margin: 1.9em 0 0.75em; }
h1 { font-size: 2.1em; margin: 0 0 0.8em; }
h2 { font-size: 1.75em; margin-top: 1.7em; }
h3 { font-size: 1.4em; }
h4 { font-size: 1.2em; }
h5 { font-size: 1.05em; }
h6 { font-size: 1em; }
a { color: var(--ld-accent); text-decoration: none; }
a:hover { text-decoration: underline; }
mark { background: #f6e3a0; color: inherit; border-radius: 2px; padding: 0 0.1em; }
code, pre { font: 0.88em/1.5 var(--ld-mono); }
code { background: var(--ld-chip); border: 1px solid var(--ld-chip-line); border-radius: 5px; padding: 0.08em 0.38em; }
pre { background: var(--ld-block); border-radius: 8px; padding: 0.9em 1.1em; overflow-x: auto; }
pre code { background: none; border: 0; padding: 0; font-size: 1em; }
blockquote { margin: 1.3em 0; padding: 0.1em 0 0.1em 1.2em; border-left: 3px solid var(--ld-line); color: var(--ld-dim); font-style: italic; }
blockquote p { margin: 0.3em 0; }
blockquote.callout { --hue: #30628c; padding: 0.6em 1em; border-left-color: var(--hue); background: color-mix(in srgb, var(--hue) 8%, transparent); color: inherit; font-style: normal; }
blockquote.callout .callout-title { color: var(--hue); font-weight: bold; }
blockquote.tip { --hue: #54742c; }
blockquote.important { --hue: #963a6c; }
blockquote.warning { --hue: #aa6214; }
blockquote.caution { --hue: #ba3428; }
table { width: 100%; border-collapse: separate; border-spacing: 0; margin: 1.5em 0; border: 1px solid var(--ld-line); border-radius: 8px; overflow: hidden; font-size: 0.94em; }
caption { font-size: 0.85em; color: var(--ld-dim); text-align: left; padding-bottom: 0.4em; }
th, td { border: 0 solid var(--ld-line); border-width: 0 1px 1px 0; padding: 0.55em 0.9em; text-align: left; vertical-align: top; }
th:last-child, td:last-child { border-right-width: 0; }
tr:last-child > td { border-bottom-width: 0; }
thead:last-child > tr:last-child > th { border-bottom-width: 0; }
th { background: var(--ld-head); font-weight: bold; }
tbody tr:nth-child(even) > td { background: var(--ld-stripe); }
img, video { max-width: 100%; }
video { display: block; max-height: 70vh; }
.ld-block { margin: 1.5em 0; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); overflow: hidden; font: 13px/1.45 var(--ld-sans); }
.ld-block-bar { display: flex; align-items: center; gap: 8px; min-height: 38px; padding: 0 12px; background: var(--ld-block); font-weight: 600; }
.ld-block > svg, .ld-at > svg { display: block; width: 100%; height: auto; }
.ld-at { display: none; }
.ld-widen { display: flex; justify-content: center; margin: 1.5em 0; }
.ld-widen > * { flex: none; box-sizing: border-box; width: max-content; min-width: 100%; max-width: calc(100vw - 48px); margin-top: 0; margin-bottom: 0; }
.ld-widen > img, .ld-widen > video { min-width: 0; }
.diagram { margin: 1.5em 0; }
.diagram svg { display: block; max-width: 100%; height: auto; margin: 0 auto; }
hr { border: 0; border-top: 1px solid var(--ld-line); margin: 2em 0; }
ul, ol { padding-left: 1.5em; margin: 0.9em 0; }
li.todo { list-style: none; margin-left: -1.5em; }
.footnotes { font-size: 0.88em; color: var(--ld-dim); border-top: 1px solid var(--ld-line); margin-top: 3em; }
.columns { display: flex; gap: 2em; align-items: flex-start; margin: 1em 0; }
.columns > div { min-width: 0; }
.columns > div > :first-child { margin-top: 0; }
@media (max-width: 34em) { .columns { display: block; } body { padding: 0 18px; } }
@media print { body { margin: 0 auto; } .ld-widen > * { max-width: 100%; } }
"""

"""
The lines of a Markdown document as a page of HTML. `title` is what the
browser's tab says. `style` is CSS that goes after the page's own rules, like
the colours of a theme.
"""
html(lines::AbstractVector{<:AbstractString}; title="", block=(lang, first, last) -> nothing, value=code -> nothing, file=text -> nothing, columns=(), style="") = with_html_ctx() do ctx
  kinds = classify(lines)
  d = Document(footnotes(lines), value)
  out = IOBuffer()
  lists = Tuple{Int,String}[]   # the lists that are open now: how far each is indented, and ul or ol
  notes = Tuple{String,String}[]
  quoted = false
  heading = ""
  table_n = 0
  shut!(to=-1) = while !isempty(lists) && last(lists)[1] > to
    println(out, "</li></", pop!(lists)[2], ">")
  end
  unquote!() = quoted && (println(out, "</blockquote>"); quoted = false)
  # The tags that open and close each column, each with the line that it goes before, in the order of the lines
  edges = Tuple{Int,String}[]
  for group in columns, (k, (from, to, share)) in enumerate(group)
    push!(edges, (from, (k == 1 ? "<div class=\"columns\">\n" : "") * "<div style=\"flex: " * string(isinteger(share) ? Int(share) : share) * " 1 0\">"))
    push!(edges, (to + 1, "</div>" * (k == length(group) ? "\n</div>" : "")))
  end
  # Before a column starts and after it ends, the list and the quote that are open are closed
  edge!(i) = while !isempty(edges) && first(edges)[1] <= i
    shut!()
    unquote!()
    println(out, popfirst!(edges)[2])
  end
  # A block with the setting `wide`, and a part with the line %%wide%% over it, can be wider than the text, as in
  # the editor: as wide as it needs, up to the width of the window, with its middle at the middle of the text. A
  # part in a column stays in its column. A part that widens by its own rules, as a sheet does, has the class
  # ld-wide on its first tag.
  in_column(i) = any(from <= i <= to for group in columns for (from, to, _) in group)
  marked(i) = widened(lines, i) && !in_column(i)
  widen(i, made) = marked(i) && !occursin(r"^<\w+ class=\"[^\"]*\bld-wide\b", made) ?
    "<div class=\"ld-widen\">\n$made\n</div>" : made
  i, n = 1, length(lines)
  while i <= n
    edge!(i)
    text, line = lines[i], kinds[i]
    k = line.kind
    k in (Kind.bullet, Kind.ordered, Kind.todo) || (k == Kind.blank && !isempty(lists)) || shut!()
    k == Kind.blockquote || unquote!()
    if k == Kind.fence && line.level == 0
      # A code block, as far as the line that closes it
      t = something(findnext(j -> kinds[j].kind == Kind.fence && kinds[j].level == 1, i+1:n, 1), n - i + 1) + i
      t = min(t, n)
      # Front matter says things about the page, and a comment is for whoever writes it. Neither is part of the page.
      # A cover that the front matter names is a picture at the top of the page.
      cover = line.lang in (MATTER, TOML_MATTER) ? matter_cover(lines[i+1:t-1]) : nothing
      cover === nothing || println(out, "<img class=\"cover\" src=\"", escape(replace(cover, " " => "%20")), "\" alt=\"\">")
      if !(line.lang in (MATTER, TOML_MATTER, COMMENT))
        tex = line.lang == MATH && kinds[t].kind == Kind.fence ? join(lines[i+1:t-1], "\n") : ""
        made = isempty(strip(tex)) ? with_widened(() -> block(line.lang, i, t), marked(i)) : mathml(tex, display=true)
        if made === nothing
          lang = isempty(line.lang) ? "" : " class=\"language-$(escape(line.lang))\""
          println(out, "<pre><code", lang, ">", escape(join(lines[i+1:(kinds[t].kind == Kind.fence ? t - 1 : t)], "\n")), "</code></pre>")
        else
          println(out, widen(i, made))
        end
      end
      i = t + 1
      continue
    elseif opens_indented(line)
      code, t = indented_block(lines, kinds, i)
      println(out, "<pre><code>", escape(rstrip(code)), "</code></pre>")
      i = t + 1
      continue
    elseif k == Kind.heading
      heading = strip(chop(text, head=line.prefix, tail=0))
      println(out, "<h", line.level, ">", inline(d, chop(text, head=line.prefix, tail=0)), "</h", line.level, ">")
    elseif k == Kind.rule
      println(out, "<hr>")
    elseif k in (Kind.bullet, Kind.ordered, Kind.todo)
      tag = k == Kind.ordered ? "ol" : "ul"
      shut!(line.level)
      if !isempty(lists) && last(lists)[1] == line.level && last(lists)[2] == tag
        println(out, "</li>")
      else
        # A list of another kind at the same indent ends the one before it
        isempty(lists) || last(lists)[1] < line.level || shut!(line.level - 1)
        println(out, "<", tag, ">")
        push!(lists, (line.level, tag))
      end
      raw_body = chop(text, head=line.prefix, tail=0)
      body = inline(d, raw_body)
      if k == Kind.todo
        need!(:todo)
        done = isdone(text)
        print(out, "<li class=\"todo", done ? " done" : "", "\" data-mark-key=\"", escape(strip(raw_body)), "\"><input type=\"checkbox\" data-ladder-todo=\"", escape(strip(raw_body)), "\"", done ? " checked" : "", "> ", body)
      else
        print(out, "<li>", body)
      end
    elseif k == Kind.blockquote
      # A callout is a quote with a class for its kind. Its first line is its title, or its kind's name when it has none.
      kind = callout(line)
      quoted || (println(out, isempty(kind) ? "<blockquote>" : "<blockquote class=\"callout $kind\">"); quoted = true)
      body = inline(d, chop(text, head=line.prefix, tail=0))
      opens_callout(line) ? println(out, "<p class=\"callout-title\">", isempty(strip(body)) ? uppercasefirst(kind) : body, "</p>") :
                            println(out, "<p>", body, "</p>")
    elseif k == Kind.table
      j = i
      while j < n && kinds[j+1].kind == Kind.table; j += 1 end
      if j > i && isdivider(lines[i+1])
        table_n += 1
        side = sides(lines[i+1])
        tname = isempty(heading) ? "table-$table_n" : heading
        row(tag, text, mark=false) = begin
          cs = cells(text)
          mk = mark && !isempty(cs) ? " data-mark-key=\"$(escape(cs[1]))\"" : ""
          "<tr$mk>" * join(["<$tag$(c <= length(side) && !isempty(side[c]) ? " style=\"text-align: $(side[c])\"" : "")>$(inline(d, cell))</$tag>"
                            for (c, cell) in enumerate(cs)]) * "</tr>"
        end
        println(out, widen(i, "<table data-ladder-table=\"$(escape(tname))\">\n<thead>" * row("th", lines[i]) * "</thead>\n<tbody>\n" *
                              join(row("td", lines[r], true) * "\n" for r in i+2:j) * "</tbody>\n</table>"))
      else
        foreach(r -> println(out, "<p>", inline(d, lines[r]), "</p>"), i:j)
      end
      i = j + 1
      continue
    elseif k == Kind.paragraph
      m = match(NOTE, text)
      made = m === nothing ? with_widened(() -> file(text), marked(i)) : nothing   # a line that holds only a file can show as something else
      made === nothing || (println(out, widen(i, made)); i += 1; continue)
      body = m === nothing ? inline(d, text) : ""
      # A line that holds only a picture can be wide too
      m === nothing && occursin(r"^\s*<img\b[^>]*>\s*$", body) && (println(out, widen(i, "<p>$body</p>")); i += 1; continue)
      # A line that holds only a comment makes no paragraph
      m === nothing && isempty(strip(body)) && (i += 1; continue)
      m === nothing ? println(out, "<p>", body, "</p>") :
                      push!(notes, (String(m[1]), inline(d, chop(text, head=length(m.match), tail=0))))
    end
    i += 1
  end
  edge!(n + 1)
  shut!()
  unquote!()
  if !isempty(notes)
    need!(:notes)
    # The footnotes go at the foot of the page, in the order of their numbers
    println(out, "<section class=\"footnotes\">\n<ol>")
    for (name, body) in sort(notes, by=note -> get(d.notes, note[1], 0))
      println(out, "<li id=\"fn-", escape(name), "\" value=\"", get(d.notes, name, 0), "\">", body, " <a href=\"#fnref-", escape(name), "\">↩</a></li>")
    end
    println(out, "</ol>\n</section>")
  end
  extra_css = runtime_css(ctx.needs) * join(ctx.css, "\n")
  extra_js = runtime_js(ctx.needs)
  script_tag = isempty(extra_js) ? "" : "<script>\n" * extra_js * "</script>\n"
  """
  <!DOCTYPE html>
  <html>
  <head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$(escape(title))</title>
  <style>
  $(STYLE)$(style)$(extra_css)</style>
  </head>
  <body>
  $(String(take!(out)))$(script_tag)</body>
  </html>
  """
end

"The kind of picture that a file is, by its name, for a `data:` address"
const PICTURE_KINDS = Dict(".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg", ".gif" => "image/gif",
                           ".webp" => "image/webp", ".svg" => "image/svg+xml", ".avif" => "image/avif")

"The path that a picture's address in a page names: each %20 and the like as its character, with no ?query or #part"
picture_path(src::AbstractString) = begin
  src = replace(first(split(src, r"[?#]")), "&amp;" => "&", "&lt;" => "<", "&gt;" => ">", "&#39;" => "'")
  b, out, i = codeunits(src), UInt8[], 1
  while i <= length(b)
    n = b[i] == UInt8('%') && i + 2 <= length(b) ? tryparse(UInt8, String(b[i+1:i+2]); base=16) : nothing
    n === nothing ? push!(out, b[i]) : push!(out, n)
    i += n === nothing ? 1 : 3
  end
  String(out)
end

"""
The page of HTML `html` with each picture that a file on the Mac gives, named
from the folder `dir`, in the page itself as a `data:` address. A page saved
in another folder, or read in someone else's browser, has none of the Mac's
files. A picture from the web stays as it is, and so does a picture with more
than `most` bytes.
"""
inline_pictures(html::AbstractString, dir::AbstractString; most=typemax(Int)) =
  replace(html, r"(<img\b[^>]*?\bsrc=\")([^\"]+)(\")"i => s -> begin
    m = match(r"(<img\b[^>]*?\bsrc=\")([^\"]+)(\")"i, s)
    # An address with a scheme, like https: or data:, isn't a file of the Mac
    has_scheme(m[2]) && return s
    path = abspath(dir, expanduser(picture_path(m[2])))
    kind = get(PICTURE_KINDS, lowercase(splitext(path)[2]), "")
    (isempty(kind) || !isfile(path) || filesize(path) > most) && return s
    m[1] * "data:" * kind * ";base64," * base64encode(read(path)) * m[3]
  end)

export html, footnotes, NOTE, inline_pictures, not_pictures
