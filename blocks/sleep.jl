# Blocks that sleep behind a picture of themselves
#
# Some blocks cost a lot to start: a board that tscircuit compiles, a design
# that SolidCraft opens. A page with a few of them took many seconds to show
# what they make, and its sums that use what they give waited all that time.
#
# So once such a block has made what it shows, Ladder keeps a picture of it, and
# a note of what it gave the page: its names, like a board's `bom`, and its
# tables. Both go into Ladder's cache folder, under the page, the block's
# language and its place among the page's blocks in that language. When the
# page opens again, the block shows the picture in its first frame and gives
# the page the names and the tables of the note, and its program doesn't start.
#
# A block that wasn't on the screen has a note with no picture. When its page
# opens again, the page has its names and tables at once, and the block starts
# when you scroll to it.
#
# A sleeping block wakes, and its program starts, when:
#
# - you click it, or scroll to it when it has no picture
# - the code of an agent beside the page asks for the page's parts: see
#   `wake_parts!` in agent/session.jl
# - its lines change, or a file that it shows or reads changes
# - a name of the page that it reads gets another value, as a design's
#   parameter does when a sum over it changes
# - the window shows another theme, for which the picture is wrong
#
# Its picture stays, with a card at its top right that says "Loading", until
# the block that woke is ready. Then the block shows itself. Until then the
# page has the names of the note, so the steps under it don't wait for a block
# that only woke to be clicked. A block that woke for a change gives the page
# nothing of the note: what it gave no longer holds, so the steps that use it
# wait as they did.
#
# The note also keeps how the block was seen, that its lines don't say, as
# `block_state` gives it: where a design's eye was, which side of a board
# showed and how near. The view that wakes takes it first, so it looks as its
# picture did.
#
# The setting "Start boards and designs" says when a sleeping block starts:
# when you use it, or at once. At once, the picture and the names of the note
# still show in the first frame, and the block starts behind its picture.
#
# A block says it costs a lot to start with `block_costly`. Only a page that
# runs from the top down, in a window on the screen, has sleeping blocks: see
# code/page_run.jl. Tests, printing and a page that another page shows start
# each block as before.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" px Box Stack Row Text Alignment padding radius border background shadow Image width height SemanticUI ConcreteRect GeometricUI describe draw rect handled cursor redraw_in! ishovered window_of forget_image!
@use "github.com/jkroso/UI.jl/Interface/abstract" paint_key
@use Skia
@use SHA: sha1
@use Colors: RGBA
@use "github.com/jkroso/JSON.jl" => JSON
@use "../app/facts" caches_dir
@use "../base" exports...

export SleepView, Sleeper, SLEEP_FOLDER, BLOCK_STARTS, start_name, start_named, blocks_start!,
       sleeper, answering, given_names, given_version, block_waits_now, will_give_now, takes_now, take_now!,
       follow_now!, tables_now!, sleepers_tick!, snap_blocks!, snaps_waiting, wake!, note_path, read_note, picture_look, print_of, file_stamp, Note

# --- the setting ------------------------------------------------------------------------------------

"When a block that sleeps starts, and the settings page's name for each choice"
const BLOCK_STARTS = [:on_use => "When I use them", :at_once => "At once"]

"The settings page's name for when sleeping blocks start"
start_name(how) = something(get(Dict(BLOCK_STARTS), how, nothing), last(first(BLOCK_STARTS)))

"When sleeping blocks start, from its name on the settings page"
start_named(name) = (i = findfirst(p -> last(p) == name, BLOCK_STARTS); i === nothing ? :on_use : first(BLOCK_STARTS[i]))

"Say when the blocks that sleep behind a picture start: `:on_use` or `:at_once`"
blocks_start!(e, how::Symbol) = (how in first.(BLOCK_STARTS) && (e.blocks_start = how); save_settings!(e); rerun!(e, :blocks_start); e)

# --- the notes in the cache folder ----------------------------------------------------------------

"A folder for the notes and pictures, in place of Ladder's cache folder. A test names one of its own."
const SLEEP_FOLDER = Ref("")

sleep_folder() = isempty(SLEEP_FOLDER[]) ? joinpath(caches_dir(), "blocks") : SLEEP_FOLDER[]

"The most notes that the folder keeps. The oldest go first, with their pictures."
const MOST = 400

"Bump this when what a picture shows changes for all blocks, so that no old picture shows"
const NOTE_VERSION = 1

"The theme, look and zoom of the page of `e`: a picture made in one isn't right in another"
picture_look(e) = string(look_key(e), ":", e.look, ":", e.zoom)

"Where the note is of the `n`th block in `lang` of the page at `path`, as the page looks in `look`"
note_path(path, lang, n, look) = joinpath(sleep_folder(), bytes2hex(sha1(join((abspath(path), lang, n, look, NOTE_VERSION), '|'))) * ".json")

"What a block gave its page and what its picture holds, as the cache folder keeps it"
@def mutable struct Note
  lines::Vector{String} = String[]
  files::Vector{Tuple{String,Float64,Int}} = Tuple{String,Float64,Int}[]   # each file it showed or read, with its change time and size
  takes::Vector{String} = String[]                                          # the names it takes from the page, as `block_takes` says
  reads::Vector{Tuple{String,String}} = Tuple{String,String}[]              # the names of the page it reads, with a print of each value
  names::Vector{Tuple{String,String}} = Tuple{String,String}[]              # what it gave the page, as `block_names` gives it
  tables::Vector{NamedTuple} = NamedTuple[]                                 # its tables, each with `under`, `rows`, `headed`, `ranged`
  picture::String = ""                                                      # the whole path of its picture, or "" for a block that wasn't on the screen
  wide::Float64 = 0.0                                                       # how wide and tall it was, in points
  high::Float64 = 0.0
  state::Dict{String,Any} = Dict{String,Any}()                              # how it was seen, as `block_state` gave it
end

"How the view `v` is seen, as `block_state` gives it, for a note"
state_of(v) = (x = in_latest(block_state, v); x isa AbstractDict ? Dict{String,Any}(String(k) => y for (k, y) in x) : Dict{String,Any}())

"A file's change time and size, or zeros when it isn't there"
file_stamp(f) = (s = stat(f); isfile(s) ? (Float64(s.mtime), Int(s.size)) : (0.0, 0))

"True when each file of `note` is as it was when the note was made"
files_same(note::Note) = all(((f, t, n),) -> file_stamp(f) == (t, n), note.files)

"A short print of `x` that's the same when it is: what a note keeps of a value of the page"
print_of(x) = (s = repr(x); length(s) <= 64 ? s : bytes2hex(sha1(s)))

"The note at `file`, or nothing when it isn't there or can't be read"
read_note(file) = begin
  isfile(file) || return nothing
  d = try JSON.parse_json(read(file, String), JSON.Object) catch; nothing end
  d isa AbstractDict || return nothing
  try
    twos(x) = Tuple{String,String}[(String(p[1]), String(p[2])) for p in x]
    Note(lines = String.(d["lines"]),
         files = Tuple{String,Float64,Int}[(String(f[1]), Float64(f[2]), Int(f[3])) for f in d["files"]],
         takes = String.(d["takes"]),
         reads = twos(d["reads"]),
         names = twos(d["names"]),
         tables = NamedTuple[(under=String(t["under"]), rows=Vector{String}[String.(r) for r in t["rows"]],
                              headed=Bool(t["headed"]), ranged=Bool(t["ranged"])) for t in d["tables"]],
         picture = isempty(d["picture"]) ? "" : joinpath(sleep_folder(), String(d["picture"])),
         wide = Float64(d["wide"]), high = Float64(d["high"]),
         state = (x = get(d, "state", nothing); x isa AbstractDict ? Dict{String,Any}(String(k) => y for (k, y) in x) : Dict{String,Any}()))
  catch
    nothing
  end
end

"The text of `note` for its file"
note_text(note::Note) = JSON.json(Dict(
  "lines" => note.lines,
  "files" => [[f, t, n] for (f, t, n) in note.files],
  "takes" => note.takes,
  "reads" => [[a, b] for (a, b) in note.reads],
  "names" => [[a, b] for (a, b) in note.names],
  "tables" => [Dict("under" => t.under, "rows" => t.rows, "headed" => t.headed, "ranged" => t.ranged) for t in note.tables],
  "picture" => basename(note.picture),
  "wide" => note.wide, "high" => note.high,
  "state" => note.state))

"Only one task writes to the folder at a time"
const WRITING = ReentrantLock()

"Write `note` to `file`, and its picture's PNG bytes beside it. The picture that the note had before goes."
write_note!(file, note::Note, png::Vector{UInt8}) = lock(WRITING) do
  mkpath(sleep_folder())
  old = read_note(file)
  isempty(note.picture) || write(note.picture, png)
  tmp = file * ".tmp"
  write(tmp, note_text(note))
  mv(tmp, file; force=true)
  old === nothing || isempty(old.picture) || old.picture == note.picture || rm(old.picture; force=true)
  rand() < 0.05 && trim!()
  nothing
end

"Take the oldest notes out of the folder, with their pictures, so that it keeps `MOST` at most"
trim!() = begin
  notes = filter(f -> endswith(f, ".json"), readdir(sleep_folder(); join=true))
  length(notes) <= MOST && return
  sort!(notes, by=mtime)
  for f in notes[1:end-MOST]
    n = read_note(f)
    n === nothing || isempty(n.picture) || rm(n.picture; force=true)
    rm(f; force=true)
  end
end

# --- a block that sleeps --------------------------------------------------------------------------

"""
The picture of a block that sleeps, in the place of the block. While the block
wakes, its own view is made under the picture.
"""
@def mutable struct SleepView <: SemanticUI
  picture::String = ""
  tall::px = 0px
  waking::Bool = false
  live::Any = nothing        # the node of the block's own view, while it wakes
  of::Any = nothing          # its Sleeper
end

"""
A block of a page that shows a picture of itself, and gives the page what its
note says, while its own view isn't made or isn't ready
"""
@def mutable struct Sleeper
  lang::String = ""
  n::Int = 0
  path::String = ""
  note::Note = Note()
  look::String = ""
  wake::Symbol = :none        # why it woke: :none while it sleeps, :click, :look, :start, :agent or :change
  woke::Float64 = 0.0         # when it woke
  answers::Bool = true        # the note, and not the block's view, gives the page its names and tables
  values::Any = nothing       # what the page's run gave it last, for its view when it's made
  gave::Bool = false          # its view has had those values
  ready_at::Float64 = 0.0     # since when its view has been ready
  restored::Bool = false      # its view has taken the state of the note
  checked::Float64 = 0.0      # when its files were last looked at
  version::UInt = UInt(0)     # what `block_names_version` says while it answers
  view::SleepView = SleepView()
end

sleep_key(lang, path, n) = (:asleep, String(lang), String(path), n)

"The sleeper of the `n`th block in `lang` of the page of `e`, or nothing"
sleeper(e, lang, n) = (s = get(e.nodes, sleep_key(lang, e.buf.path, n), nothing); s isa Sleeper ? s : nothing)

"The sleeper that gives the page what the `n`th block in `lang` of `e` gives, or nothing when the block's own view does"
answering(e, lang, n) = (s = sleeper(e, lang, n); s !== nothing && s.answers ? s : nothing)

"The view of the `n`th block in `lang` of `e`, when it's made"
live_view(e, lang, n) = get(e.nodes, (:block, String(lang), e.buf.path, n), nothing)

"""
A sleeper for the block in `lang`, from line `i` to line `t`, the `n`th in that
language of the page of `e`, when its page has a note of it that still holds.
"""
fall_asleep(e, lang, i, t, n) = begin
  in_background(e) || return nothing
  look = picture_look(e)
  file = note_path(e.buf.path, lang, n, look)
  note = read_note(file)
  note === nothing && return nothing
  note.lines == e.buf.lines[i+1:t-1] || return nothing
  (files_same(note) && (isempty(note.picture) || isfile(note.picture)) && note.wide > 0 && note.high > 0) || return nothing
  s = Sleeper(lang=String(lang), n=n, path=e.buf.path, note=note, look=look, checked=time(),
              version=hash(note.names) | UInt(1))
  s.view = SleepView(picture=note.picture, of=s)
  own!(node!(Document, e, :document), s.view)
  e.nodes[sleep_key(lang, e.buf.path, n)] = s
  # With the setting "At once", it starts now, behind its picture
  e.blocks_start == :at_once && wake!(s, :start)
  s
end

"Wake the block of `s` for the reason `why`: its view is made, behind its picture, at the next layout"
wake!(s::Sleeper, why::Symbol) = begin
  s.wake == :none || (why == :change && (s.wake = :change); return s)
  s.wake = why
  s.woke = time()
  s.view.waking = true
  redraw_in!(s.view, 0)
  s
end

"Forget the sleepers of the page at `path`, and their pictures, as its tab closes"
forget_sleepers!(e::Editor, path) = begin
  for k in collect(keys(e.nodes))
    (k isa Tuple && length(k) == 4 && k[1] === :asleep && k[3] == path) || continue
    s = pop!(e.nodes, k)
    s isa Sleeper && !isempty(s.note.picture) && try forget_image!(s.note.picture) catch end
  end
  nothing
end

"""
What the page shows in the place of the `n`th block in `lang`, from line `i`
to `t`: its picture while it sleeps, its own view under its picture while it
wakes, or nothing for its own view alone.
"""
sleeping_item(e::Editor, lang::AbstractString, i::Int, t::Int, n::Int) = begin
  s = sleeper(e, lang, n)
  if s === nothing
    # A block whose view is made stays awake until its page closes
    live_view(e, lang, n) === nothing || return nothing
    s = fall_asleep(e, lang, i, t, n)
    s === nothing && return nothing
  end
  s.wake == :none && s.note.lines != e.buf.lines[i+1:t-1] && wake!(s, :change)
  # It's as wide as the page's text is now, and as tall as the picture's shape makes it
  s.view.tall = px(round(num(e.width) * s.note.high / s.note.wide))
  s.wake == :none && return Live(s.view, s.view.tall + 2LIVE_GAP)
  # Its view is made, and laid out under the picture, until it's ready. The picture stays the part of the page,
  # so a click on it selects the block, and the block looks selected as it did.
  live -> (s.view.live = live.node; Live(s.view, s.view.tall + 2LIVE_GAP, live.left))
end

describe(s::SleepView) = begin
  picture = isempty(s.picture) ? () : (Image(s.picture, width(grow=grow), height(grow=grow)),)
  s.waking || return Box(width(grow=grow), height(s.tall), picture...)
  redraw_in!(s, 1 / 30)   # the ring of its card turns, and the page looks whether the block is ready
  live = s.live === nothing ? () : (s.live,)
  Box(width(grow=grow), height(s.tall), clip=true,
    Stack(width(grow=grow), height(grow=grow), live..., Box(width(grow=grow), height(grow=grow), picture...),
      # A Box puts its child at one alignment both ways, so a Row puts the card at the top right
      Row(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.End, padding(LOADING_INSET), loading_card())))
end

"A sleeping block is a card when it's selected, as most blocks that sleep are when they're awake: see `pick_look`"
pick_look(::SleepView, high) = :shadow

block_deferred(s::SleepView) = s.live !== nothing && in_latest(block_deferred, s.live)

"""
How far the card that says a block is loading is from the block's top and right
edges. It's as near as a block's own button in that corner, like a board's
share button, and taller, so it covers the button and not half of it.
"""
const LOADING_INSET = 7px

"The card at the top right of a block that wakes, which says that the picture will give way to the block"
loading_card() =
  Box(padding(12px, 12px, 12px, 10px), radius(8px), border(1px, :solid, colours.line), background(colours.float),
      shadow(0, 2, 8, RGBA(0, 0, 0, 0.18)),
    Row(Alignment.Center, child_gap=8px, LoadingRing(), Box(Text("Loading", size=13px, family=SANS, color=colours.ink))))

"The ring that turns in the card of a block that wakes"
@def mutable struct LoadingRing <: SemanticUI
  size::px = 14px
end

describe(r::LoadingRing) = Box(width(r.size), height(r.size))

cursor(::SleepView) = :arrow

"A click on a sleeping block wakes it. Its view takes clicks once it's ready."
onkey(s::SleepView, ::KeyPress{Keys.mouse_left}) = (s.of isa Sleeper && wake!(s.of, :click); handled)
onkey(s::SleepView, ::KeyRelease{Keys.mouse_left}) = handled

"How long the ring of a waking block takes to go round once"
const SPIN_TURN = 0.9

# A faint ring, with a quarter of it in the accent colour that goes round once in `SPIN_TURN` seconds
draw(ctx, size, ui::ConcreteRect, ::LoadingRing) = begin
  wide = 2.0
  r = Float32((min(num(ui.width), num(ui.height)) - wide) / 2)
  x, y = Float32(num(ui.left) + num(ui.width) / 2), Float32(num(ui.top) + num(ui.height) / 2)
  ring = ink(RGBA(colours.dim, 0.3), wide)
  Skia.sk_canvas_draw_circle(ctx, x, y, r, ring)
  Skia.sk_paint_delete(ring)
  oval = Ref(Skia.sk_rect_t(x - r, y - r, x + r, y + r))
  arc = ink(colours.accent, wide)
  Skia.sk_canvas_draw_arc(ctx, oval, Float32(360 * mod(time(), SPIN_TURN) / SPIN_TURN), 90f0, false, arc)
  Skia.sk_paint_delete(arc)
end

"True for a sleeping block with no picture, which starts as you scroll to it"
starts_on_sight(s::SleepView) = isempty(s.picture) && s.of isa Sleeper && s.of.wake == :none

# A sleeping block paints nothing of its own, so its picture isn't painted again on each frame. One that starts on
# sight is, so that its `draw` runs as soon as it's on the screen.
paint_key(s::SleepView, ui) = starts_on_sight(s) ? :always : :none

draw(ctx, size, ui::ConcreteRect, s::SleepView) = (starts_on_sight(s) && wake!(s.of, :start); nothing)

# --- what the page asks of a block ----------------------------------------------------------------
#
# code/page_run.jl and code/givers.jl ask a block for its names and its tables
# through these, so that a sleeping block answers with its note.

given_names(e, lang, T, lines, n) = (s = answering(e, lang, n); s === nothing ? in_latest(block_names, T, e, lines, n) : s.note.names)

given_version(e, lang, T, n) = (s = answering(e, lang, n); s === nothing ? in_latest(block_names_version, T, e, n) : s.version)

block_waits_now(e, lang, T, n) = answering(e, lang, n) === nothing && in_latest(block_waits, T, e, n)

will_give_now(e, lang, T, n) = answering(e, lang, n) === nothing ? in_latest(block_will_give, T, e, n) : nothing

takes_now(e, lang, T, n) = (s = answering(e, lang, n); s === nothing ? in_latest(block_takes, T, e, n) : s.note.takes)

"Give the `n`th block in `lang` of `e` the page's values over it. A sleeping block keeps them for its view."
take_now!(e, lang, T, n, values) = begin
  s = sleeper(e, lang, n)
  s === nothing && return in_latest(block_take!, T, e, n, values)
  s.values = values
  # A view that's already made and initialized takes them now, even while off the screen
  if view_woke(e, lang, n)
    s.gave = true
    in_latest(block_take!, T, e, n, values)
  end
  nothing
end

follow_now!(e, lang, T, n) = (s = sleeper(e, lang, n); (s === nothing || view_woke(e, lang, n)) && in_latest(block_follow!, T, e, n); nothing)

"Push the tables of the `n`th block in `lang`, from line `i` to `t`, under the heading `under`"
tables_now!(e, lang, T, i, t, under, out) = begin
  s = answering(e, lang, block_place(e.buf, lang, i))
  s === nothing && return Base.invokelatest(block_tables!, T, e, i, t, under, out)
  for tab in s.note.tables
    called = isempty(tab.under) ? String(under) : isempty(under) ? tab.under : "$under $(tab.under)"
    push!(out, (first=i, last=t, under=called, rows=tab.rows, headed=tab.headed, ranged=tab.ranged))
  end
  nothing
end

"True when the view of the `n`th block in `lang` of `e` is made and the window has laid it out on screen"
laid_out(e, lang, n) = (v = live_view(e, lang, n); v !== nothing && window_of(v) !== nothing && rect(v) !== nothing)

"True when the waking view of the `n`th block in `lang` of `e` is made and initialized, even while off the screen"
view_woke(e, lang, n) = begin
  v = live_view(e, lang, n)
  (v === nothing || in_latest(block_deferred, v)) && return false
  s = sleeper(e, lang, n)
  s === nothing || s.view.live === v
end

"True when the view `v` of the `n`th block in `lang` of `e` shows what it's made to show"
view_ready(e, lang, n, v) = !in_latest(block_waits, BLOCKS[lang], e, n) && in_latest(block_ready, v) === true

# --- each frame -----------------------------------------------------------------------------------

"""
What the sleeping blocks of the page of `e` do in each frame, and when each
costly block that's awake has its picture taken. `values_for(names)` gives a
print of the value of each of `names` that the page's run gave it, or nothing
while the run still works on one of them. It gives back what the run has to
do: `(lang, n, :same)` for a block whose view gives what its note gave, and
`(lang, n, :again)` for one whose step has to run again.
"""
sleepers_tick!(e::Editor, busy::Bool, values_for) = begin
  out = Tuple{String,Int,Symbol}[]
  path = e.buf.path
  for k in collect(keys(e.nodes))
    (k isa Tuple && length(k) == 4 && k[1] === :asleep && k[3] == path) || continue
    s = e.nodes[k]
    s isa Sleeper || continue
    sleeper_tick!(e, s, values_for, out)
  end
  snap_check!(e, busy, values_for)
  out
end

sleeper_tick!(e, s::Sleeper, values_for, out) = begin
  if s.wake == :none
    picture_look(e) == s.look || return wake!(s, :look)
    if time() - s.checked > 1.0
      s.checked = time()
      files_same(s.note) || return wake!(s, :change)
    end
    if !isempty(s.note.reads)
      now = values_for(first.(s.note.reads))
      now === nothing || all(((n, p),) -> get(now, n, "") == p, s.note.reads) || wake!(s, :change)
    end
    return
  end
  view_woke(e, s.lang, s.n) || return
  v = live_view(e, s.lang, s.n)
  T = BLOCKS[s.lang]
  # The view is seen as its picture shows it
  s.restored || (s.restored = isempty(s.note.state) || in_latest(block_state!, v, s.note.state) === true)
  # The view takes the values that the run gave the sleeper
  if !s.gave && s.values !== nothing
    s.gave = true
    in_latest(block_take!, T, e, s.n, s.values)
  end
  if s.answers
    if s.wake == :change
      # What the note gave doesn't hold, so the block's step runs again with its view
      s.answers = false
      push!(out, (s.lang, s.n, :again))
    elseif view_ready(e, s.lang, s.n, v)
      s.answers = false
      lines = s.note.lines
      push!(out, (s.lang, s.n, in_latest(block_names, T, e, lines, s.n) == s.note.names ? :same : :again))
    end
  end
  s.answers && return
  if view_ready(e, s.lang, s.n, v)
    s.ready_at == 0 && (s.ready_at = time())
    # A moment after it's ready, so a 3D view has drawn its first picture. One that never took its state goes too, later.
    if time() - s.ready_at > (s.restored ? 0.15 : 1.0)
      delete!(e.nodes, sleep_key(s.lang, s.path, s.n))
      isempty(s.note.picture) || try forget_image!(s.note.picture) catch end
      redraw_in!(e, 0)
    else
      redraw_in!(e, 0.05)
    end
  else
    # A view that's seen as its state says can have more to make, as a board does when it shows in 3D
    s.ready_at = 0.0
  end
end

# --- the picture of a block that's awake ----------------------------------------------------------

"What a costly block that's awake had when its picture was last taken, and since when it's been as it is"
@def mutable struct Snap
  done::UInt = UInt(0)       # what the block had when its picture was last taken
  wants::UInt = UInt(0)      # what it has now
  since::Float64 = 0.0       # since when it's had that
  epoch::Int = 0             # how many times the mouse has left it
  over::Bool = false         # the mouse is over it
  pictured::UInt = UInt(0)   # what it had when its picture was last taken, as it was on the screen
end

"A picture that the page's next frame takes, and the note that goes with it"
struct SnapJob
  node::Any
  file::String
  note::Note
end

snaps(e) = get!(() -> Dict{Any,Snap}(), e.nodes, :snaps)::Dict{Any,Snap}
snaps_due(e) = get!(() -> SnapJob[], e.nodes, :snaps_due)::Vector{SnapJob}

"True when the page of `e` has a picture to take, so its next frame draws the whole page, which takes it"
snaps_waiting(e) = (jobs = get(e.nodes, :snaps_due, nothing); jobs isa Vector{SnapJob} && !isempty(jobs))

"How long a costly block has to stay as it is before its picture is taken"
const SETTLE = 0.6

"""
See which costly blocks of the page of `e` have changed since their picture
was taken, and have been ready and still for a moment, with the mouse off
them. Each one's picture is taken in the next frame: see `snap_blocks!`. A
block that isn't on the screen has its note written with no picture.
"""
snap_check!(e::Editor, busy::Bool, values_for) = begin
  in_background(e) || return
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return
  path = e.buf.path
  for (lang, bpath, v) in reg
    bpath == path || continue
    in_latest(block_costly, v) === true || continue
    n = v.n
    haskey(e.nodes, sleep_key(lang, path, n)) && continue
    span = block_lines(e.buf, lang, n)
    span === nothing && continue
    filling(v) && continue
    st = get!(Snap, snaps(e), (lang, n))
    if ishovered(v)
      st.over = true
      continue
    end
    st.over && (st.over = false; st.epoch += 1)
    T = BLOCKS[lang]
    (view_ready(e, lang, n, v) && in_latest(block_loading, v) !== true) || (st.since = 0.0; continue)
    seen = laid_out(e, lang, n)
    takes = String.(in_latest(block_takes, T, e, n))
    reads = unique!(String[takes; String.(in_latest(block_reads, v))])
    values = values_for(reads)
    values === nothing && continue
    lines = e.buf.lines[span[1]+1:span[2]-1]
    state = state_of(v)
    had = hash((lines, in_latest(block_names_version, T, e, n), values, picture_look(e), e.width, st.epoch, state))
    # A block that's scrolled off the screen keeps the picture that it had, while it's as it was
    !seen && had == st.pictured && continue
    now = seen ? had : hash(had, UInt(1))
    now == st.done && continue
    if now != st.wants
      st.wants, st.since = now, time()
      redraw_in!(e, SETTLE + 0.05)
      continue
    end
    (busy || time() - st.since < SETTLE) && (redraw_in!(e, 0.1); continue)
    st.done = now
    tables = Any[]
    try Base.invokelatest(block_tables!, T, e, span[1], span[2], "", tables) catch end
    note = Note(lines = lines,
                files = Tuple{String,Float64,Int}[(f, file_stamp(f)...) for f in unique!(String.(in_latest(block_files, v))) if isfile(f)],
                takes = takes,
                reads = Tuple{String,String}[(r, get(values, r, "")) for r in reads],
                names = Tuple{String,String}[(String(a), String(b)) for (a, b) in in_latest(block_names, T, e, lines, n)],
                tables = NamedTuple[(under=String(get(t, :under, "")), rows=Vector{String}[String.(r) for r in t.rows],
                                     headed=Bool(get(t, :headed, true)), ranged=Bool(get(t, :ranged, false))) for t in tables],
                picture = "", wide = 0.0, high = 0.0, state = state)
    file = note_path(path, lang, n, picture_look(e))
    jobs = snaps_due(e)
    filter!(j -> j.file != file, jobs)
    if seen
      st.pictured = had
      push!(jobs, SnapJob(v, file, note))
      redraw_in!(v, 0)
    else
      # It's as tall as the page measured it, at the page's width
      note.wide, note.high = num(e.width), num(measure_block!(e, v))
      working!(Threads.@spawn try write_note!(file, note, UInt8[]) catch err; @warn "Ladder couldn't keep the note of a block" exception=err end)
    end
  end
end

"The rectangle of `node` in the rectangles under `ui`, as far as `depth` down, or nothing"
find_rect(ui::ConcreteRect, node, depth=8) = begin
  ui.from isa GeometricUI && ui.from.from === node && return ui
  depth == 0 && return nothing
  for c in ui.children
    c isa ConcreteRect || continue
    r = find_rect(c, node, depth - 1)
    r === nothing || return r
  end
  nothing
end

"""
Take the picture of one costly block that `snap_check!` chose, as the page of
`e` draws in `ui`: its view is drawn again by itself, on a canvas of its own,
as many pixels to a point as the window has. Its PNG and its note are written
in a task of their own.
"""
snap_blocks!(ctx, e::Editor, ui::ConcreteRect) = begin
  jobs = get(e.nodes, :snaps_due, nothing)
  (jobs isa Vector{SnapJob} && !isempty(jobs)) || return
  job = popfirst!(jobs)
  r = find_rect(ui, job.node)
  r === nothing && return
  surface = Skia.sk_canvas_get_surface(ctx)
  surface == C_NULL && return
  m = Ref{Skia.sk_matrix_t}()
  Skia.sk_canvas_get_total_matrix(ctx, m)
  scale = Float64(m[].scaleX)
  scale > 0 || return
  wide, high = num(r.width), num(r.height)
  pw, ph = ceil(Int, scale * wide), ceil(Int, scale * high)
  (pw > 0 && ph > 0 && pw * ph <= 40_000_000) || return
  off = make_offscreen_surface(surface, pw, ph)
  off == C_NULL && return
  raster = C_NULL
  try
    c = Skia.sk_surface_get_canvas(off)
    Skia.sk_canvas_clear(c, 0x00000000)
    Skia.sk_canvas_scale(c, Float32(scale), Float32(scale))
    Skia.sk_canvas_translate(c, -Float32(num(r.left)), -Float32(num(r.top)))
    draw(c, r.size, r)
    image = Skia.sk_surface_make_image_snapshot(off)
    image == C_NULL && return
    # A picture on the graphics card comes back to memory, so a task can make its PNG
    raster = Skia.sk_image_make_non_texture_image(image)
    Skia.sk_image_unref(image)
  finally
    Skia.sk_surface_unref(off)
  end
  raster == C_NULL && return
  n = job.note
  picture = joinpath(sleep_folder(), splitext(basename(job.file))[1] * "-" * string(round(Int, time() * 1000), base=36) * ".png")
  note = Note(lines=n.lines, files=n.files, takes=n.takes, reads=n.reads, names=n.names, tables=n.tables,
              picture=picture, wide=wide, high=high, state=n.state)
  file = job.file
  working!(Threads.@spawn try
    data = Skia.sk_encode_png(C_NULL, raster, Int32(3))
    data == C_NULL && return
    bytes = copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(data)), Int(Skia.sk_data_get_size(data))))
    Skia.sk_data_unref(data)
    write_note!(file, note, bytes)
  catch err
    @warn "Ladder couldn't keep the picture of a block" exception=err
  finally
    Skia.sk_image_unref(raster)
  end)
  nothing
end
