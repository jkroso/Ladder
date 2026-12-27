# The text of a Ladder page, as Typst markup.
#
# `markup(M, lines)` reads the lines of a page of Markdown, and writes the
# Typst code that sets the same text: headings, paragraphs, lists, to-do
# items, quotes, callouts, tables, code, maths, pictures and footnotes. `M` is
# the module that reads Markdown: Ladder itself, or its markdown.jl.
#
# Some parts of a page aren't text: a chart, a diagram, a sheet. Whoever calls
# `markup` says what goes in the place of each, by the line that the part
# starts on:
#
#   - `Drawn(last, path)`: a picture of the part, in the file at `path`
#   - `Code(last)`: the lines between the first and the last are Typst code, and go in as they are
#   - `Gone(last)`: nothing
#
# A line right under a table, a picture or a drawn part that starts with
# `Figure:` or `Table:` is its caption, and gives it a number. A name at the
# end of that line, like ^costs, is the part's name: [[#^costs]] in the text
# reads "Figure 2", or whichever number the part has.
#
# Maths is TeX in a Ladder page. The Typst package mitex sets it: see `MATHS`.

"The line that loads the package which sets TeX maths. `typst` fetches the package the first time."
const MATHS = "#import \"@preview/mitex:0.2.7\": mi, mitex"

"A picture of a part of the page takes its place: the part ends at line `last`, and the picture is in the file at `path`, as Typst reads paths"
struct Drawn
  last::Int
  path::String
end

"The part that ends at line `last` holds Typst code between its first line and its last"
struct Code
  last::Int
end

"The part that ends at line `last` isn't in the publication"
struct Gone
  last::Int
end

"`s` as Typst code writes a string"
quoted(s::AbstractString) = "\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n", "\r" => "\\r", "\t" => "\\t") * "\""

const MARKS = Set("\\#\$*_`<>@[]~")

"`s` as Typst markup that reads as the same characters: a `\\` goes before each character that would mean something"
plain_text(s::AbstractString) = begin
  out = IOBuffer()
  before = ' '
  for c in s
    # // starts a comment, /* opens one, and -? is a hyphen that may not show
    hides = c in MARKS || (c in ('/', '*') && before == '/') || (c == '?' && before == '-')
    hides && print(out, '\\')
    print(out, c)
    before = c
  end
  String(take!(out))
end

"`text`, a line of Typst markup, with a `\\` in it when its first characters would make it a heading, a list item or a term"
guard(text::AbstractString) = begin
  m = match(r"^(\s*)([-+=/])(.*)$"s, text)
  m === nothing || return m[1] * "\\" * m[2] * m[3]
  m = match(r"^(\s*\d+)\.(.*)$"s, text)
  m === nothing ? String(text) : m[1] * "\\." * m[2]
end

const NOTE = r"^\[\^([^\]\s]+)\]:\s*"                       # the start of the line that holds a footnote's text
const CAPTION = r"^(Figure|Table):\s+(.*?)\s*$"i             # a line that's the caption of the part over it
# A picture's address can be between < and >, or have spaces and brackets that pair up, as markdown.jl reads one
const PICTURE = r"^\s*!\[([^\]]*)\]\(\s*(?|<([^>\n]+)>|((?:[^()\s\"<]|\([^()\"\n]*\))(?:(?:[^()\"\n]|\([^()\"\n]*\))*(?:[^()\s\"]|\([^()\"\n]*\)))?))(?:\s+\"[^\"]*\")?\s*\)\s*$"
const CITE = r"\[@([\p{L}\p{N}][\p{L}\p{N}_:.-]*)\]"         # [@key] names a work in the bibliography

"What the reading of a page keeps: its footnotes, the names of its numbered parts, and what was asked for"
mutable struct Reading
  M::Module
  notes::Dict{String,String}   # the words of each footnote, by its name
  used::Set{String}            # the footnotes that the text has shown so far
  names::Set{String}           # the names of the parts that have a caption
  value::Any                   # value(code): the words that a sum in a line of text made, or nothing
  cites::Bool                  # [@key] is a citation
  maths::Bool                  # the text has maths in it
end

"`s` as Typst markup, with each `[@key]` in it as a citation of the work `key`"
cited(s::AbstractString) = begin
  out = IOBuffer()
  at = 1
  for m in eachmatch(CITE, s)
    print(out, plain_text(SubString(s, at, prevind(s, m.offset))), "#cite(<", m[1], ">);")
    at = m.offset + ncodeunits(m.match)
  end
  print(out, plain_text(SubString(s, at)))
  String(take!(out))
end

"The line after line `i` that closes the code block which line `i` opens, or one past the last line when nothing closes it"
closing(K, kinds, i::Int) = something(findnext(l -> l.kind == K.fence, kinds, i + 1), length(kinds) + 1)

"The Typst markup of `text`, which is a line of a page or a part of one: its bold, its links, its sums and so on"
inline(r::Reading, text::AbstractString) = begin
  M = r.M
  out = IOBuffer()
  mark = ""   # the markup that came last, which says whether a formula is between $ or $$
  for s in M.spans(text)
    if s.markup
      mark = s.text
      continue
    end
    s.comment && continue
    if s.math
      r.maths = true
      print(out, mark == "\$\$" ? "#mitex(" : "#mi(", quoted(s.text), ");")
      continue
    end
    if startswith(s.link, '^')
      # [^name] points to a footnote. The first one holds the footnote's words, and the others point to the first.
      name = s.link[2:end]
      label = "note-" * replace(name, r"[^\p{L}\p{N}_-]" => "-")
      if !haskey(r.notes, name)
        print(out, "#super[", plain_text(name), "];")
      elseif name in r.used
        print(out, "#footnote(<", label, ">);")
      else
        push!(r.used, name)
        print(out, "#footnote[", inline(r, r.notes[name]), "]<", label, ">")
      end
      continue
    end
    target = M.wikitarget(s.link)
    if target !== nothing && startswith(target, "#^") && target[3:end] in r.names
      # A link to a part with a caption reads as the part's number
      print(out, "#ref(<", target[3:end], ">);")
      continue
    end
    body = if s.live
      made = r.value(s.text)
      made === nothing ? "#raw(" * quoted(s.text) * ");" : plain_text(String(made))
    elseif s.code
      "#raw(" * quoted(s.text) * ");"
    elseif r.cites && isempty(s.link)
      cited(s.text)
    else
      plain_text(s.text)
    end
    s.highlit && (body = "#highlight[" * body * "];")
    s.strike && (body = "#strike[" * body * "];")
    s.italic && (body = "#emph[" * body * "];")
    s.bold && (body = "#strong[" * body * "];")
    target === nothing && occursin(r"^(https?://|mailto:)", s.link) && (body = "#link(" * quoted(s.link) * ")[" * body * "];")
    print(out, body)
  end
  String(take!(out))
end

"The Typst markup of `text`, read by itself: a title, or another line that isn't in the page's text"
inline(M::Module, text::AbstractString) = inline(Reading(M, Dict{String,String}(), Set{String}(), Set{String}(), code -> nothing, false, false), text)

"The words of the cells of one row of a table"
cells(M, text) = (chars = collect(text); String[strip(String(chars[c.lo+1:c.hi])) for c in M.tablecells(text)])

"Which side of its column each cell of a table is at, from the table's line of dashes"
sides(M, divider) = map(cells(M, divider)) do cell
  startswith(cell, ':') && endswith(cell, ':') ? "center" : endswith(cell, ':') ? "right" : "left"
end

"The caption on line `i` of `lines`, as `(kind, words, name)`, or nothing when the line isn't one"
caption(M, lines, i::Int) = begin
  i > length(lines) && return nothing
  m = match(CAPTION, lines[i])
  m === nothing && return nothing
  words = String(m[2])
  name = M.block_id(words)
  name === nothing || (words = String(rstrip(replace(words, r"\s*\^[\p{L}\p{N}_-]+\s*$" => ""))))
  (lowercase(m[1]) == "table" ? :table : :figure, words, name)
end

"`body`, which is Typst code for a table or a picture, as a part of the text: with its `caption`, a figure with a number"
framed(r::Reading, body::AbstractString, said) = begin
  said === nothing && return "#align(center, " * body * ")"
  kind, words, name = said
  "#figure(" * body * ", kind: " * (kind == :table ? "table" : "image") * ", caption: [" * inline(r, words) * "])" *
    (name === nothing ? "" : " <" * name * ">")
end

"""
The Typst markup of the page whose lines are `lines`, as `(code, from, title, maths)`.

`code` is the markup. `from` says which line of the page each line of the
markup came from. `title` is the markup of the page's title, when its first
heading is its only top heading: that heading isn't in `code` then, and each
other heading is one level up. `maths` is true when the markup needs `MATHS`.

`parts` says what takes the place of each part that isn't text, by its first
line. `value(code)` gives the words that a sum in a line of text made.
`picture(src)` gives the path, as Typst reads paths, of the picture that a
line like `![A plan](plan.png)` names, or nothing when Typst can't show it.
`cites` makes `[@key]` a citation.
"""
markup(M::Module, lines::AbstractVector{<:AbstractString}; kinds=M.classify(lines), parts=Dict{Int,Any}(), value=code -> nothing,
       picture=src -> nothing, cites::Bool=false, titled::Bool=true) = begin
  K = M.Kind
  n = length(lines)
  r = Reading(M, Dict{String,String}(), Set{String}(), Set{String}(), value, cites, false)
  out, from = String[], Int[]
  put(i, text) = for line in split(text, '\n')
    push!(out, String(line)); push!(from, i)
  end
  within = falses(n)   # the lines of code blocks, where nothing is a footnote or a caption
  i = 1
  while i <= n
    if kinds[i].kind == K.fence
      j = min(closing(K, kinds, i), n)
      within[i:j] .= true
      i = j + 1
    elseif M.indented_code(kinds[i])
      within[i] = true
      i += 1
    else
      i += 1
    end
  end
  for i in 1:n
    within[i] && continue
    m = match(NOTE, lines[i])
    m === nothing || (r.notes[String(m[1])] = String(chop(lines[i], head=length(m.match), tail=0)))
    said = caption(M, lines, i)
    said === nothing || said[3] === nothing || push!(r.names, said[3])
  end
  # The page's first heading is its title when it's the only one of the top level
  tops = [i for i in 1:n if kinds[i].kind == K.heading && kinds[i].level == 1]
  first_heading = findfirst(l -> l.kind == K.heading, kinds)
  title_line = titled && length(tops) == 1 && first_heading == tops[1] ? tops[1] : 0
  title = title_line == 0 ? nothing : inline(r, chop(lines[title_line], head=kinds[title_line].prefix, tail=0))
  up = title_line == 0 ? 0 : 1
  # A part's caption is the line right under it. It's taken with the part.
  taken(i) = (said = caption(M, lines, i); said === nothing ? (nothing, i) : (said, i + 1))
  depth = 0   # how deep the last item of a list was
  i = 1
  while i <= n
    line, text = kinds[i], lines[i]
    part = get(parts, i, nothing)
    if part !== nothing
      if part isa Drawn
        said, next = taken(part.last + 1)
        put(i, framed(r, "drawn(" * quoted(part.path) * ")", said))
        i = next
      elseif part isa Code
        foreach(k -> put(k, lines[k]), i + 1:part.last - 1)
        i = part.last + 1
      else
        i = part.last + 1
      end
      continue
    end
    kind = line.kind
    if kind == K.fence
      j = closing(K, kinds, i)
      body = join(@view(lines[i + 1:min(j - 1, n)]), "\n")
      lang = line.lang
      if lang == M.MATH
        r.maths = true
        isempty(strip(body)) || put(i, "#mitex(" * quoted(body) * ")")
      elseif lang in (M.MATTER, M.TOML_MATTER, M.COMMENT)
        # Front matter and comments are for whoever writes the page
      else
        put(i, "#raw(block: true, " * (isempty(lang) ? "" : "lang: " * quoted(lang) * ", ") * quoted(body) * ")")
      end
      i = j + 1
    elseif M.opens_indented(line)
      code, j = M.indented_block(lines, kinds, i)
      put(i, "#raw(block: true, " * quoted(rstrip(code)) * ")")
      i = j + 1
    elseif kind == K.heading
      i == title_line || put(i, "="^max(1, line.level - up) * " " * inline(r, replace(chop(text, head=line.prefix, tail=0), r"\s*\^[\p{L}\p{N}_-]+\s*$" => "")))
      i += 1
    elseif kind in (K.bullet, K.ordered, K.todo)
      depth = min(line.level ÷ 2, depth + 1)
      body = inline(r, chop(text, head=line.prefix, tail=0))
      if kind == K.todo
        put(i, "#todo(" * (M.isdone(text) ? "true" : "false") * ", depth: $depth)[" * body * "]")
      else
        # An item of a numbered list keeps the number that the page gives it
        number = kind == K.ordered ? match(r"^\s*(\d+)", text) : nothing
        put(i, "  "^depth * (kind == K.bullet ? "- " : number === nothing ? "+ " : number[1] * ". ") * body)
      end
      # The lines of text right under an item are more of the item
      i += 1
      while i <= n && kinds[i].kind == K.paragraph && kind != K.todo && !haskey(parts, i)
        put(i, "  "^(depth + 1) * guard(inline(r, strip(lines[i]))))
        i += 1
      end
      (i > n || !(kinds[i].kind in (K.bullet, K.ordered, K.todo))) && (depth = 0)
    elseif kind == K.blockquote
      j = i
      while j < n && kinds[j + 1].kind == K.blockquote && !M.opens_callout(kinds[j + 1])
        j += 1
      end
      note = M.callout(line)
      inner(k) = (s = inline(r, chop(lines[k], head=kinds[k].prefix, tail=0)); isempty(strip(s)) ? "" : guard(s))
      if M.opens_callout(line)
        words = strip(chop(text, head=line.prefix, tail=0))
        put(i, "#callout(" * quoted(lowercase(note)) * ", [" * (isempty(words) ? uppercasefirst(lowercase(note)) : inline(r, words)) * "])[")
        foreach(k -> put(k, inner(k)), i + 1:j)
      else
        put(i, "#quote(block: true)[")
        foreach(k -> put(k, inner(k)), i:j)
      end
      put(j, "]")
      i = j + 1
    elseif kind == K.table
      j = i
      while j < n && kinds[j + 1].kind == K.table
        j += 1
      end
      headed = j > i && M.isdivider(lines[i + 1])
      head = headed ? cells(M, text) : String[]
      rows = [cells(M, lines[k]) for k in (headed ? i + 2 : i):j if !M.isdivider(lines[k])]
      wide = max(length(head), maximum(length, rows, init=0))
      side = headed ? sides(M, lines[i + 1]) : String[]
      said, next = taken(j + 1)
      row(cs) = join(("[" * inline(r, get(cs, c, "")) * "]" for c in 1:wide), ", ")
      body = "ruled(columns: $wide, align: (" * join((get(side, c, "left") for c in 1:wide), ", ") * ",), head: (" * (headed ? row(head) * "," : "") * "),\n" *
             join(("  " * row(cs) * "," for cs in rows), "\n") * (isempty(rows) ? "" : "\n") * ")"
      wide == 0 || put(i, framed(r, body, said))
      i = next
    elseif kind == K.rule
      put(i, "#align(center, line(length: 30%, stroke: 0.4pt))")
      i += 1
    elseif kind == K.blank
      put(i, "")
      i += 1
    else
      m = match(PICTURE, text)
      if occursin(NOTE, text) || M.only_id(text)
        # A footnote's words go where the text points to it, and a part's name doesn't show
      elseif m !== nothing
        path = picture(String(m[2]))
        said, next = taken(i + 1)
        # Without a caption line, the words between [ and ] are the caption
        said === nothing && !isempty(strip(m[1])) && path !== nothing && (said = (:figure, String(strip(m[1])), nothing))
        put(i, path === nothing ? guard(plain_text(String(m[1]))) : framed(r, "image(" * quoted(path) * ")", said))
        i = next
        continue
      else
        body = inline(r, strip(text))
        isempty(strip(body)) || put(i, guard(body))
      end
      i += 1
    end
  end
  (code=join(out, "\n"), from=from, title=title, maths=r.maths)
end

export MATHS, Drawn, Code, Gone, quoted, plain_text, guard, inline, markup, caption, CAPTION, PICTURE, NOTE
