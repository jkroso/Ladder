# What git says of a folder or a file of a repository, where Ladder shows it:
# the letters at the end of its row in the sidebar and in the page of a
# folder, like M for a change, and the bar at the top of a repository's page,
# which says how many of its files have changes. git.jl asks git. main.jl's
# git panel, its page of a repository and the page of a folder of notes use
# them. Each mark says in a tooltip what it means: see `GitMark`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"...
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe handled ishovered cursor redraw_in! Icon rect show_tooltip!
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use "./git" => Git
@use "../base" exports...

export GIT_TOPS, git_top, watch_git!, GIT_LETTERS, GIT_WORDS, GIT_TIPS, GIT_LIST_FRESH, git_marks, GitBar, changes_words, GitMark, GitBranch

"The top folder of the repository of each folder that was asked about, and when it was looked for"
const GIT_TOPS = Dict{String,Tuple{Float64,String}}()

"The top folder of the repository that the folder `dir` is in, or \"\" when it's in none. It's looked for again after 5 seconds."
git_top(dir) = begin
  kept = get(GIT_TOPS, dir, nothing)
  kept !== nothing && time() - kept[1] < 5 && return kept[2]
  length(GIT_TOPS) > 2000 && empty!(GIT_TOPS)
  top = Git.top(dir)
  GIT_TOPS[dir] = (time(), top)
  top
end

"""
What git says about the repository whose top folder is `root`, as it last said
it. The window draws again when git has a newer answer: soon while git runs,
and after `fresh` seconds otherwise.
"""
watch_git!(e, root; fresh=Git.FRESH) = begin
  s = Git.state(root; fresh)
  # git's answer is read by a task, which gets its turn here; when idle, poll infrequently to save battery/CPU
  Git.busy() ? (yield(); redraw_in!(e, 0.05)) : redraw_in!(e, max(fresh + 0.1, 8.0))
  s
end

"The letter that the sidebar has for each change of a file"
const GIT_LETTERS = Dict(:changed => "M", :added => "A", :new => "U", :deleted => "D", :renamed => "R", :clash => "!")

"What the repository's page calls each change of a file"
const GIT_WORDS = Dict(:changed => "Changed", :added => "Added", :new => "New", :deleted => "Deleted", :renamed => "Renamed", :clash => "In two forms")

"What each of git's letters means, in the tooltip of the letter: see `GitMark`"
const GIT_TIPS = Dict(:changed => "Changed since the last commit", :added => "Added: the next commit adds it",
                      :new => "New: git doesn't keep it yet", :deleted => "Deleted since the last commit",
                      :renamed => "Renamed since the last commit", :clash => "In two forms: git couldn't join two changes to it")

"""
A mark that git's state of a file or a folder gives it in a list, like git's
letter M, with a tooltip that says what it means in words. git's letters, like
U for a new file, mean little to someone who doesn't know git's own words.
"""
@def mutable struct GitMark <: SemanticUI
  look::Any = nothing   # what it draws
  tip::String = ""      # the words of its tooltip
end

describe(m::GitMark) = m.look

# The next mouse move takes the tooltip away, and it shows again while the mouse stays over the mark.
# The move goes on to the row too, so a drag that passes over a mark goes on.
onmouse(m::GitMark, ev::MouseMove) = begin
  w = ev.window
  r = rect(m)
  r === nothing || Keys.mouse_left in w.keys || show_tooltip!(w, tip_label(m.tip), r.left, r.top, r.width, r.height, placement=:bottom, gap=6px)
  nothing
end

"""
The branch of a repository, after the name of its top folder in a list of
folders. A long one loses its end, so the folder's name and the count of its
changes after it show whole. A tab has it on the line under its name instead:
see `tab_line`.
"""
@def mutable struct GitBranch <: SemanticUI
  name::String = ""
end

# Its box cuts off its words, so it can get narrower than them: it gives up its room before the name or the count do.
# Its words start at its left edge, so it's the end of the branch's name that goes.
describe(b::GitBranch) = Box(Alignment.Start, clip_x=true, label(b.name, 11px, color=colours.faint))

"How many seconds the branch of a repository in a list of folders stays good. A folder can hold many repositories, and each look starts a git."
const GIT_LIST_FRESH = 30.0

"""
What follows the name of `o` in the sidebar when git keeps it. The top folder
of a repository has its branch and how many files have changes. A file with
changes has its letter, and a folder with such a file in it has a dot. Each
says what it means in a tooltip.
"""
git_marks(e, @nospecialize(o::FSObject)) = begin
  path = string(o.path)
  root = git_top(o isa AbstractDirectory ? path : dirname(path))
  isempty(root) && return ()
  if root == path
    # Its row is in the list of the folder that it's in, which can hold many repositories
    s = watch_git!(e, root, fresh=GIT_LIST_FRESH)
    s.known || return ()
    n = length(s.changes)
    return (GitBranch(name=s.branch),
            (n == 0 ? () : (GitMark(look=Box(label(string(n), 11px, color=git_colour(:changed), weight="Semibold")),
                                    tip=(n == 1 ? "1 file has" : "$n files have") * " changes since the last commit"),))...)
  end
  kind = Git.mark(watch_git!(e, root), relative(path, root))
  kind === nothing && return ()
  kind == :inside && return (GitMark(look=Box(width(12px), Box(width(6px), height(6px), radius(3px), background(git_colour(:changed)))),
                                     tip="Files in it have changes since the last commit"),)
  (GitMark(look=Box(width(12px), label(GIT_LETTERS[kind], 11px, color=git_colour(kind), weight="Semibold")), tip=GIT_TIPS[kind]),)
end

"""
A line over the sidebar's list with the branch of a repository, under the
line of a folder of notes that git keeps. A folder of a repository has none:
git's panel beside the repository's page says it.
"""
@def mutable struct GitBar <: SemanticUI
  root::String = ""
end

"How many files of a repository have changes, in words"
changes_words(n) = n == 1 ? "1 change" : "$n changes"

describe(b::GitBar) = begin
  e = editor(b)
  s = watch_git!(e, b.root)
  n = length(s.changes)
  count(icon, k) = k == 0 ? () : (Row(child_gap=1px, Icon(icon, size=10px, color=colours.dim), Box(label(string(k), 11px, color=colours.dim))),)
  Row(width(grow=grow), height(26px), padding(16px, 0px), child_gap=6px, clip=true, name="Git",
      background(e.buf.path == b.root ? colours.active : ishovered(b) ? colours.hover : clear),
    Icon("git", size=12px, color=colours.dim),
    Box(label(s.known ? s.branch : "…", 12px, color=colours.ink, weight="Medium")),
    count("arrow-up", s.ahead)..., count("arrow-down", s.behind)...,
    Box(width(grow=grow)),
    (n == 0 ? () : (Box(label(changes_words(n), 11px, color=git_colour(:changed))),))...)
end

cursor(::GitBar) = :hand

onkey(b::GitBar, ::KeyPress{Keys.mouse_left}) = (show_beside!(editor(b), b.root); handled)
