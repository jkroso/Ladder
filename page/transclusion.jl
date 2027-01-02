# A part of another page, which a line like ![[Ideas#Plans]] shows in this page

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe window_of focus handled draw ui rect ishovered cursor redraw_in! Icon
@use "../markdown" Kind words front_matter block_id only_id
@use "../blocks/sheet" shown
@use "../blocks/spreadsheet" moved
@use "../blocks/calc_async" calc_slot! calc_run!
@use "../folders/folders" => Folders
@use "./page_async" page_async LoadingBox PAGE_READER
@use "./wiki_links" wiki_resolve project_root
@use "../pasteboard" => Pasteboard
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/live_view" exports...
@use "../blocks/schedule_view" exports...
@use "./page_extras" exports...
@use "../code/levels_view" exports...
@use "./page_mouse" exports...
@use "./select_more" select_less!
@use "../window/commands" exports...
@use "../window/settings" FOLLOWED

export DEEPEST_PART, ring_room, KEEP_PART, LiveCover, PART_NOTE_H, PART_TAB, FOLDED_H, TRANSCLUSION,
       Transclusion, block_link!, copy_link_to_block!, enter_shown!, heading_lines, heading_words,
       folded_line, with_folded, fold_part!,
       host_paths, keep_shown!, leave_part!, live_cover, open_part!, part_editor, part_tall,
       reveal_part!, show_part!, transclusion_blocks, transclusion_lines, transclusions, HostStyle,
       PartLines, PartToShow

# --- a part of another page ----------------------------------------------------------------
#
# A line that holds only a link like ![[Ideas#Plans]] shows that part of the
# page Ideas in this page. Ted Nelson called that a transclusion, and Notion
# calls it a synced block. The part isn't a copy. It's the other page's own
# lines: type in it here and the other page changes, and a change there shows
# here at once. ⌘S saves both pages. What comes after the # names the part:
#
#   - ![[Ideas]] is the whole page, without its front matter.
#   - ![[Ideas#Plans]] is the heading Plans and the lines under it, up to the
#     next heading that's as big as it or bigger.
#   - ![[Ideas#^prices]] is the block that has the name prices, as Obsidian
#     names one: see `block_id` in markdown.jl. The command Copy Link To Block
#     names the block at the caret, and copies the link that shows it.
#   - ![[Ideas#table 2]] is the second table of the page. A kind is one of
#     paragraph, heading, list, quote, table, code and picture, or the
#     language of a code block, like board, canvas or julia. Without a number,
#     it's the first one. Code counts the code blocks that show as code.
#
# A heading with the name comes first, so a heading called "Table 2" wins over
# the second table. The page is found as a wiki link finds it: see `wiki_path`.
#
# An editor of its own shows the part. It edits the other page's lines, and
# shows only the lines of the part. Ladder's keys work in it as they do in any
# page. A click in its text puts its caret there, and Return gives it the
# keyboard while the caret is on the part as a whole. ↑ on its first line, ↓
# on its last line and esc go back to this page. A key for the window, like
# ⌘W, is this page's. A live block of the other page, like a board or a chart,
# shows there what it shows in its own page, but a click on it does nothing.
#
# While the mouse is over the part, two buttons show beside its top right
# corner, as other blocks have theirs: one opens the other page at the part,
# and one collapses the part to one line with the page's name. A collapsed
# part has the word collapsed after a | in its link, like
# ![[Ideas#Plans|collapsed]], so the page keeps it collapsed.

"A line that holds only a link to a part of another page. The name of the part is after the [[."
const TRANSCLUSION = r"^\s*!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]\s*$"

"True when line `i` holds only a link that shows a part of another page"
transcludes(b::Buffer, i::Int) = (line = b.lines[i]; occursin("![[", line) && occursin(TRANSCLUSION, line) && !in_browser(b.path) && may_read(b.path, match(TRANSCLUSION, line)[1]))

"How many parts of other pages can show inside each other: a part of a page that shows a part of a page that…"
const DEEPEST_PART = 3

"How tall the line is that shows in place of a part that isn't there"
const PART_NOTE_H = 28px

"""
The room over the text of a part of another page. The line round the part goes
in it, so that the part's first line has as much room over it as a table has.
"""
const PART_TAB = 15px

"How tall the line with the page's name is that shows in place of a part that's collapsed"
const FOLDED_H = 24px

"A part of another page, as a line of this page shows it"
@def mutable struct Transclusion <: SemanticUI
  line::Int = 0            # the line of this page that names the part
  target::String = ""      # what the line names, like "Ideas#Plans"
  path::String = ""        # the other page's file
  sub::Any = nothing       # the editor of the other page's lines
  note::String = ""        # what shows in place of a part that isn't there
  tall::px = 0px
  folded::Bool = false     # collapsed to one line with the page's name: its link says so
  loading::Bool = false    # true while resolving/reading the transcluded file off-thread
  parts::Dict{Any,Any} = Dict{Any,Any}()   # the buttons beside its top right corner
end

"What covers a live block in a part of another page, so that a click on the block does nothing"
@def mutable struct LiveCover <: SemanticUI
  tall::px = 0px
end

"The files of `e`'s page, of the page that shows a part of it, and so on up to the window's page"
host_paths(e) = (h = hosted(e); h === nothing ? [e.buf.path] : [e.buf.path; host_paths(h)])

"The views of the parts of other pages that `e`'s page shows"
# The editor of a part keeps the part that shows it too, as its owner. That one isn't on its page, and its key is no tuple.
transclusions(e) = [v for (k, v) in e.nodes if v isa Transclusion && k isa Tuple && k[2] == e.buf.path]

"The pages whose lines the parts on `e`'s page edit, with the pages that parts of those edit, and so on"
shown_buffers(e) = begin
  out = Buffer[]
  for v in transclusions(e)
    v.sub === nothing && continue
    any(b -> b === v.sub.buf, out) || push!(out, v.sub.buf)
    foreach(b -> any(c -> c === b, out) || push!(out, b), shown_buffers(v.sub))
  end
  out
end

"""
The blocks of the page that `b` holds, in order, as the kind of each, the
language of a code block, and its first and last line. The front matter and a
line that only names the block above it aren't blocks.
"""
transclusion_blocks(b::Buffer) = begin
  ks, lines = kinds(b), b.lines
  n = length(lines)
  out = Tuple{String,String,Int,Int}[]
  i = front_matter(lines) + 1
  lists = (Kind.bullet, Kind.ordered, Kind.todo)
  # The lines after `i` that go on in the block of line `i`
  run(more) = (t = i; while t < n && more(t + 1); t += 1 end; t)
  while i <= n
    k = ks[i]
    if k.kind == Kind.blank || only_id(lines[i])
      i += 1
      continue
    end
    kind, lang, t = if k.kind in (Kind.fence, Kind.code)
      s, t = codeblock(b, i)
      # A block that shows as what it makes, like a board, isn't code
      (solid(b, i) == (s, t) ? "block" : "code", k.lang, t)
    elseif k.kind == Kind.heading
      ("heading", "", i)
    elseif k.kind == Kind.rule
      ("rule", "", i)
    elseif k.kind == Kind.table
      ("table", "", run(j -> ks[j].kind == Kind.table))
    elseif k.kind in lists
      # A list goes on through the lines that are indented under its items
      ("list", "", run(j -> ks[j].kind in lists || (ks[j].kind == Kind.paragraph && ks[j].level > 0)))
    elseif k.kind == Kind.blockquote
      ("quote", "", run(j -> ks[j].kind == Kind.blockquote))
    elseif pictured(b, i) || transcludes(b, i)
      ("picture", "", i)
    else
      ("paragraph", "", run(j -> ks[j].kind == Kind.paragraph && !only_id(lines[j]) && !pictured(b, j) && !transcludes(b, j)))
    end
    push!(out, (kind, lang, i, t))
    i = t + 1
  end
  out
end

const PART_ALIASES = Dict("paragraphs" => "paragraph", "headings" => "heading", "lists" => "list", "quotes" => "quote",
                          "tables" => "table", "pictures" => "picture", "image" => "picture")

"The first and last line of the part of the page in `b` that `part` names, as
what comes after the # of a link like ![[Ideas#Plans]] names one, or nothing
when the page has no such part. \"\" names the whole page."
transclusion_lines(b::Buffer, part::AbstractString) = begin
  lines, ks = b.lines, kinds(b)
  n = length(lines)
  part = String(strip(part))
  trimmed((s, t)) = (while t > s && isempty(strip(lines[t])); t -= 1 end; s <= t ? (s, t) : nothing)
  isempty(part) && return trimmed((min(front_matter(lines) + 1, n), n))
  found = transclusion_blocks(b)
  if startswith(part, '^')
    # The block whose last line ends with the name, or the block over a line that holds only the name
    name = part[2:end]
    i = findfirst(l -> block_id(l) == name, lines)
    i === nothing && return nothing
    if only_id(lines[i])
      above = findlast(x -> x[4] < i, found)
      return above === nothing ? nothing : found[above][3:4]
    end
    at = findfirst(x -> x[3] <= i <= x[4], found)
    at === nothing && return nothing
    kind, _, s, t = found[at]
    kind == "heading" && return heading_lines(b, i)
    # In a list, the name is on one item, and the part is that item with the lines indented under it
    if kind == "list"
      last = t
      t = i
      while t < last && ks[t+1].level > ks[i].level; t += 1 end
      return (i, t)
    end
    return (s, t)
  end
  # A heading with the name
  slug = heading_slug(part)
  i = findfirst(j -> ks[j].kind == Kind.heading && heading_slug(heading_words(b, j)) == slug, 1:n)
  i === nothing || return heading_lines(b, i)
  # A kind and a number, like table 2
  m = match(r"^(\p{L}[\p{L}\p{N}_+-]*)\s*(\d*)$", part)
  m === nothing && return nothing
  want, nth = lowercase(m[1]), isempty(m[2]) ? 1 : parse(Int, m[2])
  want = get(PART_ALIASES, want, want)
  fits = [(s, t) for (kind, lang, s, t) in found if kind == want || (kind in ("code", "block") && lowercase(lang) == want)]
  1 <= nth <= length(fits) ? fits[nth] : nothing
end

"The words of the heading on line `i`, without its #s and without the name of its block"
heading_words(b::Buffer, i::Int) = begin
  text = rest(b.lines[i], kinds(b)[i].prefix)
  block_id(text) === nothing ? text : rstrip(text[1:prevind(text, findlast(==('^'), text))])
end

"The heading on line `i` and the lines under it, up to the next heading that's as big or bigger, without the empty lines at the end"
heading_lines(b::Buffer, i::Int) = begin
  ks, n = kinds(b), length(b.lines)
  t = i
  while t < n && !(ks[t+1].kind == Kind.heading && ks[t+1].level <= ks[i].level); t += 1 end
  while t > i && isempty(strip(b.lines[t])); t -= 1 end
  (i, t)
end

"What line `i` shows when it holds a link to a part of another page. It's the `n`th such line of the page."
transclusion_item(e, i, n) = begin
  v = get!(Transclusion, e.nodes, (:part, e.buf.path, n))
  own!(node!(Document, e, :document), v)
  v.line = i
  v.folded = folded_line(e.buf.lines[i])
  show_part!(v, e, String(strip(match(TRANSCLUSION, e.buf.lines[i])[1])))
  Live(v, part_tall(v) + 2LIVE_GAP)
end

"How tall a part of another page is on the page that shows it, with the room over it for its button"
part_tall(v::Transclusion) = (isempty(v.note) && !v.loading) ? PART_TAB + v.tall : v.tall

"""
Find the part that `target`, like "Ideas#Plans", names, and lay out its lines
for the page of `e`. While the part's editor has the keyboard, the part keeps
the lines that it has, with the lines that typing adds, so a heading that's
being renamed doesn't make it go.
"""
show_part!(v::Transclusion, e, target::String) = begin
  v.target = target
  name, part = occursin('#', target) ? String.(split(target, '#', limit=2)) : (target, "")
  name = String(strip(name))
  path = if isempty(name)
    e.buf.path
  else
    pslot = (:part_path, e.buf.path, name)
    phit = get(e.flows, pslot, nothing)
    now = time()
    cached_path = if phit isa Tuple && (phit[2] == e.buf.version && (now - phit[3] < 2.0 || (!isempty(phit[1]) && isfile(stat_of(phit[1])))))
      phit[1]::String
    else
      nothing
    end
    if cached_path !== nothing && (!page_async(e) || haskey(e.buffers, cached_path))
      cached_path
    elseif page_async(e)
      dir = docdir(e)
      root = project_root(dir)
      ignored = Folders.ignored()
      reader = PAGE_READER[]
      slot = calc_slot!(e, (:transclude_async, e.buf.path, name))
      # Expire negative (missing-target) cache entries after 2s so newly created targets are found like sync mode,
      # and re-read if a previously installed buffer was evicted from `e.buffers`.
      lock(slot.lock) do
        if slot.has_done && slot.done_val isa Tuple && length(slot.done_val) == 3
          dp, dbuf, dts = slot.done_val
          if (dbuf === nothing && (now - (dts::Float64)) >= 2.0) || (dbuf === true && !haskey(e.buffers, dp))
            slot.has_done = false
            slot.done_key = nothing
          end
        end
      end
      key = (e.buf.path, name, dir, root)
      val, _ = calc_run!(slot, key, () -> begin
        p = wiki_resolve(dir, name; root, ignored)
        buf = if isfile(stat_of(p)) && ismarkdown(p)
          b = reader(p)
          b isa Buffer && kinds(b)
          b
        else
          nothing
        end
        (p, buf, time())
      end, e; fallback=() -> :loading, same=(was, now) -> was isa Tuple && was[2] === now[2] === nothing && was[1] == now[1])   # it's still not there
      if val === :loading
        v.loading = true
        v.note = ""
        v.tall = 56px
        return v
      end
      p, buf, ts = val::Tuple{String,Any,Float64}
      e.flows[pslot] = (p, e.buf.version, now)
      if buf isa Buffer
        haskey(e.buffers, p) || (e.buffers[p] = buf)
        # Drop the Buffer reference from CalcSlot once installed so closed buffers aren't pinned forever
        lock(slot.lock) do
          if slot.has_done && slot.done_val isa Tuple && length(slot.done_val) == 3 && slot.done_val[2] === buf
            slot.done_val = (p, true, ts)
          end
        end
      end
      p
    else
      p = wiki_path(e, name)
      e.flows[pslot] = (p, e.buf.version, now)
      p
    end
  end
  v.loading = false
  shown = isempty(name) ? title(path) : name
  note(words) = (v.note = words; v.tall = PART_NOTE_H; v)
  isfile(stat_of(path)) || return note("There's no page called $shown")
  ismarkdown(path) || return note("Only a page of Markdown can show a part of itself here")
  path in host_paths(e) && return note("A page can't show a part of itself")
  length(host_paths(e)) >= DEEPEST_PART && return note("Parts of pages show inside each other too deeply to show $shown here")
  if v.sub === nothing || v.path != path
    v.sub = part_editor(v, e, path)
  end
  v.path = path
  sub = v.sub
  b = sub.buf
  refresh!(b)   # a change that something else made to the other page's file shows here too
  w = window_of(e)
  typing = w !== nothing && w.focus === sub
  lines = state_of(sub, PartLines)
  kept = lines.kept
  span = if typing && kept !== nothing
    # Every change while it types is in the part, so its last line moves down as lines are added
    (s, t), had = kept
    s <= length(b.lines) ? (s, clamp(t + length(b.lines) - had, s, length(b.lines))) : nothing
  else
    sslot = (:part_span, part)
    shit = get(sub.flows, sslot, nothing)
    if shit isa Tuple && shit[1] == b.version
      shit[2]
    else
      sp = transclusion_lines(b, part)
      sub.flows[sslot] = (b.version, sp)
      sp
    end
  end
  span === nothing && return note("$shown has no $(isempty(part) ? "lines" : part)")
  v.note = ""
  span!(sub, span)
  lines.kept = (span, length(b.lines))
  # A collapsed part shows one line, so its lines aren't laid out
  v.folded && (v.tall = FOLDED_H; return v)
  # While no part of this page has the other page's caret, every line of the part shows as it reads
  (w !== nothing && w.focus isa Editor && w.focus.buf === b) || (b.reading = true; sub.plain = false)
  follow_host!(sub, e)
  layout!(sub, e.width)
  v.tall = isempty(sub.layout) ? 0px : lowest(sub, sub.layout)
  typing && sub.reveal && keep_shown!(v, e)
  v
end

"The lines that a part of another page showed in the last frame, kept in the part's editor"
@def mutable struct PartLines
  kept::Union{Nothing,Tuple} = nothing   # the first and the last line of the part, and how many lines its page had then
end

"An editor of the page at `path`, for the part of it that `v` shows on the page of `e`. It edits the lines that the window has open for that page."
part_editor(v::Transclusion, e, path) = begin
  sub = small_editor(v, get!(() -> load(path), e.buffers, path))
  sub.buffers = e.buffers
  host!(sub, e)
  sub
end

"The choices of its page that the text of a small editor was last laid out with"
@def mutable struct HostStyle
  key::Union{Nothing,Tuple} = nothing   # the page's theme, look, fonts, weights and sizes, or nothing before the first layout
end

"Give the editor of a part the choices of the editor of the page that shows it: its colours, font, text size and keys"
follow_host!(sub, e) = begin
  # FOLLOWED has the settings. The look of a blog's page and the window's size are no settings, and the part has those too.
  for f in (FOLLOWED..., :look, :size)
    setfield!(sub, f, getfield(e, f))
  end
  # The part has the colours that the page has, which can be its folder's own: see "a folder's own theme"
  state_of(sub, ShownTheme).over = theme_shown(e)
  # Text that was laid out in another font or at another size is laid out again
  key = (theme_shown(e), e.look, e.font, e.weight, e.zoom, e.code_scale, e.code_font, e.code_weight)
  style = state_of(sub, HostStyle)
  style.key == key || (style.key = key; empty!(sub.flows))
  sub
end

"The part of another page whose caret the window's page scrolls to, once the page is laid out"
@def mutable struct PartToShow
  place::Union{Nothing,Tuple} = nothing   # the line of the page that the part is on, and the top and the height of the caret's line in the part. Nothing when no part asks.
end

"Scroll the page of `e` so that the caret of the part that `v` shows is in the window"
keep_shown!(v::Transclusion, e) = begin
  sub = v.sub
  sub.reveal = false
  b = sub.buf
  it = item(sub, b.caret[1])
  top, high = it.top, it.tall
  if it.content isa Flow
    k, _ = spot(it.content, b.caret[2])
    top, high = it.top + line_top(it.content, k), it.content.lines[k].high
  end
  # The page's own layout isn't done, so the place of the part on it is found after it is
  state_of(e, PartToShow).place = (v.line, top, high)
end

"Scroll the window's page to the caret of a part of another page that it shows, once the page is laid out"
reveal_part!(e) = begin
  shows = state_of(e, PartToShow)
  kept = shows.place
  shows.place = nothing
  (kept === nothing || isempty(e.layout)) && return
  line, top, high = kept
  at = item(e, line).top + LIVE_GAP + PART_TAB + top
  scroll_into_view!(e.scroll, PAGE_TOP + at - 30px, PAGE_TOP + at + high + 40px)
end

describe(v::Transclusion) = begin
  if v.loading
    name = occursin('#', v.target) ? strip(split(v.target, '#', limit=2)[1]) : strip(v.target)
    shown = isempty(name) ? title(v.path) : String(name)
    return Box(width(grow=grow), height(v.tall), LoadingBox(label="Loading $shown…", tall=v.tall))
  end
  isempty(v.note) || return Row(width(grow=grow), height(v.tall), Alignment.Center, child_gap=6px,
    Icon("link-45deg", size=14px, color=colours.faint), Box(label(v.note, 13px, color=colours.dim)))
  v.folded && return Box(width(grow=grow), height(part_tall(v)), Alignment.Start, padding(PART_TAB, 0px, 0px, 0px), folded_row(v))
  Box(width(grow=grow), height(part_tall(v)), Alignment.Start, padding(PART_TAB, 0px, 0px, 0px), node!(Document, v.sub, :document))
end

"What a collapsed part shows: the name of its page, and the name of the part after it"
folded_row(v::Transclusion) = begin
  part = occursin('#', v.target) ? lstrip(strip(split(v.target, '#', limit=2)[2]), '^') : ""
  Row(width(grow=grow), height(FOLDED_H), Alignment.Center, child_gap=6px, clip=true,
    Icon("file-earmark-text", size=13px, color=colours.dim), Box(label(title(v.path), 13px)),
    (isempty(part) ? () : (Icon("chevron-right", size=9px, color=colours.faint), Box(label(String(part), 13px, color=colours.dim))))...)
end

"True when the line `line`, which shows a part of another page, says that the part is collapsed: ![[Ideas#Plans|collapsed]]"
folded_line(line::AbstractString) = begin
  m = match(r"\|([^\]]*)\]\]\s*$", line)
  m !== nothing && any(w -> lowercase(w) == "collapsed", split(m[1], r"[\s,]+"))
end

"The line `line`, which shows a part of another page, with the word that collapses the part, or without it"
with_folded(line::AbstractString, folded::Bool) = begin
  m = match(r"^(.*?)(?:\|([^\]]*))?(\]\]\s*)$", line)
  m === nothing && return String(line)
  words = filter(w -> !isempty(w) && lowercase(w) != "collapsed", split(something(m[2], ""), r"\s+"))
  folded && push!(words, "collapsed")
  string(m[1], isempty(words) ? "" : "|" * join(words, ' '), m[3])
end

"""
Collapse the part that `v` shows to one line, or show all of it again, by
writing the word collapsed in its link or taking the word out. The keyboard
leaves a part that collapses.
"""
fold_part!(v::Transclusion, folded::Bool) = begin
  e = editor(v)
  b = e.buf
  line = b.lines[v.line]
  occursin(TRANSCLUSION, line) || return v
  sub = v.sub
  w = window_of(e)
  folded && sub !== nothing && w !== nothing && w.focus === sub && leave_part!(sub)
  now = with_folded(line, folded)
  now == line && return v
  caret, anchor = b.caret, b.anchor
  edit!(b, (v.line, 0), line_end(b, v.line), now)
  b.caret, b.anchor = caret, anchor
  v.folded = folded
  touch!(e)
  v
end

# The buttons beside the part's top right corner: one opens the other page at the part, one collapses the part
corner_buttons(v::Transclusion) = isempty(v.note) && !v.loading ? (
  corner_button!(v, :open, :open, icon="arrow-up-right", tip="Open $(title(v.path))"),
  corner_button!(v, :fold, :fold, icon=v.folded ? "chevron-down" : "chevron-up",
                 tip=v.folded ? "Show all of the part" : "Collapse to one line")) : ()

act!(v::Transclusion, action::Symbol, w) = begin
  action == :open && open_part!(v)
  action == :fold && fold_part!(v, !v.folded)
  handled
end

# The buttons go beside the line round the part, not over it
corner_room(v::Transclusion, r) = begin
  (isempty(v.note) && !v.loading) || return r
  x, y, wide, high = ring_room(num(r.left), num(r.top), num(r.width), num(r.height))
  (left=convert(px, x), top=convert(px, y), width=convert(px, wide), height=convert(px, high))
end

"""
Where the line round a part of another page goes, from its room (left, top,
width, height): out from its text at the sides, and into the gaps over and
under it, so that its text has room inside the line.
"""
ring_room(x, y, w, h) = (x - RING_OUT, y + num(PART_TAB) - num(LIVE_GAP) + 2, w + 2RING_OUT, h - num(PART_TAB) + 2num(LIVE_GAP) - 4)

# While the part is selected, the marks at its corners go on the corners of that line
pick_room(v::Transclusion, room) = isempty(v.note) && !v.loading && (r = rect(v)) !== nothing ? ring_room(num(r.left), num(r.top), num(r.width), num(r.height)) : room

"Draw a line round a part of another page while the mouse is over it or over its buttons, while it has the keyboard, and always while it's collapsed"
draw(ctx, size, ui::ConcreteRect, v::Transclusion) = begin
  (isempty(v.note) && !v.loading) || return
  w = window_of(v)
  on = w !== nothing && w.focus === v.sub
  (on || v.folded || ishovered(v) || any(ishovered, values(v.parts))) || return
  round_box(ctx, ring_room(num(ui.left), num(ui.top), num(ui.width), num(ui.height))..., 8.0,
            line=on ? tint(colours.accent, 0.75) : colours.line, wide=on ? 1.5 : 1.0)
end

# A click in the part's text is for its editor, which puts the caret there. A click that the part's editor didn't take,
# like one on the room round its text, puts this page's caret on the part as a whole.
# A collapsed part has no text, so a click on it is this page's.
onkey(v::Transclusion, ev::KeyPress{Keys.mouse_left}) =
  (w = ev.window; !v.loading && !v.folded && v.sub !== nothing && (w.focus === v.sub || only_held(w, Keys.opt)) ? handled : click_page!(v, ev))
# A key that the part's editor had is done with: it isn't for this page too
onkey(::Transclusion, ::KeyPress) = handled
onmouse(::Transclusion, ::MouseMove) = handled

describe(c::LiveCover) = Box(width(grow=grow), height(c.tall))
onkey(::LiveCover, ::KeyPress{Keys.mouse_left}) = handled
onmouse(::LiveCover, ::MouseMove) = handled
cursor(::LiveCover) = :arrow

"What covers the live block that `it` shows in the part of another page that `e` edits"
live_cover(e, it::Item) = (c = node!(LiveCover, e, (:cover, it.first)); c.tall = it.content.tall - 2LIVE_GAP; c)

"Show the page that `v` shows a part of, with the part's first line near the top of the window"
open_part!(v::Transclusion) = begin
  top = top_editor(editor(v))
  s = v.sub === nothing ? 1 : something(ties(v.sub).span, (1, 1))[1]
  open!(top, v.path)
  show_line!(top, s)
  hold!(top, s, 24px - PAGE_TOP)
  top
end

"""
Give the keyboard to the part that `v` shows, with its caret at the start of
the part's first line, or at `at` in the other page's lines. A part that's
collapsed shows all of itself instead, and the keyboard stays where it is.
"""
enter_shown!(v::Transclusion, at=nothing) = begin
  sub = v.sub
  (sub === nothing || !isempty(v.note) || v.loading) && return nothing
  v.folded && return (fold_part!(v, false); nothing)
  b = sub.buf
  s, t = shown_span(sub)
  b.reading = false
  b.caret = b.anchor = settle(b, something(at, (s, 0)), 1)
  confine!(sub)
  focus(sub)
  touch!(sub)
  sub
end

"""
Give the keyboard back to the page that shows the part that `e` edits. Its
caret goes onto the part as a whole, or with `by` of -1 or 1 on to the line
over the part or under it.
"""
leave_part!(e, by::Int=0) = begin
  host = hosted(e)
  v = owner_of(e)
  e.buf.reading = true
  e.plain = false
  hb = host.buf
  hb.caret = hb.anchor = (v.line, 0)
  focus(host)
  touch!(host)
  w = window_of(host)
  by == 0 || w === nothing || run!(host, w, by < 0 ? :up : :down)
  host
end

"Commands for the window that leave the keyboard in the part of another page that has it"
const KEEP_PART = (:save, :bigger, :smaller, :usual_size, :full_screen, :inspector, :sidebar, :hidden_files, :settings, :commands)

"""
What a key does in a part of another page before the part's editor does what
it does with a key: `handled` when the key is done with, or :text when it's
the editor's. A command for the window runs in the window's own page. ⌘E
shows the part's lines as they're written.
"""
owner_key!(::Transclusion, e, w, K, command, select) = begin
  b = e.buf
  s, t = shown_span(e)
  kind = command === nothing ? :none : COMMANDS[command].kind
  # Escape steps back from what ⌘A selected in the part, and then it leaves the part
  K == Keys.escape && unmodified(w) && return (select_less!(e) || leave_part!(e); handled)
  if command == :plain
    e.plain = !e.plain
    return handled
  end
  if kind == :window || command in (:find, :find_next, :find_last)
    if !(command in KEEP_PART)
      f = e
      while hosted(f) !== nothing; f = leave_part!(f) end
    end
    run!(top_editor(e), w, command, select)
    return handled
  end
  # ↑ on the first line and ↓ on the last go on to the page that shows the part
  if command in (:up, :down) && !select && isempty(others(b))
    by = command == :up ? -1 : 1
    p = vertical(e, by)
    (p[1] < s || p[1] > t || p == b.caret) && return (leave_part!(e, by); handled)
  end
  # A key that would join the part's first line to the line over it, or its last line to the line under it, does nothing
  if !selecting(b) && ((command in (:erase_back, :erase_word_back, :erase_line_start) && b.caret == (s, 0)) ||
                       (command in (:erase, :erase_word) && b.caret == line_end(b, t)))
    return handled
  end
  # A live block in the part is only shown: the caret can be on it as a whole, and nothing changes it
  picked(b) !== nothing && (K == Keys.enter || kind in (:edit, :type)) ? handled : :text
end

"""
Copy a link that shows the block at the caret in another page, like
![[Ideas#^prices]]. A block without a name gets one from its first words: at
the end of its last line, or on a line under a list, a table or a code block.
"""
copy_link_to_block!(e) = begin
  link = block_link!(e)
  link === nothing && return nothing
  Pasteboard.set_text!(link)
  say_result!(e, "Copied $link")
  link
end
add_command!(copy_link_to_block!, title="Copy a link that shows the block at the caret in another page, like ![[Ideas#^prices]]", kind=:edit)
works_here(e, ::Val{:copy_link_to_block}) = e.buf.view == :markdown && !readonly(e.buf)

"The link that shows the block at the caret in another page, as `copy_link_to_block!` makes it, or nothing. The block gets a name if it has none."
block_link!(e) = begin
  b = e.buf
  (b.view == :markdown && !readonly(b) && !b.fixed && isfile(b.path)) || return nothing
  i = b.caret[1]
  found = transclusion_blocks(b)
  at = findfirst(x -> x[3] <= i <= x[4], found)
  at === nothing && return nothing
  _, _, s, t = found[at]
  # A heading's link shows the lines under it too
  kinds(b)[s].kind == Kind.heading && ((s, t) = heading_lines(b, s))
  name = node_name!(b, s, t)
  touch!(e)
  "![[$(title(b.path))#^$name]]"
end

"""
The block of `b` that lines `s` to `t` are the whole of, or nothing: a block
of the page, a heading with the lines under it, or an item of a list with the
lines indented under it. The front matter isn't one, and nor is a line that
already shows a part of another page.
"""
whole_node(b::Buffer, s::Int, t::Int) = begin
  (b.view == :markdown && front_matter(b.lines) < s <= t <= length(b.lines)) || return nothing
  ks = kinds(b)
  ks[s].kind == Kind.heading && return heading_lines(b, s) == (s, t) ? (s, t) : nothing
  found = transclusion_blocks(b)
  at = findfirst(x -> x[3] <= s <= x[4], found)
  at === nothing && return nothing
  kind, _, from, to = found[at]
  (kind == "picture" && transcludes(b, s)) && return nothing
  from == s && to == t && return (s, t)
  kind == "list" || return nothing
  last = s
  while last < to && ks[last+1].level > ks[s].level; last += 1 end
  last == t ? (s, t) : nothing
end

"""
The name of the block of `b` from line `s` to line `t`, which a link from
another page uses, like `prices` in ![[costs#^prices]]. A block without one
gets one from the first words of its first line: at the end of the line of a heading or an item
of a list, at the end of a paragraph's last line, or on a line under anything
else. The caret stays where it was in the text.
"""
node_name!(b::Buffer, s::Int, t::Int) = begin
  ks = kinds(b)
  found = transclusion_blocks(b)
  at = findfirst(x -> x[3] == s, found)
  kind, lang = at === nothing ? ("item", "") : found[at][1:2]
  ks[s].kind == Kind.heading && (kind = "heading")
  kind == "list" && found[at][4] != t && (kind = "item")
  ends = kind in ("heading", "item") ? s : kind == "paragraph" ? t : 0
  name = ends > 0 ? block_id(b.lines[ends]) : nothing
  # A name on a line under the block names it too, but not a heading's lines or an item's: that's the name of their last block
  under = kind in ("heading", "item") || t == length(b.lines) || !only_id(b.lines[t+1]) ? nothing : block_id(b.lines[t+1])
  name = something(name, under, Some(nothing))
  name === nothing || return name
  words = kind in ("code", "block") ? [isempty(lang) ? "code" : lang] :
          kind in ("table", "picture") ? [kind] :
          first(split(lowercase(replace(b.lines[s], r"[^\p{L}\p{N}\s]" => " "))), 4)
  words = first(filter(w -> !isempty(w) && w != "x", String.(words)), 3)
  base = isempty(words) ? kind : join(words, '-')
  taken = Set(something(block_id(l), "") for l in b.lines)
  name, k = base, 1
  while name in taken; k += 1; name = "$base-$k" end
  caret, anchor = b.caret, b.anchor
  if ends > 0
    edit!(b, line_end(b, ends), line_end(b, ends), " ^" * name)
    b.caret, b.anchor = caret, anchor
  else
    edit!(b, line_end(b, t), line_end(b, t), "\n^" * name)
    moved(p) = p[1] > t ? (p[1] + 1, p[2]) : p
    b.caret, b.anchor = moved(caret), moved(anchor)
  end
  name
end
