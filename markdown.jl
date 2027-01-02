# Reads Markdown one line at a time, the way a live-preview editor needs it.
# `classify` says what each line of a document is: a heading, a list item, a
# line of a code block and so on. `spans` splits the text of a line into runs
# of bold, italic, code and link text, and the markup characters around them.
# Columns count characters from 0, so column 0 is before the first character.
#
# An address between < and >, like <https://julialang.org> or <me@example.com>,
# is a link whose text is the address, as CommonMark writes one. The < and >
# are markup. An email address links to `mailto:` it.
#
# Maths is written as TeX between dollar signs: $x^2$ in a line of text, and
# on lines of its own between a line of $$ and another. Those lines are read
# as a code block in the language `math`, and so is a ```math code block.
#
# Words after the language on the line that opens a code block are settings. The
# block on the lines under ```sheet wide is a sheet that can be wider than the
# page's text. A table and a picture have no such line, so a line %%wide%%
# just above one says the same: see `widened`.
#
# Lines that start with four spaces, or a tab, are a block of code too, as
# CommonMark has it. No line opens or closes such a block, and it has no
# language. It can't come straight under a line of text, which goes on in it. In
# an item of a list, code starts four spaces further in than the item's text,
# and a line that's less far in is more of the item. See `indented_code`.
#
# A callout is a quote whose first line names a kind of note, as GitHub writes
# one: `> [!NOTE]`, with the lines of the note under it, each after a `>`. The
# kinds are note, tip, important, warning and caution, in any case. Words after
# the `]` are the callout's title. Without them, its title is its kind's name.
#
# Two more marks come from Obsidian. ==Words== between two = have a
# highlighter's colour behind them. %%A note%% between two % is a comment: rich
# text hides it, and the line shows it while its markup shows. A comment can
# be on lines of its own: a line that starts with %%, the lines under it, and a
# line that ends with %%. Those lines are read as a code block in the language
# %%, so nothing in them is part of the text. Neither mark counts in code.
#
# A wiki link names a page and not its file, as Obsidian writes one: [[Ideas]]
# links to the page Ideas.md. [[Ideas|my ideas]] shows the words "my ideas",
# and [[Ideas#Plans]] goes to the heading Plans of that page. [[#Plans]] goes to
# a heading of the page that it's in. In a table, write the | as \|. The link
# of each span of its text is the name between the brackets, in brackets: see
# `wikilink`. The editor finds the page, wherever it is: see `wiki_path` in wiki_links.jl.

@use "github.com/jkroso/Prospects.jl" ["Enum" @Enum]

@Enum Kind blank paragraph heading bullet ordered blockquote fence code rule table todo

"What one line of a document is"
struct Line
  kind::Kind
  level::Int   # a heading's level, how many spaces indent the line, or 1 on the line that closes a code block or opens a callout. For code that's indented, see `INDENTED`.
  prefix::Int  # how many characters of indent and markup start the line
  lang::String # the language of the code block that a line of code is in, or the kind of callout that a line of a quote is in
end

Line(kind::Kind, level::Int, prefix::Int) = Line(kind, level, prefix, "")

const HEADING = r"^(#{1,6})\s+"
const BULLET  = r"^(\s*)[-*+]\s+"
const TODO    = r"^(\s*)[-*+]\s+\[([ xX])\]\s+"   # a list item with a box: - [ ] to do, or - [x] done
const ORDERED = r"^(\s*)\d+[.)]\s+"
const QUOTE   = r"^\s*>\s?"
const CALLOUTS = ("note", "tip", "important", "warning", "caution")   # the kinds of callout
const CALLOUT = Regex("^\\s*>\\s?\\[!(" * join(CALLOUTS, '|') * ")\\][ \\t]*", "i")   # what starts the first line of one
const FENCE   = r"^\s*(`{3,}|~{3,})\s*([^\s`]*)"
const RULE    = r"^\s*([-*_])(\s*\1){2,}\s*$"
const DIVIDER = r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"

const LANG_INTERN = Dict{String,String}()
intern_lang(s::AbstractString) = begin
  isempty(s) && return ""
  length(s) > 64 && return String(s)
  hit = get(LANG_INTERN, s, nothing)
  hit !== nothing && return hit
  str = String(s)
  length(LANG_INTERN) < 512 && (LANG_INTERN[str] = str)
  str
end

"What `text` is. `lang` is the language of the code block it's inside, or nothing outside one."
Line(text::AbstractString, lang::Union{Nothing,AbstractString}=nothing) = begin
  # Fast leading-character dispatch avoids running 7 PCRE regexes on ordinary prose lines
  i = findfirst(!isspace, text)
  if i === nothing
    return lang === nothing ? Line(Kind.blank, 0, 0) : Line(Kind.code, 0, 0, lang)
  end
  c = text[i]
  if c == '`' || c == '~'
    m = match(FENCE, text)
    m === nothing || return Line(Kind.fence, 0, 0, intern_lang(m[2]))
  end
  lang === nothing || return Line(Kind.code, 0, 0, lang)
  if c == '#' && i == 1
    m = match(HEADING, text)
    m === nothing || return Line(Kind.heading, length(m[1]), length(m.match))
  elseif c == '-' || c == '*' || c == '_' || c == '+'
    (c != '+' && occursin(RULE, text)) && return Line(Kind.rule, 0, 0)
    if c != '_'
      m = match(TODO, text)
      m === nothing || return Line(Kind.todo, length(m[1]), length(m.match))
      m = match(BULLET, text)
      m === nothing || return Line(Kind.bullet, length(m[1]), length(m.match))
    end
  elseif '0' <= c <= '9'
    m = match(ORDERED, text)
    m === nothing || return Line(Kind.ordered, length(m[1]), length(m.match))
  elseif c == '>'
    m = match(QUOTE, text)
    m === nothing || return Line(Kind.blockquote, 0, length(m.match))
  elseif c == '|'
    return Line(Kind.table, 0, 0)
  end
  indent = i == 1 ? 0 : length(text, 1, prevind(text, i))
  Line(Kind.paragraph, indent, indent)
end

"The kind of callout that `line` is a line of, like \"note\", or \"\" for any other line"
callout(line::Line) = line.kind == Kind.blockquote ? line.lang : ""

"True when `line` is the first line of a callout: the line that names its kind"
opens_callout(line::Line) = line.kind == Kind.blockquote && line.level == 1

"True when `text` is a to-do item that's done: its box has an x in it"
isdone(text::AbstractString) = (m = match(TODO, text); m !== nothing && m[2] != " ")

const MATH = "math"                      # the language of the lines of a formula that's on lines of its own
const DOLLARS = r"^\s*\$\$\s*$"          # a line that opens or closes one

const MATTER = "front matter"            # the language of the lines of a document's YAML front matter
const TOML_MATTER = "toml front matter"  # and of its TOML front matter, between lines of +++
const KEY = r"^\w[\w .-]*:(\s|$)"
const TOML_KEY = r"^\s*[\w\"'.-]+\s*="   # like `title = "Notes"`, or `site.title = ` with a dot

"True when `text` is the line that closes a document's front matter"
closes(text::AbstractString) = rstrip(text) in ("---", "...")

"True when `text` can be a line of front matter: a key, a list item, a comment, a line that's indented or an empty line"
isyaml(text::AbstractString) =
  isempty(strip(text)) || startswith(text, ' ') || startswith(text, '#') || occursin(r"^-(\s|$)", text) || occursin(KEY, text)

"""
The line that closes a document's front matter, or 0 when it has none. Front
matter is at the very top of a file, and says things about the document. It
isn't part of its text. There are two kinds:

- lines of YAML between a line of --- and another, like `title: Notes`
- lines of TOML between a line of +++ and another, like `title = "Notes"`

One of the lines between has to be a key. Each line of YAML has to be one that
YAML can have, so a page that starts with a divider and a paragraph stays as it is.
"""
front_matter(lines) = begin
  length(lines) >= 2 || return 0
  fence = rstrip(lines[1])
  fence == "+++" && return toml_matter(lines)
  fence == "---" || return 0
  keys = 0
  for i in 2:length(lines)
    closes(lines[i]) && return keys > 0 || i == 2 ? i : 0
    isyaml(lines[i]) || return 0
    keys += occursin(KEY, lines[i])
  end
  0
end

"`s` without the quotes round it that YAML and TOML can have"
unquote(s::AbstractString) = (t = strip(s); length(t) >= 2 && t[1] == t[end] && t[1] in ('"', '\'') ? String(t[2:end-1]) : String(t))

"""
What the front matter of `lines` sets each of its keys to, by the key in small
letters, with no quotes round a value: `title: Notes` in YAML, or
`title = "Notes"` in TOML. A line that sets no key, like an item of a list,
says nothing. Lines with no front matter say nothing.

    matter_keys(["---", "title: Notes", "---", "Hello"])   # Dict("title" => "Notes")
"""
matter_keys(lines) = begin
  said = Dict{String,String}()
  stop = front_matter(lines)
  stop == 0 && return said
  pattern = rstrip(lines[1]) == "+++" ? r"^\s*([\w.-]+)\s*=\s*(.*?)\s*$" : r"^(\w[\w .-]*):\s*(.*?)\s*$"
  for line in @view lines[2:stop-1]
    m = match(pattern, line)
    m === nothing || (said[lowercase(strip(m[1]))] = unquote(m[2]))
  end
  said
end

"`lines` after their front matter, or all of them when they have none"
after_matter(lines) = @view lines[front_matter(lines)+1:end]

"The line of +++ that closes TOML front matter, or 0. A line of TOML can be anything, like the `]` that ends a list."
toml_matter(lines) = begin
  keys = 0
  for i in 2:length(lines)
    rstrip(lines[i]) == "+++" && return keys > 0 || i == 2 ? i : 0
    keys += occursin(TOML_KEY, lines[i])
  end
  0
end

const COMMENT = "%%"   # the language of the lines of a comment that's on lines of its own

"True when `text` can open a comment of several lines: it starts with %%, and no other %% closes it on the same line"
opens_comment(text::AbstractString) = occursin("%%", text) && (s = strip(text); startswith(s, "%%") && !occursin("%%", chop(s, head=2, tail=0)))

"True when `text` can close a comment of several lines: it ends with %%"
closes_comment(text::AbstractString) = endswith(rstrip(text), "%%")

"The language of the lines of a document's front matter: `MATTER` for YAML or `TOML_MATTER` for TOML"
matter_lang(lines) = rstrip(lines[1]) == "+++" ? TOML_MATTER : MATTER

# --- code that's indented ------------------------------------------------------------------

# The level of a line of code that's indented is `INDENTED`, with `FIRST` added on the first line of its block and
# `LAST` on the last. The level of a line of code between two ``` lines is 0.
const INDENTED, FIRST, LAST = 1, 2, 4

"True when `line` is a line of code because it's indented, and not because it's between two ``` lines. Its `prefix` is that indent."
indented_code(line::Line) = line.kind == Kind.code && line.level > 0

"True when `line` is the first line of a block of code that's indented"
opens_indented(line::Line) = indented_code(line) && line.level & FIRST != 0

"True when `line` is the last line of a block of code that's indented"
closes_indented(line::Line) = indented_code(line) && line.level & LAST != 0

"""
The code in the block that starts on line `i`, where `opens_indented` is true,
without the indent that makes it code, and the last line of the block.
"""
indented_block(lines, kinds, i::Int) = begin
  t = something(findnext(closes_indented, kinds, i), length(lines))
  (join((chop(lines[j], head=kinds[j].prefix, tail=0) for j in i:t), "\n"), t)
end

"How many columns of space `text` starts with. A tab goes on to the next multiple of four."
inset(text::AbstractString) = begin
  col = 0
  for c in text
    c == ' ' ? (col += 1) : c == '\t' ? (col += 4 - col % 4) : break
  end
  col
end

"How many characters of `text` make up the first `width` columns, when they're all space, or 0 when they aren't"
code_indent(text::AbstractString, width::Int=4) = begin
  col = n = 0
  for c in text
    col >= width && break
    c == ' ' ? (col += 1) : c == '\t' ? (col += 4 - col % 4) : return 0
    n += 1
  end
  col >= width ? n : 0
end

const LISTED = (Kind.bullet, Kind.ordered, Kind.todo)
const FOOTNOTE = r"^\[\^[^\]\s]+\]:"             # what starts a line that holds a footnote's text
const ITEM = r"^(\s*)([-*+]|\d+[.)])([ \t]+)"   # what starts an item of a list

isblank(text::AbstractString) = all(isspace, text)

"True when a line of text under `line` goes on in the same paragraph, so it can't start a block of code"
goes_on(line::Line) = line.kind in (Kind.paragraph, Kind.bullet, Kind.ordered, Kind.todo, Kind.blockquote, Kind.table)

"True when `text`, a line of the kind `line` under the line `above`, is more of the paragraph over it, however far in it is"
is_more(text, line::Line, above) = line.kind == Kind.paragraph && above !== nothing && goes_on(above) && !occursin(FOOTNOTE, text)

"The column where the text of the list item `text` starts. After five spaces or more, the text is code, and it starts one space after the mark."
item_inset(text::AbstractString) = begin
  m = match(ITEM, text)
  mark = inset(m[1]) + length(m[2])
  start = inset(" "^mark * m[3])
  start - mark > 4 ? mark + 1 : start
end

"""
Change `items` for a line `text` of the kind `line`, under the line `above`.
They're the columns where the text starts in each item of a list that a line
here can be in, the outermost first. A footnote's text counts as an item.
"""
through!(items::Vector{Int}, text, line::Line, above) = begin
  (isblank(text) || (line.kind == Kind.code && !indented_code(line)) || is_more(text, line, above)) && return items
  col = inset(text)
  while !isempty(items) && last(items) > col
    pop!(items)
  end
  line.kind in LISTED ? push!(items, item_inset(text)) :
  line.kind == Kind.paragraph && occursin(FOOTNOTE, text) ? push!(items, 4) : items
end

"True when no list over line `i` goes on in it or under it. `at(i)` is the kind of line `i`."
leaves_lists(lines, i::Int, at) = begin
  text = lines[i]
  (isempty(text) || isspace(text[1])) && return false
  line = at(i)
  !(line.kind == Kind.code || is_more(text, line, i == 1 ? nothing : at(i - 1)))
end

"""
True when what's over line `i` has no say in which lines from there on are code
that's indented: a line that's at the left edge, and no more of the line over
it, comes before the first line that's far enough in to be code.
"""
settled(lines, i::Int) = begin
  for j in i:length(lines)
    text = lines[j]
    code_indent(text) > 0 && return false
    (isempty(text) || isspace(text[1])) && continue
    (Line(text).kind != Kind.paragraph || occursin(FOOTNOTE, text) || (j > i && isblank(lines[j-1]))) && return true
  end
  true
end

"The tags whose HTML goes on to the line that closes them, over empty lines too"
const HTML_RAW_TAGS = ("pre", "script", "style", "textarea")
const HTML_CLOSES = Regex("</(?:" * join(HTML_RAW_TAGS, '|') * ")>", "i")
const RAW_OPENS = Regex("^ {0,3}<(?:!--|(?:" * join(HTML_RAW_TAGS, '|') * ")(?=[ \\t>]|\$))", "i")

"True when `text` starts HTML that goes on over empty lines: a tag like <pre>, or a comment. No line in it is code that's indented."
opens_raw(text::AbstractString) = occursin('<', text) && occursin(RAW_OPENS, text)

"The line that closes the HTML that line `i` opens, or 0 when none does"
raw_end(lines, i::Int) = begin
  shut = occursin(r"^ *<!--", lines[i]) ? "-->" : HTML_CLOSES
  something(findnext(text -> occursin(shut, text), lines, i), 0)
end

"What each line of a document is. With `indents` false, a line that's indented is a line of text, and never code."
classify(lines; indents::Bool=true) = classify_range(lines, 0, 0, nothing; indents)

# At a boundary outside a block or quote the next line can be read from
# scratch. A closing fence has no effect on the next line.
continues(l::Line) = l.kind in (Kind.code, Kind.blockquote) || (l.kind == Kind.fence && l.level == 0)

# Adding or deleting a closing delimiter can reinterpret an earlier opener.
looks_back(text) = occursin("%%", text) || (occursin('$', text) && occursin(DOLLARS, text)) ||
                   opens_raw(text) || occursin("-->", text) || (occursin("</", text) && occursin(HTML_CLOSES, text))

"""Reclassify the changed lines and any block they affect. Return the new
kinds and the lengths of the prefix and suffix safe for syntax consumers."""
reclassify(lines, old, head, tail) = begin
  n, m = length(lines), length(old)
  # An incomplete front matter block can become valid through a later edit.
  if n == 0 || (rstrip(lines[1]) in ("---", "+++") && !(0 < front_matter(lines) <= head))
    return classify(lines), 0, 0
  end
  # A line far below HTML like <pre> can be in it, so such a page is read from its start
  if any(opens_raw, lines)
    ks = classify(lines)
    return n == m && ks == old ? (old, head, tail) : (ks, 0, 0)
  end
  # An ordinary edit inside a long fenced block cannot change its language.
  if n == m && head + tail == n - 1 && old[head+1].kind == Kind.code && !indented_code(old[head+1]) &&
     !occursin(FENCE, lines[head+1])
    return old, head, tail
  end
  # The empty lines under code that's indented are lines of it when more of it comes after them
  above = something(findprev(l -> l.kind != Kind.blank, old, head), 0)
  above > 0 && indented_code(old[above]) && (head = above)
  while head > 0 && continues(old[head])
    head -= 1
  end
  patch = classify_range(lines, head, tail, old)
  tail = n - head - length(patch)
  if n == m && patch == view(old, head+1:n-tail)
    return old, head, tail
  end
  # Old kinds may still be held by a slower consumer. Never mutate them.
  out = Vector{Line}(undef, n)
  copyto!(out, 1, old, 1, head)
  copyto!(out, head+1, patch, 1, length(patch))
  copyto!(out, n-tail+1, old, m-tail+1, tail)
  out, head, tail
end

classify_range(lines, head, tail, old; indents::Bool=true) = begin
  n = length(lines)
  out = sizehint!(Line[], n - head - tail)
  lang::Union{Nothing,String} = nothing
  opened = ""   # the backticks or tildes of the fence that opened the code block being read
  opened_at = 0   # and how far in that fence starts
  dollars = 0   # the line of $$ that closes the formula whose lines are being read, or 0 outside one
  hush = 0      # the line of %% that closes the comment whose lines are being read, or 0 outside one
  no_comment_close = false
  no_dollar_close = false
  noted, quoted = "", -1   # the kind of callout that the quote being read is, and the last line of a quote that was read
  matter = head == 0 ? front_matter(lines) : 0
  mlang = matter > 0 ? matter_lang(lines) : ""
  items, through = Int[], -1   # the items of lists that a line can be in, as `through!` keeps them, and the last line that they're read to
  width = 4                    # how many columns in the block of code that's indented, whose lines are being read, starts
  filled = 0                   # the first line under an empty one that isn't empty
  raw = 0                      # the line that closes the HTML whose lines are being read, like <pre>, or 0
  at(j) = j <= head ? old[j] : out[j-head]
  @inbounds for i in head+1:n
    # Reuse the suffix only when both scans have left their enclosing
    # blocks. The previous row in the old document may have shifted.
    if old !== nothing && i > n - tail && lang === nothing && hush == dollars == 0 && quoted != i-1
      j = i - n + length(old) - 1
      (j == 0 || !continues(old[j])) && settled(lines, i) && break
    end
    text = lines[i]
    # Front matter is a block of its own, like a code block: its first and last lines open and close it
    if i <= matter
      push!(out, Line(i == 1 || i == matter ? Kind.fence : Kind.code, i == matter ? 1 : 0, 0, mlang))
      continue
    end
    # Code that's indented. A mark that opens a comment, a formula or a code block means nothing in it.
    if indents && lang === nothing && hush == dollars == 0 && i > raw && (isempty(text) || text[1] == ' ' || text[1] == '\t')
      above = i == 1 ? nothing : at(i - 1)
      incode = above !== nothing && indented_code(above)
      prefix = -1   # how much of the line is its indent, when it's code
      if isblank(text)
        # An empty line is a line of the block when it's as far in, or when more of the block comes after it
        if incode
          prefix = code_indent(text, width)
          filled > i || (filled = something(findnext(!isblank, lines, i + 1), n + 1))
          prefix == 0 && (prefix = filled <= n && code_indent(lines[filled], width) > 0 ? length(text) : -1)
        end
      elseif code_indent(text) > 0 && (incode || above === nothing || !goes_on(above))
        if through < 0
          # No list that's open above such a line is open here, so there's no need to look over it
          through = something(findprev(j -> leaves_lists(lines, j, at), 1:i-1, i - 1), 1) - 1
        end
        while through < i - 1
          through += 1
          through!(items, lines[through], at(through), through == 1 ? nothing : at(through - 1))
        end
        col = inset(text)
        item = something(findlast(<=(col), items), 0)
        from = (item == 0 ? 0 : items[item]) + 4
        # An item of a list, and a ``` line, that's far in under an item of a list is still what it looks like
        if (incode || item == 0 || !(Line(text).kind in (LISTED..., Kind.fence))) && (found = code_indent(text, from)) > 0
          prefix, width = found, from
        end
      end
      if prefix >= 0
        incode && (out[end] = Line(Kind.code, out[end].level & ~LAST, out[end].prefix, ""))
        push!(out, Line(Kind.code, INDENTED | LAST | (incode ? 0 : FIRST), prefix, ""))
        continue
      end
    end
    # A comment on lines of its own is read as a code block in the language %%, so its lines are no part of the text
    if hush != 0
      if i < hush
        push!(out, Line(Kind.code, 0, 0, COMMENT))
      else
        hush = 0
        push!(out, Line(Kind.fence, 1, 0, COMMENT))
      end
      continue
    elseif lang === nothing && dollars == 0 && !no_comment_close && opens_comment(text)
      # A line that starts with %% opens a comment when a line under it ends with %%. Without that one, it's a line of text.
      close = findnext(closes_comment, lines, i + 1)
      if close !== nothing
        hush = close
        push!(out, Line(Kind.fence, 0, 0, COMMENT))
        continue
      else
        no_comment_close = true
      end
    end
    if dollars != 0
      # Only a line of $$ closes a formula, so a line of ``` in it is one of its lines
      if i < dollars
        push!(out, Line(Kind.code, 0, 0, MATH))
      else
        dollars = 0
        push!(out, Line(Kind.fence, 1, 0, MATH))
      end
      continue
    elseif lang === nothing && !no_dollar_close && occursin('$', text) && occursin(DOLLARS, text)
      # A line of $$ opens a formula when another one closes it. Without that one, it's a line of text.
      close = findnext(t -> occursin('$', t) && occursin(DOLLARS, t), lines, i + 1)
      if close !== nothing
        dollars = close
        push!(out, Line(Kind.fence, 0, 0, MATH))
        continue
      else
        no_dollar_close = true
      end
    end
    line = Line(text, lang)
    if line.kind == Kind.blockquote
      # The first line of a quote can make it a callout. Each line of the quote is then a line of that callout.
      opens = quoted != i - 1
      quoted = i
      m = opens ? match(CALLOUT, text) : nothing
      opens && (noted = m === nothing ? "" : lowercase(m[1]))
      if isempty(noted)
        push!(out, line)
      else
        push!(out, m === nothing ? Line(Kind.blockquote, 0, line.prefix, noted) : Line(Kind.blockquote, 1, length(m.match), noted))
      end
      continue
    end
    # The line that opens a code block names its language
    if line.kind != Kind.fence
      push!(out, line)
      line.kind == Kind.paragraph && i > raw && opens_raw(text) && (raw = raw_end(lines, i))
      continue
    end
    run, after = fence_parts(text)
    if lang !== nothing
      # Only a fence like the one that opened the block closes it, as on GitHub: the same character, at least
      # as many of them, and no language. So a block that opens with ```` can show a block that opens with ```.
      # One that starts more than three spaces further in is a line of the code, such as a ``` in a canvas's note.
      if !(run[1] == opened[1] && length(run) >= length(opened) && isempty(strip(after)) && indent_of(text) <= opened_at + 3)
        push!(out, Line(Kind.code, 0, 0, lang))
      else
        lang = nothing
        push!(out, Line(Kind.fence, 1, 0, line.lang))
      end
    else
      opened, opened_at, lang = run, indent_of(text), line.lang
      push!(out, Line(Kind.fence, 0, 0, line.lang))
    end
  end
  out
end

"The backticks or tildes that start a line of a fence, and the text after them"
fence_parts(text) = (m = match(r"^\s*(`+|~+)(.*)$", text); (String(m[1]), String(m[2])))

"How many columns of spaces `text` starts with. A tab goes to the next fourth column."
indent_of(text) = begin
  at = 0
  for c in text
    c == ' ' ? (at += 1) : c == '\t' ? (at += 4 - at % 4) : break
  end
  at
end

"The language that `text` names when it's a line that opens a code block: sheet for ```` ```sheet wide ````. It's \"\" for any other line."
fence_lang(text::AbstractString) = (m = match(FENCE, text); m === nothing ? "" : String(m[2]))

const SETTING = r"\s+((?:\"[^\"]*\"|[^\s\"]|\")+)"   # a word after the language, with the room before it. Words between two " are in one.

"""
The settings on `text`, a line that opens a code block: the words after its
language, like `wide` in ```` ```sheet wide ````. Each comes with the columns
of the line that it takes up, with the room before it. A block that names no
language has none, since its first word would be its language.
"""
fence_settings(text::AbstractString) = begin
  m = match(FENCE, text)
  (m === nothing || isempty(m[2])) && return Tuple{String,Int,Int}[]
  after = SubString(text, ncodeunits(m.match) + 1)
  map(eachmatch(SETTING, after)) do w
    from = length(m.match) + length(after, 1, w.offset) - 1
    (String(w[1]), from, from + length(w.match))
  end
end

"The line just above a table, a picture or another part of the page that lets it be wider than the page's text. It's a comment, so it takes no room in the page."
const WIDE_MARK = "%%wide%%"
"The setting on the line that opens a code block that says the same: ```` ```sheet wide ````"
const WIDE_SETTING = "wide"

"True when a line `%%wide%%` is just above line `first` of `lines`"
wide_above(lines, first::Int) = 2 <= first <= length(lines) && occursin(WIDE_MARK, lines[first-1]) && strip(lines[first-1]) == WIDE_MARK

"""
True when the part of the page that starts on line `first` of `lines` can be
wider than the page's text: a code block with the setting `wide`, or any part
with a line `%%wide%%` just above it. A part in a column is as wide as its
column whatever this says.
"""
widened(lines, first::Int) =
  wide_above(lines, first) ||
  (1 <= first <= length(lines) && occursin(WIDE_SETTING, lines[first]) && any(s -> s[1] == WIDE_SETTING, fence_settings(lines[first])))

"A run of a line's text that is all drawn one way"
struct Span
  col::Int       # the column of its first character
  text::String
  bold::Bool
  italic::Bool
  code::Bool
  strike::Bool
  link::String   # where it goes when it's the text of a link
  markup::Bool   # true for characters like ** that only say how to draw others
  live::Bool     # true for inline code that runs: the code of !`code`
  math::Bool     # true for the TeX of a formula: the x^2 of $x^2$
  highlit::Bool  # true for words between == and ==, which have a highlighter's colour behind them
  comment::Bool  # true for the words of a comment: the note of %%note%%, which rich text hides
end

Span(col, text, bold, italic, code, strike, link, markup, live, math=false) = Span(col, text, bold, italic, code, strike, link, markup, live, math, false, false)

struct Style
  bold::Bool
  italic::Bool
  strike::Bool
  link::String
  highlit::Bool
end

Style() = Style(false, false, false, "", false)

"The link of the text of a wiki link: `[[Ideas#Plans]]` for the link [[Ideas#Plans|my plans]]"
wikilink(target::AbstractString) = "[[" * target * "]]"

"The page and heading that a span's link names when it's the link of a wiki link, like \"Ideas#Plans\", or nothing for any other link"
wikitarget(link::AbstractString) = startswith(link, "[[") && endswith(link, "]]") && length(link) > 4 ? chop(link, head=2, tail=2) : nothing

"""
Where the wiki link that opens with [[ at `i` ends: the first of its two ]], and
its name, without the spaces around it. It's (0, \"\") when there's no wiki link
at `i`: the ]] isn't on the line, a bracket is between, or the name is empty.
"""
wiki_end(chars, i, to) = begin
  j = find(chars, "]]", i + 2, to)
  j == 0 && return (0, "")
  inner = @view chars[i+2:j-1]
  any(c -> c == '[' || c == ']', inner) && return (0, "")
  bar = findfirst(==('|'), inner)
  name = bar === nothing ? String(inner) : String(inner[1:bar-1])
  # In a table, the | is written \|, so the | doesn't end the cell
  bar !== nothing && endswith(name, '\\') && (name = chop(name))
  name = String(strip(name))
  (isempty(name) || name == "#") ? (0, "") : (j, name)
end

isword(c::Char) = isletter(c) || isdigit(c)

"""
True when a \\ before `c` makes `c` plain, as CommonMark reads it: `c` is one
of ASCII's marks, like *, \$, ` or @. A \\ before any other character, like a
letter or a curly quote, is a \\.
"""
escapable(c::Char) = '!' <= c <= '/' || ':' <= c <= '@' || '[' <= c <= '`' || '{' <= c <= '~'

"True when the character at `j` of `chars` has a \\ before it that makes it plain: an odd number of \\ come straight before it"
escaped_at(chars, j) = (k = j - 1; while k >= 1 && chars[k] == '\\'; k -= 1 end; isodd(j - 1 - k))

"The index where `delim` next starts in `chars[from:to]`, or 0"
find(chars, delim::String, from, to) = begin
  n = length(delim)
  for i in from:to-n+1
    all(chars[i+k-1] == delim[k] for k in 1:n) && return i
  end
  0
end

"""
Where the run that opens with `delim` at `i` closes, or 0 if it doesn't. The
text between can't start or end with a space, an _ inside a word like
snake_case doesn't count, and nor does a mark with a \\ before it, like the \\*
of "*a \\* b*".
"""
closer(chars, delim::String, i, to) = begin
  n = length(delim)
  start = i + n
  (start <= to && !isspace(chars[start])) || return 0
  delim[1] == '_' && i > 1 && isword(chars[i-1]) && return 0
  j = start + 1
  while (j = find(chars, delim, j, to)) != 0
    ok = !isspace(chars[j-1]) && !(delim[1] == '_' && j + n <= to && isword(chars[j+n])) && !escaped_at(chars, j)
    # A lone * can't close on the first star of a **
    # In ***both***, the ** closes on the last two stars
    ok && n == 2 && j + 2 <= to && chars[j+2] == delim[1] && return j + 1
    ok && !(n == 1 && j < to && chars[j+1] == delim[1]) && return j
    j += 1
  end
  0
end

"""
Where the formula that opens with `n` dollar signs at `i` closes, or 0 if it
doesn't. The TeX can't start or end with a space, and a digit can't follow it,
so the dollar signs of "from \$5 to \$10" are dollar signs. Code comes before
a formula: one that would hold code doesn't open, so the dollar sign of
"costs \$!`price`" is a dollar sign, whatever the code holds.
"""
math_end(chars, i, n, to) = begin
  start = i + n
  (start <= to && !isspace(chars[start])) || return 0
  j = start
  while j <= to
    if chars[j] == '\\'
      j += 2   # \$ in TeX is a dollar sign
      continue
    end
    # A ` that some code starts with, and not one that TeX has by itself
    chars[j] == '`' && find(chars, "`", j + 1, to) > j + 1 && return 0
    if chars[j] == '$' && j > start && !isspace(chars[j-1]) && (n == 1 || (j < to && chars[j+1] == '$'))
      (j + n > to || !isdigit(chars[j+n])) && return j
    end
    j += 1
  end
  0
end

"""
Where the words of the link that opens with [ at `i` end: the ] that a ( comes
straight after. The brackets in the words must pair up, as in
[see [1]](notes.md), so in "[a] and [b](c)" the link is only [b](c). A
bracket after a \\, or in code between backticks, doesn't count. It's 0 when
no such ] ends the words.
"""
link_text_end(chars, i, to) = begin
  depth = 1
  j = i + 1
  while j <= to
    c = chars[j]
    if c == '\\'
      j += 2
      continue
    elseif c == '`'
      k = find(chars, "`", j + 1, to)
      k > j + 1 && (j = k + 1; continue)
    elseif c == '['
      depth += 1
    elseif c == ']'
      depth -= 1
      depth == 0 && return j < to && chars[j+1] == '(' ? j : 0
    end
    j += 1
  end
  0
end

"""
Where the address of a link ends, when `j` is the ( after the link's words,
as CommonMark reads it. Between < and >, the address can hold spaces and
brackets: [board](<../Board (old).circuit.tsx>). Without them, its brackets
must pair up, as in [board](Board_(old).tsx), and a bracket after a \\ is
only that bracket. An address can have spaces without the < and > too, like
[plan](My Plan.md), as Ladder's pages have always had. A title in quotes can
come after it: [plan](plan.md "The plan"). It's the ) that ends the link and
the first and the last index of the address in `chars`, or (0, 0, 0) when no
) ends the link.
"""
link_end(chars, j, to) = begin
  none = (0, 0, 0)
  blank(c) = c == ' ' || c == '\t'
  a = j + 1
  while a <= to && blank(chars[a]); a += 1 end
  a > to && return none
  if chars[a] == '<'
    b = a + 1
    while b <= to && chars[b] != '>'
      chars[b] == '<' && return none
      b += chars[b] == '\\' ? 2 : 1
    end
    b > to && return none
    from, upto = a + 1, b - 1
    # A title can follow the >: "title", 'title' or (title)
    k = b + 1
    while k <= to && blank(chars[k]); k += 1 end
    if k <= to && chars[k] in ('"', '\'', '(')
      shut = chars[k] == '(' ? ')' : chars[k]
      k += 1
      while k <= to && chars[k] != shut
        k += chars[k] == '\\' ? 2 : 1
      end
      k += 1
      while k <= to && blank(chars[k]); k += 1 end
    end
    return k <= to && chars[k] == ')' ? (k, from, upto) : none
  end
  depth = 0
  b = a
  while b <= to
    c = chars[b]
    if c == '\\'
      b += 2
      continue
    elseif c == '('
      depth += 1
    elseif c == ')'
      depth == 0 && break
      depth -= 1
    end
    b += 1
  end
  b > to && return none
  upto = b - 1
  while upto >= a && blank(chars[upto]); upto -= 1 end
  # A title in quotes at the end, after a space, isn't part of the address
  if upto > a && chars[upto] in ('"', '\'')
    s = upto - 1
    while s > a && chars[s] != chars[upto]; s -= 1 end
    if s > a && blank(chars[s-1])
      upto = s - 1
      while upto >= a && blank(chars[upto]); upto -= 1 end
    end
  end
  (b, a, upto)
end

"The address that `link_end` found, with each \\ before a mark taken out: `a\\(b.md` is `a(b.md`"
link_address(chars, from, upto) = (s = String(@view chars[from:upto]); occursin('\\', s) ? replace(s, r"\\([!-/:-@\[-`{-~])" => s"\1") : s)

"""
What a picture's address can be in a regex, as `link_end` reads a link's: an
address between < and >, or one without them whose brackets pair up, like
`Plan (old).png`. The address is the regex's second group, in a regex that
has one before it.
"""
const PICTURE_ADDRESS = raw"""(?|<([^>\n]+)>|((?:[^()\s"<]|\([^()"\n]*\))(?:(?:[^()"\n]|\([^()"\n]*\))*(?:[^()\s"]|\([^()"\n]*\)))?))"""

"What CommonMark takes as the address in an autolink: a scheme, a colon and no space, or an email address"
const AUTOLINK = r"^(?:[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*)$"

"Where the autolink that opens with < at `i` ends: its >, or 0 when there's none"
autolink_end(chars, i, to) = (j = find(chars, ">", i + 1, to); j > i + 1 && occursin(AUTOLINK, String(@view chars[i+1:j-1])) ? j : 0)

"Split `chars[from:to]` into spans, added to `out`. `offset` is the column of `chars[1]`."
function scan!(out, chars, from, to, style::Style, offset)
  plain = from
  emit(i, j; markup=false, code=false, live=false, math=false, comment=false, s=style) = i <= j &&
    push!(out, Span(offset + i - 1, String(@view chars[i:j]), s.bold, s.italic, code, s.strike, s.link, markup, live, math, s.highlit, comment))
  i = from
  while i <= to
    c = chars[i]
    next = i < to ? chars[i+1] : '\0'
    delim, inner = "", style
    if c == '\\' && i < to && escapable(next)
      emit(plain, i - 1); emit(i, i, markup=true)
      plain = i + 1
      i += 2
      continue
    elseif c == '!' && next == '`'
      # !`code` is inline code that runs. The page shows what the code makes.
      j = find(chars, "`", i + 2, to)
      if j > i + 2
        emit(plain, i - 1); emit(i, i + 1, markup=true); emit(i + 2, j - 1, code=true, live=true); emit(j, j, markup=true)
        plain = i = j + 1
        continue
      end
    elseif c == '`'
      j = find(chars, "`", i + 1, to)
      if j > i + 1
        emit(plain, i - 1); emit(i, i, markup=true); emit(i + 1, j - 1, code=true); emit(j, j, markup=true)
        plain = i = j + 1
        continue
      end
    elseif c == '$'
      # $x^2$ is a formula, written in TeX. So is $$x^2$$.
      n = next == '$' ? 2 : 1
      j = math_end(chars, i, n, to)
      if j != 0
        emit(plain, i - 1); emit(i, i + n - 1, markup=true); emit(i + n, j - 1, math=true); emit(j, j + n - 1, markup=true)
        plain = i = j + n
        continue
      end
    elseif c == '{' && next == '=' && i + 2 <= to && chars[i+2] == '='
      # {==words==} are the words that a comment after them is about, as CriticMarkup writes them. They have a
      # highlighter's colour behind them, and their own markup is read.
      j = find(chars, "==}", i + 3, to)
      if j > i + 3
        emit(plain, i - 1); emit(i, i + 2, markup=true)
        scan!(out, chars, i + 3, j - 1, Style(style.bold, style.italic, style.strike, style.link, true), offset)
        emit(j, j + 2, markup=true)
        plain = i = j + 3
        continue
      end
    elseif c == '{' && next == '>' && i + 2 <= to && chars[i+2] == '>'
      # {>>note<<} is a comment, as CriticMarkup writes it. Rich text shows it in the margin, beside its line.
      # Its words are one span, with no markup read inside them.
      j = find(chars, "<<}", i + 3, to)
      if j != 0
        emit(plain, i - 1); emit(i, i + 2, markup=true); emit(i + 3, j - 1, comment=true); emit(j, j + 2, markup=true)
        plain = i = j + 3
        continue
      end
    elseif c == '%' && next == '%'
      # %%note%% is a comment, as in Obsidian. Its words are one span, with no markup read inside them.
      j = find(chars, "%%", i + 2, to)
      if j != 0
        emit(plain, i - 1); emit(i, i + 1, markup=true); emit(i + 2, j - 1, comment=true); emit(j, j + 1, markup=true)
        plain = i = j + 2
        continue
      end
    elseif c == '[' && next == '['
      # [[Ideas]] is a wiki link to the page Ideas, and its name shows. [[Ideas|my ideas]] shows the words after the |.
      j, name = wiki_end(chars, i, to)
      if j != 0
        link = Style(style.bold, style.italic, style.strike, wikilink(name), style.highlit)
        bar = findnext(==('|'), chars, i + 2)
        bar = bar !== nothing && bar < j ? bar : 0
        emit(plain, i - 1)
        if bar != 0 && any(!isspace, @view chars[bar+1:j-1])
          emit(i, bar, markup=true); emit(bar + 1, j - 1, s=link); emit(j, j + 1, markup=true)
        else
          # A | with no words after it is markup, and so is the \ before a | in a table
          stop = bar == 0 ? j - 1 : bar - 1 - (chars[bar-1] == '\\')
          emit(i, i + 1, markup=true); emit(i + 2, stop, s=link); emit(stop + 1, j + 1, markup=true)
        end
        plain = i = j + 2
        continue
      end
    elseif c == '[' && next == '^'
      # [^name] points to a footnote. The name is the text of a link to "^name", which the page shows as a number.
      j = find(chars, "]", i + 2, to)
      if j > i + 2 && !any(isspace, @view chars[i+2:j-1])
        name = String(@view chars[i+2:j-1])
        emit(plain, i - 1); emit(i, i + 1, markup=true)
        emit(i + 2, j - 1, s=Style(style.bold, style.italic, style.strike, "^" * name, style.highlit))
        emit(j, j, markup=true)
        plain = i = j + 1
        continue
      end
    elseif c == '<'
      # <https://julialang.org> is a link that shows its address, as CommonMark writes one. So is <me@example.com>.
      j = autolink_end(chars, i, to)
      if j != 0
        address = String(@view chars[i+1:j-1])
        url = occursin(':', address) ? address : "mailto:" * address
        emit(plain, i - 1); emit(i, i, markup=true)
        emit(i + 1, j - 1, s=Style(style.bold, style.italic, style.strike, url, style.highlit))
        emit(j, j, markup=true)
        plain = i = j + 1
        continue
      end
    elseif c == '['
      # [words](address). The words can hold brackets that pair up, and the address can too: see `link_end`.
      j = link_text_end(chars, i, to)
      k, from, upto = j == 0 ? (0, 0, 0) : link_end(chars, j + 1, to)
      if j > i + 1 && k != 0
        url = link_address(chars, from, upto)
        emit(plain, i - 1); emit(i, i, markup=true)
        scan!(out, chars, i + 1, j - 1, Style(style.bold, style.italic, style.strike, url, style.highlit), offset)
        emit(j, k, markup=true)
        plain = i = k + 1
        continue
      end
    elseif (c == '*' || c == '_') && next == c
      delim, inner = (c == '*' ? "**" : "__"), Style(true, style.italic, style.strike, style.link, style.highlit)
    elseif c == '*' || c == '_'
      delim, inner = (c == '*' ? "*" : "_"), Style(style.bold, true, style.strike, style.link, style.highlit)
    elseif c == '~' && next == '~'
      delim, inner = "~~", Style(style.bold, style.italic, true, style.link, style.highlit)
    elseif c == '=' && next == '=' && (i + 2 > to || chars[i+2] != '=') && (i == from || chars[i-1] != '=')
      # ==words== have a highlighter's colour behind them, as in Obsidian. A row of three or more = is only text.
      delim, inner = "==", Style(style.bold, style.italic, style.strike, style.link, true)
    end
    j = isempty(delim) ? 0 : closer(chars, delim, i, to)
    if j == 0
      i += max(1, length(delim))
      continue
    end
    n = length(delim)
    emit(plain, i - 1); emit(i, i + n - 1, markup=true)
    scan!(out, chars, i + n, j - 1, inner, offset)
    emit(j, j + n - 1, markup=true)
    plain = i = j + n
  end
  emit(plain, to)
  out
end

"True when `text` contains any ASCII character that could open inline Markdown markup or a block id"
has_markup_char(text::AbstractString) = begin
  for b in codeunits(text)
    (b == 0x5c || b == 0x60 || b == 0x24 || b == 0x7b || b == 0x25 || b == 0x5b ||
     b == 0x3c || b == 0x2a || b == 0x5f || b == 0x7e || b == 0x3d || b == 0x5e) && return true
  end
  false
end

"The spans of `text`, whose first character is at column `offset` of its line"
spans(text::AbstractString, offset::Int=0) = begin
  isempty(text) && return Span[]
  has_markup_char(text) || return [Span(offset, String(text), false, false, false, false, "", false, false)]
  chars = collect(text)
  # A block's name at the end of the line is markup, with the spaces before it: it says which block this is
  named = occursin('^', text) && block_id(text) !== nothing ? findlast(==('^'), chars) : 0
  named == 0 && return scan!(Span[], chars, 1, length(chars), Style(), offset)
  ends = named - 1
  while ends >= 1 && isspace(chars[ends]); ends -= 1 end
  out = scan!(Span[], chars, 1, ends, Style(), offset)
  push!(out, Span(offset + ends, String(@view chars[ends+1:end]), false, false, false, false, "", true, false))
end

# A block can have a name, as Obsidian gives one: ^prices at the end of its
# last line, after a space, or on a line of its own under the block, for a
# table or a code block. Another page shows that block with ![[Costs#^prices]].
# The name doesn't show in rich text. See "a part of another page" in transclusion.jl.

const BLOCK_ID = r"(?:^|\s)\^([\p{L}\p{N}][\p{L}\p{N}_-]*)\s*$"

"The name that `text` gives its block, like `prices` for a line that ends with ^prices, or nothing"
block_id(text::AbstractString) = occursin('^', text) ? ((m = match(BLOCK_ID, text)) === nothing ? nothing : String(m[1])) : nothing

"True when `text` holds only the name of the block above it, like ^prices"
only_id(text::AbstractString) = occursin('^', text) && startswith(lstrip(text), '^') && block_id(text) !== nothing

"True for the line of dashes under a table's headings"
isdivider(text::AbstractString) = occursin(DIVIDER, text) && occursin('-', text)

"""
One cell of a row of a table. Its text runs from column `lo` to column `hi`,
without the spaces around it. The caret can go as far as `limit`, which is
past `hi` when spaces have been typed after the text.
"""
struct Cell
  lo::Int
  hi::Int
  limit::Int
end

"The cells of one row of a table"
tablecells(text::AbstractString) = begin
  chars = collect(text)
  n = length(chars)
  pipes = [i for i in 1:n if chars[i] == '|' && (i == 1 || chars[i-1] != '\\')]
  out = Cell[]
  isempty(pipes) && return out
  ends = pipes[2:end]
  # Text after the last | is a cell too
  any(!isspace, chars[last(pipes)+1:end]) && push!(ends, n + 1)
  for (p, q) in zip(pipes, ends)
    # The cell is chars[p+1:q-1], and column p is just after the first |
    a = findnext(!isspace, chars, p + 1)
    if a === nothing || a >= q
      size = q - 1 - p
      lo = p + min(1, size)
      push!(out, Cell(lo, lo, max(lo, q - 1 - (size >= 2 ? 1 : 0))))
    else
      z = findprev(!isspace, chars, q - 1)
      # One space before the closing | is left alone
      push!(out, Cell(a - 1, z, q > n ? n : z + max(0, q - 2 - z)))
    end
  end
  out
end

"How many words are in a document"
words(lines) = sum(words_in, lines, init=0)

"How many words `text` has"
words_in(text::AbstractString) = begin
  n, inside = 0, false
  for c in text
    if isascii(c) ? ('a' <= c <= 'z' || 'A' <= c <= 'Z' || '0' <= c <= '9') : isletter(c) || isnumeric(c)
      inside || (n += 1)
      inside = true
    elseif !(c == '\'' || c == '-' || c == '’')
      inside = false
    end
  end
  n
end

export Kind, Line, Span, Cell, classify, spans, escapable, link_text_end, link_end, link_address, PICTURE_ADDRESS, tablecells, isdivider, words, isdone, front_matter, matter_keys, after_matter, MATTER, TOML_MATTER, MATH, CALLOUTS, callout, opens_callout, wikilink, wikitarget, block_id, only_id
export COMMENT, opens_comment, closes_comment, fence_lang, fence_settings, WIDE_SETTING, WIDE_MARK, wide_above, widened
