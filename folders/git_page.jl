# A folder with a git repository in it: git's panel, push and pull, a commit's page, the Commit button, and what changed in the file that shows
#
# A folder with a `.git` in it is the top folder of a repository, and Ladder
# asks git about it (see git.jl). Ladder only reads from it, apart from the
# commit of the file that shows (see "a commit of the file that shows"), and
# the Pull and Push buttons of git's panel (see "push and pull").
#
#   - In the sidebar, each file that has changes since the last commit has a
#     letter after its name: M for changed lines, A for a file that the next
#     commit adds, U for a file that git doesn't keep yet, R for a new name,
#     and ! for a file that a merge left in two forms. A folder with such a
#     file in it has a dot.
#   - A click on the repository's name in the trail at the top of the
#     sidebar shows the repository's page.
#   - The repository's page has the table of the folders and the files in
#     its top folder, as any folder's page has, each with its mark. Git's
#     panel at the right of the window has the branch, the files that have
#     changes, and the last commits. A click on a folder opens it in the page,
#     and a click on a file shows it. The button at the right end of the top
#     bar hides git's panel, and shows it again.
#   - In the list of a folder that holds repositories, each one has its
#     branch after its name, and how many of its files have changes.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl/skia" rectangle rounded_rectangle
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font skia_cap_height SemanticUI WrapMode describe reuse! window_of focus handled draw ui rect clipboard! popup! close_popup! ishovered cursor redraw_in! placed! popups with_clip Icon drag_window! TextInput click_starts! click_ends!
@use "../dates" time_text
@use "../markdown" words
@use "../code/highlight" tokens line_opens
@use "../blocks/sheet" parts shown
@use "../blocks/spreadsheet" moved
@use "../merge" changes
@use "../blocks/changes" => Diffs
@use "./git" => Git
@use "./zip" => Zips
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use Colors: @colorant_str, RGBA
@use "../base" exports...
@use "../additions" exports...
@use "./git_marks" exports...
@use "../blocks/changes_view" exports...
@use "../blocks/sketch_view" exports...
@use "../code/julia_levels" exports...
@use "../files/file_view" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/live_view" exports...
@use "../page/slides_view" exports...
@use "./folder_table" exports...
@use "./blog_page" exports...
@use "../blocks/columns_view" laid_columns item_room
@use "../blocks/find_view" choice_matches
@use "../agent/kinds" kind_command agent_kind

export GitDirectory, RepoView, GitPanel, follow_words, GIT_RUNS, send_command, SENDING_WORDS,
       push_or_pull!, diverged, commits_words, git_reason, clashing_files, git_said, git_run_tick!,
       send_buttons, PULL_LIST, PULL_LIST_W, PULL_WAYS, PullMore, PullList, PullWay, PullEnvelope,
       pull_list_open, pull_target, open_pull_list!, apart_words, pull_way_words, sending_words,
       SEND_GAP, BRANCH_LIST, BRANCH_LIST_W, BranchButton, BranchChooser, branch_list_open, open_branches!,
       branch_rows, new_branch_name, switch_branch!, branch_list_tick!, lost_files, page_button_w, branch_room,
       send_from_palette!, push_branch!, pull_branch!, merge_branch!, rebase_branch!,
       FileTick, committing, file_tick, tick_file!, commit_button, LOG_LEAST, LOG_FIRST, LOG_STEP, tree_of_commits, panel_commits,
       ONE_LINE_H, ONE_LINE_LEAST, commit_row, ref_row, commit_left, row_lanes,
       OPEN_MOST, OPEN_ALL, CommitView, shown_commit, show_commit!, close_commit!, CommitLine,
       LANE_W, TREE_X, COMMIT_PAD, REF_H, dot_y, tree_colour, ref_boxes, bent_line, commit_line,
       file_tally, open_first!, file_changes, message_by, message_lines, commit_when, touched_words,
       commit_file, commit_change, unsaved_in, with_windows, commit_file!, commit_part,
       MESSAGE_COMMAND, MOST_DIFF, message_command, recent_messages, message_prompt, talk_prompt,
       read_message, clean_message, text_diff, committed_text, with_changes, commit_now!, repo_of, repo_at,
       save_for_commit!, ticked_text, commit_scope!, commit_all_files!, commit_staged_files!,
       commit_ticked!, commit_tick!, commit_staged!, commit_all!, commit_text!, choosing,
       choose_changes!, tick_key, ticked, TickChange, CommitMore, COMMIT_LIST, COMMIT_WAYS,
       COMMIT_LIST_W, COMMIT_GAP, COMMIT_ROUND, CommitList, CommitWay, OwnMessage, commit_list_open,
       commit_target, open_commit_list!, CommitEnvelope, commit_envelope, draw_envelope, way_words,
       switch_look, diffing, toggle_diff!, show_changes!, change_span, go_change!, change_after,
       step_change!, next_change!, previous_change!, step_tip, COMMITTED, committed_lines, diff_now,
       gone_h, inline_diff!, gone_now, gone_rows, gone_under, gone_over, is_new, tint_new,
       draw_diff_bars, put_change_back!, PutBack, put_back_over, diff_part, block_change, block_changed, shows_diff,
       AgentMarks, CommitState, DiffState, change_diff

"A folder that git keeps: the top folder of a repository, or a folder in one"
@def struct GitDirectory <: AbstractDirectory end

# A folder in a repository is in the repository too, unless it has a kind of its own
FS.kind(::GitDirectory, path::FSPath) = (k = folder_kind(path); k === FS.Directory ? GitDirectory : k)

push!(BLOCK_ICONS, "git", "arrow-up", "arrow-down")

entry_marks(e, o::GitDirectory) = git_marks(e, o)
entry_marks(e, ::GitDirectory, @nospecialize(o::FSObject)) = git_marks(e, o)



"""
What the page shows of the top folder of a repository: the table of the
folders and the files in it, as a folder's page has it, each with git's mark.
What git says of the repository is in git's panel at the right of the window:
see `GitPanel`.
"""
@def mutable struct RepoView <: SemanticUI
  path::String = ""
  scroll::Scroll = Scroll(width(grow=grow), height(grow=grow), scrollbar_inset=0px)   # its scrollbar is at the page's right edge, as the editor's is
end

"The top folder of the repository that `d` is in: `d` itself, or a folder over it. \"\" when git no longer keeps it."
repo_top(d::GitDirectory) = (path = string(d.path); Git.istop(path) ? path : git_top(path))

"True when the page of `d` is the page of its repository's top folder, or shows a commit of its repository"
own_git_page(e, d::GitDirectory) = (root = repo_top(d); !isempty(root) && (root == string(d.path) || !isempty(shown_commit(e, root))))

page_view(e, d::GitDirectory) = begin
  path, root = string(d.path), repo_top(d)
  isempty(root) && return nothing
  # A click on a commit in git's panel shows the commit in place of the files: see "a commit's page".
  # A folder in the repository shows it too, since it has the same panel.
  isempty(shown_commit(e, root)) || return e.nodes[(:commit, root)]
  # A folder in the repository has the page of any folder, with git's marks in its table
  path == root ? node!(() -> RepoView(path=path), e, (:repo, path)) : nothing
end
# The page of a repository covers the page's space, so git's panel has the room at its right
page_fills(e, d::GitDirectory) = own_git_page(e, d)
page_covers(e, d::GitDirectory) = own_git_page(e, d)
# A folder in the repository has the panel of its repository, as its top folder has
page_side(e, d::GitDirectory) = (root = repo_top(d); isempty(root) ? nothing : node!(() -> GitPanel(path=root), e, (:git_panel, root)))
side_name(e, ::GitDirectory) = "git's panel"
side_icon(e, ::GitDirectory) = "git"
# A window that's opened on a repository shows its first page of text, which is often its Readme
page_first(e, ::GitDirectory) = false

push!(BLOCK_ICONS, "layout-sidebar-reverse")
works_here(e, ::Val{:right_panel}) = right_view(e) !== nothing

"""
How many folders and files the table lists, and what the folder holds once
that's known. Sorting, searching and scrolling leave these counts alone.
"""
holds_words(t::FolderTable) = begin
  isempty(t.items) && return t.pending === nothing ? "Empty" : "Reading…"
  key = (t.items_ver, length(t.items), t.bytes)
  kept = t.subtitle
  kept !== nothing && kept[1] == key && return kept[2]
  folders = count(it -> it.folder, t.items)
  files = length(t.items) - folders
  parts = String[]
  folders > 0 && push!(parts, folders == 1 ? "1 folder" : "$(commas(folders)) folders")
  files > 0 && push!(parts, files == 1 ? "1 file" : "$(commas(files)) files")
  t.bytes >= 0 && push!(parts, Zips.size_words(t.bytes))
  words = join(parts, "  ·  ")
  t.subtitle = (key, words)
  words
end

# The page has its own scroll, since it covers the page's space to leave git's panel the room at its right
describe(v::RepoView) = begin
  e = editor(v)
  t = folder_table!(e, v, v.path)
  folder_items!(e, t; defer=true)   # the line under the name says what the table holds
  reuse!(v.scroll, Row(width(grow=grow), Alignment.Start, justify=Alignment.Center, padding(PAGE_TOP, PAGE_X, PAGE_BOTTOM, PAGE_X),
    Column(width(grow=grow, max=e.widest * e.zoom), Alignment.Start, name="Repository",
      page_title("git", basename(v.path), holds_words(t)),
      t)))
end

cursor(::RepoView) = :arrow
# A click or a drag on the repository's name, under the rows or beside the table is the table's, as on any folder's page: see "choosing rows"
onkey(v::RepoView, ev::KeyPress{Keys.mouse_left}) = onkey(folder_table!(editor(v), v, v.path), ev)
onmouse(v::RepoView, ev::MouseMove) = onmouse(folder_table!(editor(v), v, v.path), ev)
onkey(v::RepoView, ev::KeyRelease{Keys.mouse_left}) = onkey(folder_table!(editor(v), v, v.path), ev)
# A right-click there shows the menu of the folder: see "the menu of the folder"
onkey(v::RepoView, ev::KeyPress{Keys.mouse_right}) = onkey(folder_table!(editor(v), v, v.path), ev)
# The page of a repository has its own scroll, so a search of its table scrolls that: see "searching the table"
table_scroll(v::RepoView) = v.scroll

# --- git's panel ---------------------------------------------------------------------------
#
# Beside the page of a repository, the panel at the right of the window has
# what git says: the branch and the branch that it follows, the files that
# have changes, and the last commits. A click on a file shows it, with what
# changed in it marked as the diff button marks it, from its first change. The button
# at the right end of the top bar hides the panel: see "the panel at the right".

"What git's panel beside the page of a repository shows: the branch, the files that have changes, and the last commits"
@def mutable struct GitPanel <: SemanticUI
  path::String = ""
  rows::Dict{Any,PageRow} = Dict{Any,PageRow}()
  # The scrollbars of the panel and of its last commits are in the card's margin, 2px from its edge, clear of the rows
  scroll::Scroll = Scroll(width(grow=grow), height(grow=grow), scrollbar_inset=2px)
  wanted::Int = LOG_FIRST            # how many of the last commits it asks git for: more each time the list of them is scrolled near its end
  log::Scroll = Scroll(width(grow=grow), height(preferred=LOG_LEAST, grow=grow), scrollbar_inset=2px, name="Log")   # the list of the last commits
  tree::Tuple{Any,Vector{Git.TreeRow}} = (nothing, Git.TreeRow[])   # the last list of commits and the rows of its tree, worked out once for it
end

"The room in the top row of git's panel between the branch's button and Pull, which moves the window when it's dragged"
@def mutable struct PanelGrip <: SemanticUI
  inside::Any = nothing   # what it shows, made new each frame
end
describe(g::PanelGrip) = g.inside
onkey(g::PanelGrip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)

"How many of the last commits git's panel lists at first"
const LOG_FIRST = 30
"How many more commits git's panel asks for each time the list of them is scrolled near its end"
const LOG_STEP = 50
"How near the end of the list of commits in git's panel the scroll gets before the panel asks git for more"
const LOG_AHEAD = 400px

"What git's panel says under the branch's name, in words: the branch that it follows. The Pull and Push buttons say how many commits there are to pull and to push."
follow_words(s) = !s.known ? "Asking git…" : isempty(s.follows) ? "Follows no other branch" : "Follows $(s.follows)"

# --- push and pull -------------------------------------------------------------------------
#
# The Pull and Push buttons at the right of the branch's name in git's panel.
# Push sends the branch's new commits to the branch that it follows, like
# origin/main. A branch that follows none goes to origin as a branch of the
# same name, and follows it from then on. Pull brings the new commits of the
# branch that it follows, and moves the branch on to them. Each button has the
# number of commits that it would bring or send after its word.
#
# When each of the two branches has commits that the other hasn't, Pull can't
# just move the branch on. An arrow at its right then shows a list of the ways
# to join them, and a click on Pull shows it too:
#
#   - Merge: a new commit joins the other branch's commits to this one's.
#   - Rebase: git makes this branch's commits again, after the other's.
#
# When the two change the same lines of a file, git can't join them by itself.
# Ladder then undoes what git started, so nothing changes, and says which files
# those are. git doesn't rebase while a file has changes that aren't committed,
# and Ladder doesn't put them away for it, since another program can be
# writing to those files.
#
# git runs while the window draws, and the button says "Pushing…" or
# "Pulling…" until it ends. Then a toast says what came of it: news, which
# goes after a few seconds, or what went wrong, which stays until it's closed.
# git never asks for a password here (see `Git.start`): with none to hand, it fails.

"The push, the pull, the merge or the rebase that runs in each repository, by the repository's top folder"
const GIT_RUNS = Dict{String,Any}()

"What git runs for each of them, given what git says `s` of the repository"
send_command(what, s) =
  what == :pull ? `pull --ff-only` :
  what == :merge ? `pull --no-rebase --no-edit` :
  what == :rebase ? `pull --rebase` :
  isempty(s.follows) ? `push -u origin HEAD` : `push`

"What the Pull or the Push button says while git does `what`"
const SENDING_WORDS = Dict(:pull => "Pulling…", :merge => "Merging…", :rebase => "Rebasing…", :push => "Pushing…", :switch => "Switching…")

"""
Start git's push (`what` is :push), pull (:pull), merge (:merge) or rebase
(:rebase) in the repository at `root`, for the window `e`. One runs at a time
in a repository.
"""
push_or_pull!(e, root, what) = begin
  haskey(GIT_RUNS, root) && return e
  s = Git.state(root)
  job = try Git.start(root, send_command(what, s)) catch; toast!((:git_send, root), "Couldn't $what", "git didn't start."); redraw_in!(e, 0); return e end
  untoast!((:git_send, root))
  GIT_RUNS[root] = (what=what, run=job, e=e, since=time(), branch=s.branch, follows=s.follows)
  redraw_in!(e, 0)
  e
end

"True when the branch and the branch that it follows each have commits that the other hasn't, as git last heard"
diverged(s) = s.known && !isempty(s.follows) && s.ahead > 0 && s.behind > 0

"`n` commits, in words"
commits_words(n) = n == 1 ? "1 commit" : "$n commits"

"Why git didn't do it, from what it printed `said`: its first error, or its last line"
git_reason(said) = begin
  lines = filter(l -> !isempty(l), strip.(split(said, '\n')))
  k = findfirst(l -> startswith(l, "fatal:") || startswith(l, "error:"), lines)
  k === nothing ? (isempty(lines) ? "it gave no reason" : String(last(lines))) : String(strip(split(lines[k], ':', limit=2)[2]))
end

"The files that a merge or a rebase found changed in both branches, from what git printed `said`"
clashing_files(said) = unique([String(m[1]) for m in eachmatch(r"CONFLICT \([^)]*\): (?:Merge conflict in )?(\S+)", said)])

"What Ladder says when the run `r` ends: `done` is whether git did it, and `said` is what git printed"
git_said(r, done, said) = begin
  r.what == :switch && return switch_said(r, done, said)
  there = isempty(r.follows) ? "origin" : r.follows
  if r.what == :push
    done && occursin("Everything up-to-date", said) && return "$there already has every commit of $(r.branch)."
    done && return "Pushed $(r.branch) to $there."
    occursin("does not appear to be a git repository", said) && return "This repository has no remote called origin, so Ladder has nowhere to push."
    occursin("[rejected]", said) && return "$there has commits that $(r.branch) hasn't got, so git didn't push. Pull them first."
    return "git couldn't push: " * git_reason(said)
  end
  done && occursin(r"Already up.to.date", said) && return "$(r.branch) already has every commit of $there."
  done && r.what == :merge && return "Merged $there into $(r.branch)."
  done && r.what == :rebase && return "Rebased $(r.branch) onto $there."
  done && return "Pulled the new commits of $there into $(r.branch)."
  occursin("Not possible to fast-forward", said) &&
    return "$(r.branch) and $there each have commits that the other hasn't, so git didn't pull. To join them, click the arrow at the right of Pull, or run Merge or Rebase in the command palette."
  occursin("would be overwritten", said) &&
    return "The new commits change files that have changes you haven't committed, so git didn't pull. Commit those changes first."
  occursin("cannot pull with rebase", said) &&
    return "git doesn't rebase while files have changes that aren't committed, so nothing changed. Commit them, or merge."
  if occursin("CONFLICT", said)
    files = clashing_files(said)
    which = isempty(files) ? "the same files" : length(files) == 1 ? only(files) : join(files[1:end-1], ", ") * " and " * files[end]
    return "$(r.branch) and $there change the same lines of $which, so Ladder undid the $(r.what). Nothing changed."
  end
  "git couldn't $(r.what): " * git_reason(said)
end

"The title of the toast that says that git did the run `r`, from what git printed `said`"
git_title(r, said) =
  r.what == :push ? (occursin("Everything up-to-date", said) ? "Nothing to push" : "Pushed") :
  r.what == :switch ? (r.how == :new ? "Made a branch" : "Switched branch") :
  occursin(r"Already up.to.date", said) ? "Nothing to pull" :
  r.what == :merge ? "Merged" : r.what == :rebase ? "Rebased" : "Pulled"

"Say what came of each run of git that has ended. Each window does this in each frame, and draws again while git runs."
git_run_tick!(e) = isempty(GIT_RUNS) ? nothing : for (root, r) in collect(GIT_RUNS)
  p, out = r.run
  late = time() - r.since > PUSH_LIMIT
  if process_running(p) && !late
    redraw_in!(e, 0.1)
    continue
  end
  process_running(p) && kill(p)
  wait(p)   # the last of what git printed can still be on its way
  said = String(take!(out))
  # A merge or a rebase that stopped at lines that both branches change goes back to where it started
  !late && !success(p) && r.what in (:merge, :rebase) && occursin("CONFLICT", said) &&
    Git.act(root, r.what == :merge ? `merge --abort` : `rebase --abort`)
  delete!(GIT_RUNS, root)
  Git.forget!()   # git's panel asks git again, for the commits to push and to pull
  words = late ? "git didn't finish in $(round(Int, PUSH_LIMIT)) seconds, so Ladder stopped it." : git_said(r, success(p), said)
  # A toast says what came of it. It takes the place of the toast that said what git was doing, when there was one.
  !late && success(p) ? news!((:git_send, root), git_title(r, said), words) : toast!((:git_send, root), "Couldn't $(r.what)", words)
  redraw_in!(r.e, 0)
  r.e === e || redraw_in!(e, 0)
end

each_frame!(git_run_tick!)

"""
The Pull and Push buttons of git's panel for the repository at `root`, where
git says `s` of it. Each has the number of commits that it would bring or send
after its word, when there are any. The commits to pull are the ones that git
saw when it last fetched: Pull fetches before it pulls. While the two branches
have gone apart, Pull has an arrow at its right, and the two are one tab of
the list of the ways to join them while it shows.
"""
send_buttons(e, root, s) = begin
  r = get(GIT_RUNS, root, nothing)
  apart = diverged(s)
  button(what, icon, words; act=_ -> push_or_pull!(e, root, what), off=false) = begin
    b = node!(PageButton, e, (:git_button, root, what))
    b.act, b.icon, b.bare = act, icon, true
    running = r !== nothing && (r.what == what || (what == :pull && r.what in (:merge, :rebase)))
    b.words = running ? SENDING_WORDS[r.what] : words
    b.off = off || r !== nothing || !s.known
    b
  end
  counted(word, n) = n > 0 ? "$word $n" : word
  # With no branch to follow, there's nothing to pull from
  pull = button(:pull, "arrow-down", counted("Pull", s.behind), off=isempty(s.follows),
                act=apart ? (w -> open_pull_list!(e, w, root)) : (_ -> push_or_pull!(e, root, :pull)))
  showing = apart && pull_list_open(e)
  tab = !apart ? pull :
    Row(Alignment.Center, child_gap=2px, radius(px(COMMIT_ROUND), px(COMMIT_ROUND), 0px, 0px),
        background(showing ? found_colours().frame : clear),
      pull, node!(() -> PullMore(root=root), e, (:pull_more, root)))
  Row(child_gap=SEND_GAP, tab, button(:push, "arrow-up", counted("Push", s.ahead)))
end

"The room between the Pull and Push buttons, as between Pull and its arrow"
const SEND_GAP = 2px

const PULL_LIST = :pull_list   # the key of the popup with the ways to join the two branches
const PULL_LIST_W = 360px       # how wide it is
const PULL_WAYS = (:merge, :rebase)

"The arrow at the right of the Pull button while the two branches have gone apart: a click shows the ways to join them"
@def mutable struct PullMore <: SemanticUI
  root::String = ""
end

"The list of the ways to join the two branches, under the Pull button"
@def mutable struct PullList <: SemanticUI
  root::String = ""
end

"A row of that list, that joins the two branches one way"
@def mutable struct PullWay <: SemanticUI
  root::String = ""
  way::Symbol = :merge
end

"What draws the envelope of that list, under its rows. It's as big as the list."
@def mutable struct PullEnvelope <: SemanticUI
  root::String = ""
end

describe(m::PullMore) =
  Box(width(20px), height(28px), radius(6px), Alignment.Center, name="PullMore",
      background(!haskey(GIT_RUNS, m.root) && ishovered(m) ? colours.hover : clear),
    Icon("chevron-down", size=10px, color=colours.dim))

cursor(m::PullMore) = haskey(GIT_RUNS, m.root) ? :arrow : :hand
onkey(m::PullMore, ev::KeyPress{Keys.mouse_left}) = (haskey(GIT_RUNS, m.root) || open_pull_list!(editor(m), ev.window, m.root); handled)

"True while the list of the ways to join the two branches shows"
pull_list_open(e) = (w = window_of(e); w !== nothing && any(p -> p.key == PULL_LIST, popups(w)))

"Where the Pull button and its arrow are in the window, as one rectangle in px, or nothing before both are drawn"
pull_target(e, root) = begin
  b, m = get(e.nodes, (:git_button, root, :pull), nothing), get(e.nodes, (:pull_more, root), nothing)
  (b === nothing || m === nothing) && return nothing
  rb, rm = rect(b), rect(m)
  (rb === nothing || rm === nothing) && return nothing
  (x=num(rb.left), y=num(rb.top), w=num(rm.left + rm.width - rb.left), h=num(rb.height))
end

"Show the ways to join the two branches of the repository at `root` under the Pull button, or take them away when they show"
open_pull_list!(e, w, root) = begin
  pull_list_open(e) && return (close_popup!(w, PULL_LIST); redraw_in!(e, 0); handled)
  t = pull_target(e, root)
  t === nothing && return handled
  list = node!(PullList, e, :pull_list)
  list.root = root
  # The list's right edge is in line with the arrow's, so the outline goes straight down that side
  anchor = (px(t.x + t.w) - PULL_LIST_W, px(t.y), PULL_LIST_W, px(t.h))
  popup!(w, list, anchor=anchor, placement=:below, gap=px(COMMIT_GAP), width=PULL_LIST_W, key=PULL_LIST, theme=component_theme(e.zoom))
  redraw_in!(e, 0)   # the buttons take the list's colour
  handled
end

"What the list says over its rows: the commits that each branch has and the other hasn't"
apart_words(s) = "$(s.branch) has $(commits_words(s.ahead)) that $(s.follows) hasn't got, and $(s.follows) has $(s.behind) that $(s.branch) hasn't got."

describe(l::PullList) = begin
  e = editor(l)
  s = Git.state(l.root)
  ways = [node!(() -> PullWay(root=l.root, way=w), e, (:pull_way, l.root, w)) for w in PULL_WAYS]
  # The envelope is under the rows, with its colour, its line and its shadow
  Stack(width(grow=grow), Alignment.Start, name="PullList",
    node!(() -> PullEnvelope(root=l.root), e, (:pull_envelope, l.root)),
    Box(width(grow=grow), padding(6px),
      Column(width(grow=grow), Alignment.Start, child_gap=2px,
        Box(width(grow=grow), Alignment.Start, padding(8px, 6px, 8px, 8px),
          Text(apart_words(s), size=12px, family=SANS, color=found_colours().dim, wrap=WrapMode.words)),
        ways...)))
end

describe(::PullEnvelope) = Box(width(grow=grow), height(grow=grow), name="Envelope")
draw(ctx, size, ui::ConcreteRect, l::PullEnvelope) = (t = pull_target(editor(l), l.root); t === nothing || draw_envelope(ctx, ui, t); nothing)

"What the row of the way `r` says, and the words at its right, which say what it does to the commits"
pull_way_words(r::PullWay) = begin
  s = Git.state(r.root)
  r.way == :merge ? ("Merge $(s.follows) into $(s.branch)", "adds a commit") :
                    ("Rebase $(s.branch) onto $(s.follows)", "rewrites $(commits_words(s.ahead))")
end

describe(r::PullWay) = begin
  words, note = pull_way_words(r)
  float_row(words, note, picked=ishovered(r))
end
cursor(::PullWay) = :hand

onkey(r::PullWay, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(r)
  close_popup!(ev.window, PULL_LIST)
  push_or_pull!(e, r.root, r.way)
  handled
end

# --- switching branches --------------------------------------------------------------------
#
# The branch's name at the left of the panel's top row is a button. A click
# shows a list of the repository's branches under it, with a field at its top
# that finds them, as the lists at the top of a `find` block do. The
# repository's own branches come first, then the branches of other copies,
# like origin/main, that it has no branch of the same name for. In each group,
# the branch whose last commit is the newest is first. A click on a branch, or
# Return, switches to it. A branch of another copy gets a branch of the same
# name here first, which follows it.
#
# When the words in the field aren't the name of a branch here, the list's
# last row makes a branch of that name at the commit that's checked out, and
# switches to it. A space in the words is a - in the name.
#
# Ladder saves the repository's files that have changes that aren't saved
# first, so git sees them. git keeps the changes that aren't committed when it
# switches. When the other branch changes those files too, git doesn't switch,
# and Ladder says which files they are.

const BRANCH_LIST = :branch_list   # the key of the popup with the list of branches
const BRANCH_LIST_W = 280px        # how wide it is

"The branch's name at the left of the top row of git's panel: a click shows the list of the repository's branches under it"
@def mutable struct BranchButton <: SemanticUI
  root::String = ""   # the repository's top folder
  room::px = 0px      # the most room its name has, from what the rest of the row takes: see `branch_room`
end

"The list of the branches of a repository, while it shows: its rows, the one picked, and the words typed in its field"
@def mutable struct BranchChooser <: SemanticUI
  of::String = ""            # the repository's top folder
  asking::Any = nothing      # :branch while the list shows
  rows::Vector{Any} = Any[]
  pick::Int = 1
  typed::String = ""
  parts::Dict{Any,Any} = Dict{Any,Any}()   # its field, its rows, and the branches that git gave when it opened
end

"How wide a `PageButton` is, from its icon and its words"
page_button_w(b) = 22px + (isempty(b.icon) ? 0px : 19px) + measure(Face(SANS, "Medium", 12px, colours.ink, false), b.words)

"""
The most room that the branch's name has in the top row of git's panel, for the
repository at `root`, where git says `s` of it: what the row leaves when its
padding, Pull and Push, and the button that hides the panel have theirs. It's
worked out after Pull and Push have their words for the frame.
"""
branch_room(e, root, s) = begin
  taken(k) = (b = get(e.nodes, k, nothing); b isa PageButton ? page_button_w(b) : 0px)
  pull, push = taken((:git_button, root, :pull)), taken((:git_button, root, :push))
  more = diverged(s) ? 22px : 0px   # the arrow beside Pull, 2px from it
  # 12px and 4px pad the row, with 8px between each two of its four parts, and `SEND_GAP` between Pull and Push. The button
  # that hides the panel is 30px wide. The branch's button pads its name with 6px each side, and has 15px for its chevron.
  max(40px, side_inner(e) - 12px - 4px - 3 * 8px - pull - SEND_GAP - push - more - 30px - 12px - 15px)
end

"True while the list of branches shows"
branch_list_open(e) = (w = window_of(e); w !== nothing && any(p -> p.key == BRANCH_LIST, popups(w)))

describe(b::BranchButton) = begin
  e = editor(b)
  s = Git.state(b.root)
  r = get(GIT_RUNS, b.root, nothing)
  words = r !== nothing && r.what == :switch ? SENDING_WORDS[:switch] : s.known ? s.branch : "…"
  # A long name is cut short, so Pull and Push keep their room
  Row(height(28px), padding(6px, 0px), radius(6px), Alignment.Center, child_gap=5px, name="Branch",
      background(branch_list_open(e) ? colours.active : ishovered(b) && r === nothing ? colours.hover : clear),
    label(elide(words, 15px, b.room, weight="Semibold"), 15px, weight="Semibold"),
    Icon("chevron-down", size=10px, color=colours.dim))
end

cursor(b::BranchButton) = haskey(GIT_RUNS, b.root) ? :arrow : :hand
# A press while the list shows takes it away. The list opens on the release, as a button's menu does.
onkey(b::BranchButton, ev::KeyPress{Keys.mouse_left}) = begin
  c = get(editor(b).nodes, :branch_chooser, nothing)
  c !== nothing && c.asking !== nothing && return stop_choosing!(c)
  haskey(GIT_RUNS, b.root) || click_starts!(b, ev)
  handled
end
onkey(b::BranchButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> open_branches!(b, ev.window), b, ev)

"The field at the top of the list of branches, that finds them"
choice_input(c::BranchChooser) = block_part!(c, :filter) do
  TextInput(placeholder="Find or make a branch", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"""
The name of a new branch that the words `typed` make: a space is a -. It's ""
when there are no words, or when they have a letter that git doesn't allow in
a branch's name.
"""
new_branch_name(typed::AbstractString) = begin
  name = replace(strip(typed), r"\s+" => "-")
  isempty(name) || startswith(name, '-') || any(in("~^:?*[\\"), name) ? "" : String(name)
end

"""
The rows of the list of branches that have the words `typed`, from the
branches `all` that git gave. Each has the branch's `key`, the `name` that it
shows, the `words` that find it, when its last commit was made, and `how` a
click switches to it: `:here` for a branch of the repository, `:remote` for a
branch of another copy, or `:new` for the row that makes a branch.
"""
branch_rows(all, typed::AbstractString, current::AbstractString) = begin
  here = Set(b.name for b in all if !b.remote)
  # A branch of another copy that has a branch of the same name here is left out: the list has that one
  theirs = [b for b in all if b.remote && !(split(b.name, '/', limit=2)[end] in here)]
  rows = Any[(key=b.name, name=b.name, words=[b.name], short=b.time > 0 ? Git.ago(b.time) : "", how=b.remote ? :remote : :here)
             for b in [filter(b -> !b.remote, all); theirs]]
  filter!(r -> choice_matches(r, typed), rows)
  made = new_branch_name(typed)
  isempty(made) || made in here ||
    push!(rows, (key=made, name="New branch $made", words=String[], short=isempty(current) ? "" : "from $current", how=:new))
  rows
end

"True when the row `r` of the list of branches is the branch that's checked out"
chosen(c::BranchChooser, r) = r.how == :here && r.key == Git.state(c.of).branch

"Show the list of the branches of the repository of the button `b` under it, with the keyboard in its field"
open_branches!(b::BranchButton, window) = begin
  e = editor(b)
  haskey(GIT_RUNS, b.root) && return handled
  c = node!(BranchChooser, e, :branch_chooser)
  stop_choosing!(c)
  c.of = b.root
  c.parts[:all] = Git.branches(b.root)
  input = choice_input(c)
  input.color = colours.ink
  input.text = ""
  input.anchor = input.cursor = 0
  c.asking, c.typed = :branch, ""
  c.rows = branch_rows(c.parts[:all], "", Git.state(b.root).branch)
  c.pick = something(findfirst(r -> chosen(c, r), c.rows), 1)
  focus(input)
  menu = ChoiceMenu(of=c, button=b)
  c.parts[:menu] = menu
  # Its left edge is in line with the button's, so it stays in the panel
  at = rect(b)
  anchor = at === nothing ? b : (at.left, at.top, BRANCH_LIST_W, at.height)
  popup!(window, menu, anchor=anchor, placement=:bottom, gap=9px, width=BRANCH_LIST_W, key=BRANCH_LIST,
         onclose=() -> stop_choosing!(c), theme=component_theme(e.zoom))
  redraw_in!(e, 0)
  handled
end

"Take the list of branches away. The keyboard goes back to the page."
stop_choosing!(c::BranchChooser) = begin
  c.asking === nothing && return handled
  c.asking = nothing
  c.rows = Any[]
  w = window_of(c)
  w === nothing && return handled
  close_popup!(w, BRANCH_LIST)
  w.focus === choice_input(c) && focus(editor(c))
  redraw_in!(editor(c), 0)   # the button loses the list's colour
  handled
end

"""
What happens in each frame to the list of branches: it closes when a click
somewhere else took the keyboard from its field, and it keeps the rows that
have the words in the field. New words pick the branch whose name starts with
them, or the first row.
"""
choosing_tick!(c::BranchChooser) = begin
  c.asking === nothing && return
  w = window_of(c)
  (w === nothing || w.focus !== choice_input(c)) && return stop_choosing!(c)
  typed = String(strip(choice_input(c).text))
  typed == c.typed && return
  c.typed = typed
  c.rows = branch_rows(c.parts[:all], typed, Git.state(c.of).branch)
  c.pick = something(findfirst(r -> startswith(lowercase(r.key), lowercase(typed)) && r.how != :new, c.rows), 1)
end

"The list of branches of the window `e`, in each frame"
branch_list_tick!(e) = (c = get(e.nodes, :branch_chooser, nothing); c === nothing || choosing_tick!(c); nothing)
each_frame!(branch_list_tick!)

"Take row `k` of the list of branches: git switches to its branch, or makes it first"
choose!(c::BranchChooser, k::Int) = begin
  (c.asking !== nothing && k in eachindex(c.rows)) || return stop_choosing!(c)
  r = c.rows[k]
  e = editor(c)
  stop_choosing!(c)
  chosen(c, r) || switch_branch!(e, c.of, r.key, r.how)
  handled
end

"""
Switch the repository at `root` to the branch `name`, for the window `e`. `how`
is `:here` for a branch of the repository, `:remote` for a branch of another
copy, like origin/main, which gets a branch here that follows it, or `:new`
for a new branch at the commit that's checked out. The repository's files are
saved first. git runs while the window draws, as a push does.
"""
switch_branch!(e, root, name, how=:here) = begin
  haskey(GIT_RUNS, root) && return e
  save_for_commit!(e, root, "", :all)
  s = Git.state(root)
  cmd = how == :new ? `switch -c $name` : how == :remote ? `switch --track $name` : `switch $name`
  job = try Git.start(root, cmd) catch; toast!((:git_send, root), "Couldn't switch", "git didn't start."); redraw_in!(e, 0); return e end
  untoast!((:git_send, root))
  to = how == :remote ? String(split(name, '/', limit=2)[end]) : String(name)
  GIT_RUNS[root] = (what=:switch, run=job, e=e, since=time(), branch=s.branch, follows=s.follows, to=to, how=how, from=String(name))
  redraw_in!(e, 0)
  e
end

"The files that git said `said` it would change, where they have changes that aren't committed"
lost_files(said) = [String(strip(l)) for l in split(said, '\n') if startswith(l, '\t')]

"What Ladder says when git's switch `r` ends: `done` is whether git did it, and `said` is what git printed"
switch_said(r, done, said) = begin
  done && r.how == :new && return "Made the branch $(r.to) at $(r.branch)'s last commit, and switched to it."
  done && r.how == :remote && return "Switched to $(r.to), a new branch that follows $(r.from)."
  done && return "Switched to $(r.to)."
  if occursin("would be overwritten", said)
    files = lost_files(said)
    which = isempty(files) ? "Files here have" : length(files) == 1 ? "$(only(files)) has" :
            join(files[1:end-1], ", ") * " and " * files[end] * " have"
    return "$which changes that aren't committed, and $(r.to) changes them too, so git didn't switch. Commit those changes first."
  end
  occursin("already exists", said) && return "A branch called $(r.to) is there already, so git didn't make one."
  occursin("not a valid branch name", said) && return "git doesn't take $(r.to) as a branch's name."
  "git couldn't switch to $(r.to): " * git_reason(said)
end

# --- push and pull in the command palette ----------------------------------------------------
#
# The command palette has Push and Pull while the file or the folder that the
# window shows is in a git repository. They do what the buttons of git's panel
# do, in that repository, so they work on a page where the panel doesn't show.
# While each branch has commits that the other hasn't, the palette has Merge
# and Rebase too: the ways to join them that the list under Pull has.
#
# Git's panel may not be in sight, so while git runs, a toast says what it
# does, like "Pushing main to origin/main…". When git ends, that toast says
# what came of it instead, as it does for the buttons.

"What the toast says while git does `what` in a repository where git says `s`"
sending_words(what, s) = begin
  s.known || return SENDING_WORDS[what]
  there = isempty(s.follows) ? "origin" : s.follows
  what == :push ? "Pushing $(s.branch) to $there…" :
  what == :merge ? "Merging $there into $(s.branch)…" :
  what == :rebase ? "Rebasing $(s.branch) onto $there…" :
  "Pulling the new commits of $there into $(s.branch)…"
end

"""
Start git's push (`what` is :push), pull (:pull), merge (:merge) or rebase
(:rebase) in the repository of what the window `e` shows, as the buttons of
git's panel do. A toast says what git does until it ends.
"""
send_from_palette!(e, what) = begin
  root = repo_of(e)
  isempty(root) && error("git doesn't keep $(basename(e.buf.path))")
  r = get(GIT_RUNS, root, nothing)
  r === nothing || error("git hasn't finished the $(r.what) that it's doing in this repository")
  s = Git.state(root)
  what != :push && s.known && isempty(s.follows) && error("$(s.branch) follows no branch, so there's nothing to pull")
  push_or_pull!(e, root, what)
  haskey(GIT_RUNS, root) || return nothing   # git didn't start, and Ladder said so
  # git's panel may not be in sight, so a toast says what git does until it ends, and then what came of it
  news!((:git_send, root), sending_words(what, s); lasts=Inf)
  nothing
end

"Send the branch's new commits to the branch that it follows, like origin/main"
push_branch!(e) = send_from_palette!(e, :push)
"Bring the new commits of the branch that this one follows, like origin/main"
pull_branch!(e) = send_from_palette!(e, :pull)
"Pull the commits of the branch that this one follows, and join the two with a new commit"
merge_branch!(e) = send_from_palette!(e, :merge)
"Pull the commits of the branch that this one follows, and make this branch's own commits again after them"
rebase_branch!(e) = send_from_palette!(e, :rebase)
add_command!(push_branch!, name=:push, title="Send the branch's new commits to the branch that it follows, like origin/main")
add_command!(pull_branch!, name=:pull, title="Bring the new commits of the branch that this one follows, like origin/main")
add_command!(merge_branch!, name=:merge, title="Pull the commits of the branch that this one follows, and join the two branches with a new commit")
add_command!(rebase_branch!, name=:rebase, title="Pull the commits of the branch that this one follows, and make this branch's own commits again after them")

# Push shows in any repository. Pull shows while the branch follows one, and Merge and Rebase while the two have gone apart.
works_here(e, ::Val{:push}) = !isempty(repo_of(e))
works_here(e, ::Val{:pull}) = (root = repo_of(e); !isempty(root) && (s = watch_git!(e, root); !s.known || !isempty(s.follows)))
works_here(e, ::Union{Val{:merge},Val{:rebase}}) = (root = repo_of(e); !isempty(root) && diverged(watch_git!(e, root)))
# --- commits from git's panel --------------------------------------------------------------
#
# Each file in the list of changes of git's panel has a tick box at its left.
# A tick puts the file's change in the next commit, as `git add` does, and a
# click on the box again takes it out. The ticks are git's own, so a file that
# `git add` put in the next commit somewhere else is ticked too.
#
# The Commit button at the right of the heading of the changes commits the
# ticked files: it says "Commit 2" for two of them. With no file ticked, it says
# "Commit all", and commits every changed file. The agent that Settings chose
# writes the message, or you do when the setting says so, as with the Commit
# button of the top bar.
# A file that a merge left in two forms has no tick box: a tick would tell git
# that you've chosen its lines.

"The tick box of a file in the list of changes of git's panel: ticked while the file's change is in the next commit"
@def mutable struct FileTick <: SemanticUI
  root::String = ""
  rel::String = ""   # the file's path from the repository's top folder
end

"True while the window is busy with a commit of the repository at `root`, or git runs there, so the ticks stay as they are"
committing(e, root) = (w = state_of(e, CommitState).writing; (w !== nothing && w.root == root) || haskey(GIT_RUNS, root))

describe(t::FileTick) = begin
  e = editor(t)
  on = t.rel in Git.state(t.root).staged
  still = committing(e, t.root)
  Box(width(18px), height(20px), radius(4px), Alignment.Center, name="Tick",
      background(!still && ishovered(t) ? colours.hover : clear),
    Icon(on ? "check2-square" : "square", size=13px, color=on ? colours.accent : colours.dim))
end

cursor(t::FileTick) = committing(editor(t), t.root) ? :arrow : :hand
onkey(t::FileTick, ::KeyPress{Keys.mouse_left}) = (tick_file!(editor(t), t.root, t.rel); handled)

"The tick box of the file at `rel` of the repository at `root`, whose change is `kind`, or a space as wide for a file that has none"
file_tick(e, root, rel, kind) = begin
  kind == :clash && return Box(width(18px))
  t = node!(FileTick, e, (:file_tick, root, rel))
  t.root, t.rel = root, rel
  t
end

"""
Put the change of the file at `rel` of the repository at `root` in the next
commit, or take it out when it's in. A window's changes to the file that
aren't saved are saved first, so the commit has them.
"""
tick_file!(e, root, rel) = begin
  committing(e, root) && return e
  s = Git.state(root)
  path = joinpath(root, rel)
  done, why = if rel in s.staged
    # Before the first commit there's nothing to put back, so git only forgets the file
    s.head == "(initial)" ? Git.act(root, `rm --cached -q -- $rel`) : Git.act(root, `restore --staged -- $rel`)
  else
    save_for_commit!(e, root, path, :file)
    Git.act(root, `add -- $rel`)
  end
  Git.forget!()
  done ? untoast!((:git_stage, root)) : toast!((:git_stage, root), "Couldn't update $(basename(rel))", "git couldn't do it: " * git_reason(why))
  redraw_in!(e, 0)
  e
end

"""
The Commit button of git's panel for the repository at `root`, where git says
`s` of it. It commits the ticked files, or every changed file when none is
ticked, and its words say which.
"""
commit_button(e, root, s) = begin
  n = count(rel -> rel in s.staged, keys(s.changes))
  b = node!(PageButton, e, (:git_button, root, :commit))
  w = state_of(e, CommitState).writing
  b.act = _ -> commit_scope!(e, n > 0 ? :staged : :all)
  b.icon = "check2"
  b.words = w !== nothing && w.root == root ? "Committing…" : n > 0 ? "Commit $n" : "Commit all"
  b.off = w !== nothing || haskey(GIT_RUNS, root) || !s.known
  b
end

describe(p::GitPanel) = begin
  e = editor(p)
  log = Git.commits(p.path, p.wanted)
  # When the last frame showed the list of commits scrolled near its end, ask git for more, unless it gave fewer than
  # it was asked for, which is all of them. Until it answers, the list stays as it is.
  # The last frame's height of the list counts only when it laid out this same list of commits.
  l = p.log
  if p.tree[1] === log && length(log) >= p.wanted && l.content_height > 0px && l.offset + l.viewport >= l.content_height - LOG_AHEAD
    p.wanted += LOG_STEP
    log = Git.commits(p.path, p.wanted)
  end
  # After the commits are asked for, so the window draws again soon while git gets them
  s = watch_git!(e, p.path)
  changes = Git.changed(s)
  change(rel, kind) = begin
    path = joinpath(p.path, rel)
    dir = dirname(rel)
    # A file shows with what changed in it marked. A file that's gone has nothing to show.
    act = ispath(path) ? (_ -> (show_changes!(e, path); nothing)) : nothing
    page_row!(p, (:change, rel), act,
      file_tick(e, p.path, rel, kind),
      Box(width(14px), label(GIT_LETTERS[kind], 12px, color=git_colour(kind), weight="Semibold")),
      Row(width(grow=grow), height(grow=grow), clip=true, child_gap=6px,
        Box(label(basename(rel), 13px)), (isempty(dir) ? () : (Box(label(dir, 12px, color=colours.faint)),))...),
      Box(label(GIT_WORDS[kind], 12px, color=colours.faint)))
  end
  # The branch's row is in the band at the top of the panel's card, level with the top bar's buttons, as
  # a SolidCraft design's tabs are. It stays there while the rest scrolls. At its right end is the button
  # that hides the panel, where the bar has it while the panel is hidden, so a second click shows it again.
  band = side_band(e)
  toggle = button(e, :right_panel, "git")
  toggle.icon = "git"
  # The branch's name is a button that shows the list of branches. Its words are in line with the words under it.
  name = node!(() -> BranchButton(root=p.path), e, (:git_branch, p.path))
  # The rest of the row moves the window when it's dragged, as the top bar does
  grip = node!(PanelGrip, e, (:git_grip, p.path))
  grip.inside = Box(width(grow=grow), height(grow=grow))
  sends = send_buttons(e, p.path, s)
  name.room = branch_room(e, p.path, s)
  branch = Row(width(grow=grow), (band > 0px ? (height(band), padding(0px, 4px, 0px, 12px)) : (padding(4px, 4px, 0px, 12px),))...,
               Alignment.Center, child_gap=8px, name, grip, sends, toggle)
  # Nothing in the panel makes it wider than its column: a name that's too long is cut off at its edge
  # The panel fills its height, and the last commits take what the parts over them leave, so most of the time
  # only they scroll. When the changes leave the commits less than `LOG_LEAST`, the whole panel scrolls too.
  Column(width(grow=grow), height(grow=grow), Alignment.Start, branch,
  # The panel has `PANEL_EDGE` at each side. The last commits' own scroll goes to the card's right edge, with that room
  # in it after the commits, so its scrollbar is where the panel's is, and not over the ends of the commits' words.
  reuse!(p.scroll, Column(width(grow=grow), height(grow=grow), Alignment.Start, padding(0px, 0px, 6px, PANEL_EDGE), clip_x=true, name="Git",
    Column(width(grow=grow), Alignment.Start, padding(0px, PANEL_EDGE, 0px, 0px),
      Column(width(grow=grow), Alignment.Start, padding(0px, 4px, 12px, 8px),
        Box(width(grow=grow), Alignment.Start, Text(follow_words(s), size=12px, family=SANS, color=colours.dim, wrap=WrapMode.words))),
      (isempty(changes) ? page_heading("Changes") :
       Row(width(grow=grow), Alignment.Center, child_gap=8px,
         page_heading("Changes  ·  $(length(changes))"), commit_button(e, p.path, s))),
      (!s.known ? (page_note("Asking git…"),) :
       isempty(changes) ? (page_note("No file has changed since the last commit."),) :
       [change(rel, kind) for (rel, kind) in changes])...,
      Box(height(14px)),
      page_heading("Last commits"),
      (isempty(log) ? (page_note(s.known ? "This repository has no commit yet." : "Asking git…"),) : ())...),
    (isempty(log) ? () :
     (reuse!(p.log, Column(width(grow=grow), Alignment.Start, padding(0px, PANEL_EDGE, 0px, 0px), panel_commits(p, s, log)...,
        # The older commits that the panel asked for come in under the ones it has
        (length(log) < p.wanted && Git.loading(p.path, p.wanted) ? (page_note("Asking git for older commits…"),) : ())...)),))...)))
end

"How much room git's panel leaves at each side of what it shows, inside its card"
const PANEL_EDGE = 10px

"How tall the last commits of git's panel are at the least, in their own scroll. The panel scrolls when its other parts leave them less."
const LOG_LEAST = 300px

"""
The lines of git's panel for the commits `log` of the repository at `root`,
with the tree that they make at their left: see `CommitLine`. `s` is what git
says of the repository, for the branch that's checked out. With `room`, the
width of the panel's list, the commits are on one line each when the words of
every one have `ONE_LINE_LEAST` beside the tree.

Each commit's words start right of the lanes that its own lines are in, so
they follow the shape of the tree, and a commit beside few branches has more
room than one beside many.
"""
tree_of_commits(e, root, s, log; rows=Git.tree(Git.landed(log)), room=0px) = begin
  words(r) = room - commit_left(row_lanes(r)) - ONE_LINE_END
  one = all(r -> words(r) >= ONE_LINE_LEAST, rows)
  [commit_line(e, root, c, r, row_lanes(r), s.branch, one ? num(words(r)) : 0.0) for (c, r) in zip(log, rows)]
end

"The lines of git's panel `p` for the commits `log`, as wide as its list. The tree of a list is worked out once."
panel_commits(p::GitPanel, s, log) = begin
  # A branch that GitHub squashed or rebased into the main branch has its line drawn into the commit that brought it in
  p.tree[1] === log || (p.tree = (log, Git.tree(Git.landed(log))))
  # The list is the card's inside less the panel's room at each side
  tree_of_commits(editor(p), p.path, s, log, rows=p.tree[2], room=side_inner(editor(p)) - 2PANEL_EDGE)
end

cursor(::GitPanel) = :arrow

# --- a commit's page -----------------------------------------------------------------------
#
# A click on a commit in git's panel shows what the commit holds, in the page
# beside the panel: its message, who made it and when, and the lines of each
# file that it changed, drawn as a block of changes draws them. The commit is
# lit in the panel. A click on it again, the arrow at the top of the page, or
# going back (⌘⌥←) shows the repository's files again. A click on a commit's
# file shows the file as it is now.
#
# A commit can change thousands of lines, so a file's lines start hidden when
# there are more than `OPEN_MOST` of them, or when the files over it already
# show `OPEN_ALL` lines. A click on the file's row shows them or hides them.

push!(BLOCK_ICONS, "arrow-left", "chevron-down", "chevron-right", "clipboard", "box-arrow-up-right")

"The most lines of a diff that a commit's file shows when its page opens. A file with more starts with its lines hidden."
const OPEN_MOST = 1500
"The most lines of a diff that all of a commit's files show together when its page opens"
const OPEN_ALL = 5000

"What the page of a repository shows in place of its files while a commit shows: see \"a commit's page\""
@def mutable struct CommitView <: SemanticUI
  root::String = ""
  hash::String = ""                          # the commit, as git's panel has it, or "" while the repository's files show
  at::String = ""                            # the folder whose page shows it: the repository's top folder, or a folder in it
  open::Dict{Int,Bool} = Dict{Int,Bool}()    # whether the lines of each file show, by the file's place in the commit
  views::Dict{Int,Any} = Dict{Int,Any}()     # the changes of each file whose lines have shown, by its place: a ChangesView
  tallies::Dict{Int,Tuple{Int,Int}} = Dict{Int,Tuple{Int,Int}}()   # how many lines each file gains and loses
  rows::Dict{Any,PageRow} = Dict{Any,PageRow}()
  parts::Dict{Any,Any} = Dict{Any,Any}()     # its buttons
  scroll::Scroll = Scroll(width(grow=grow), height(grow=grow), scrollbar_inset=0px)   # its scrollbar is at the page's right edge, as the editor's is
  wide::Float64 = 0.0                        # how wide the lines of the changes are, in this frame
end

"""
The commit of the repository at `root` that the page shows, or \"\" while it
shows the files. A commit shows only on the page of the folder where it was
clicked, the repository's top folder or a folder in it, so another folder's
page shows its files.
"""
shown_commit(e, root) = (v = get(e.nodes, (:commit, root), nothing); v === nothing || v.at != e.buf.path ? "" : v.hash)

"""
Show the commit `hash` of the repository at `root` in the page of the folder
that shows: the repository's top folder, or a folder in it. The commit that
shows already goes away again, and the folder's files show.
"""
show_commit!(e, root, hash) = begin
  v = node!(() -> CommitView(root=root), e, (:commit, root))
  v.hash = shown_commit(e, root) == hash ? "" : hash
  v.at = e.buf.path
  empty!(v.open); empty!(v.views); empty!(v.tallies); empty!(v.rows)
  v.scroll.offset = 0px
  redraw_in!(e, 0)
  e
end

"Show the repository's files in the page of the repository at `root` again, in place of a commit. It's true when a commit showed."
close_commit!(e, root) = isempty(shown_commit(e, root)) ? false : (show_commit!(e, root, shown_commit(e, root)); true)

"The page of a repository takes a step back of its own: from a commit to the repository's files"
page_back!(e, d::GitDirectory) = (root = repo_top(d); !isempty(root) && close_commit!(e, root))

"""
A commit in git's panel. A click shows what it holds in the page, and a click
on the commit that shows shows the repository's files again.

At its left is its part of the tree that the commits make, as `git log
--graph` draws it: a dot for the commit, in the lane of its branch, and the
lines that go down from it to the commits that it was made on. A merge's dot
is a ring, and the commit that's checked out has a ring round its dot. Each
branch has a colour of its own. The branches and the tags that are at the
commit are over its first line, in its colour: a branch here is filled in, and
a branch of another copy, like origin/main, has a line round it.
"""
@def mutable struct CommitLine <: SemanticUI
  root::String = ""
  commit::Git.Commit = Git.Commit()
  row::Git.TreeRow = Git.TreeRow()   # its row of the tree
  lanes::Int = 1                     # how many lanes its own part of the tree is in, so its words start right of them: see `row_lanes`
  branch::String = ""                # the branch that's checked out
  room::Float64 = 0.0                # how wide its words can be on one line, in px, or 0 for a commit over lines: see `commit_row`
end

"How far apart the lanes of the tree of commits are, in px"
const LANE_W = 14.0
"How far the middle of the first lane of the tree is from the left edge of a commit's line, in px"
const TREE_X = 12.0
"How much room a commit's line has over and under its words, in px. The lines of one commit's words are closer together than two commits are."
const COMMIT_PAD = 10.0
"How tall the box of a branch or a tag over a commit's first line is, in px"
const REF_H = 18.0

"""
How far down the line of `l` its dot is, in px: level with the middle of the
boxes of its branches, or with the middle of its first line of words
"""
dot_y(l::CommitLine) = l.room > 0 ? num(ONE_LINE_H) / 2 :
  COMMIT_PAD + (isempty(l.commit.refs) ? num(skia_cap_height(label("A", 13px))) / 2 : REF_H / 2)

"How far the words of a commit whose part of the tree is in `lanes` lanes start from the left edge of its line: right of the last lane"
commit_left(lanes) = px(TREE_X + LANE_W * (lanes - 0.5) + 8)

"""
How many lanes the row `r` of the tree of commits is in: the last lane that its
dot or one of its lines is in. A lane that's free in the row, with a branch's
line in a lane at its right, counts too.
"""
row_lanes(r) = max(r.lane, maximum(((a, b, _),) -> max(a, b), r.above, init=1), maximum(((a, b, _),) -> max(a, b), r.below, init=1))

"The colour of the branch `k` in the tree of commits: the colours of a chart's columns, in turn"
tree_colour(k) = (c = series_colours(); c[mod1(k, length(c))])

"The weight of the name of the branch or tag `r` over a commit of `l`: the branch that's checked out is bold"
ref_weight(l::CommitLine, r) = Git.ref_kind(r) == :branch && Git.ref_name(r) == l.branch ? "Bold" : "Semibold"

"The branches and the tags `refs` at the commit of `l`, as little boxes in a row. A row that's too long is cut off at its end."
ref_boxes(l::CommitLine, refs=l.commit.refs, size=width(grow=grow); names=Dict{String,String}()) = begin
  colour = tree_colour(l.row.hue)
  box(r) = begin
    kind = Git.ref_kind(r)
    words = label(get(names, r, Git.ref_name(r)), 11px, color=colour, weight=ref_weight(l, r))
    kind == :branch ? Box(height(REF_H * px), padding(6px, 0px), radius(4px), background(tint(colour, 0.16)), words) :
    kind == :tag ? Row(height(REF_H * px), padding(6px, 0px), radius(4px), child_gap=3px, border(1px, :solid, tint(colour, 0.45)),
                       Icon("tag", size=10px, color=colour), words) :
    Box(height(REF_H * px), padding(6px, 0px), radius(4px), border(1px, :solid, tint(colour, 0.45)), words)
  end
  Row(size, clip=true, child_gap=4px, Alignment.Center, map(box, refs)...)
end

"""
The branches and tags at the commit of `l` that fit in `most`, as a row of
boxes, and how wide it is. Those that don't fit are a count after the others,
like +2. The first is always there: its name is cut short with … when its
box is too wide. It's an empty tuple for a commit with none.
"""
ref_row(l::CommitLine, most) = begin
  refs = l.commit.refs
  isempty(refs) && return ((), 0px)
  shown, used = String[], 0px
  for (k, r) in enumerate(refs)
    wide = ref_wide(l, r) + (k > 1 ? 4px : 0px)
    k > 1 && used + wide + (k < length(refs) ? 24px : 0px) > most && break
    push!(shown, r)
    used += wide
  end
  hidden = length(refs) - length(shown)
  more = hidden > 0 ? measure(Face(SANS, "", 11px, colours.faint, false), "+$hidden") + 4px : 0px
  names = Dict{String,String}()
  if used + more > most && length(shown) == 1
    # Only the first is there, and it's too wide with the count of the others after it: its box keeps its end,
    # with what fits of its name
    r = only(shown)
    name, weight = Git.ref_name(r), ref_weight(l, r)
    face = Face(SANS, weight, 11px, colours.ink, false)
    edges = ref_wide(l, r) - px(ceil(num(measure(face, name))))
    names[r] = elide(name, 11px, most - more - edges, weight=weight)
    used = edges + px(ceil(num(measure(face, names[r]))))
  end
  boxes = min(used, most - more)
  ((Row(Alignment.Center, child_gap=4px, ref_boxes(l, shown, fixed(boxes), names=names),
      (hidden > 0 ? (label("+$hidden", 11px, color=colours.faint),) : ())...),), boxes + more)
end

"How wide the box of the branch or tag `r` at the commit of `l` is, as `ref_boxes` makes it"
ref_wide(l::CommitLine, r) = begin
  kind = Git.ref_kind(r)
  # The padding at each side, and the line round a box that isn't filled in, and a tag's icon
  px(ceil(num(measure(Face(SANS, ref_weight(l, r), 11px, colours.ink, false), Git.ref_name(r))))) + 12px +
    (kind == :branch ? 0px : 2px) + (kind == :tag ? 13px : 0px)
end

"How tall a commit on one line is in git's panel"
const ONE_LINE_H = 32px
"How much room a commit on one line has at its right end, as a commit over lines has"
const ONE_LINE_END = 8px
"The least width of the words of a commit on one line in git's panel, beside the tree: with less the words go over lines"
const ONE_LINE_LEAST = 360px
"How wide the room for when a commit on one line was made is, so the hashes after it line up"
const AGO_W = 62px
"How wide the round mark of a commit's author is"
const AUTHOR_W = 18px

"""
`s` with each word that's wider than `wide` at `size` cut short with …, so words
that go over lines never make their box wider than `wide`
"""
fit_words(s::AbstractString, size, wide) =
  # No letter is wider than 1.1 times the size, so a shorter word fits without being measured
  replace(s, r"\S+" => w -> length(w) * 1.1size <= wide ? w : elide(w, size, wide))

describe(l::CommitLine) = begin
  l.room > 0 && return commit_row(l)
  c = l.commit
  on = shown_commit(editor(l), l.root) == c.hash
  # The words start right of the last lane of its part of the tree. The first line can be long, so it wraps in the panel's width.
  # A Text's box ends at the foot of its last line's capitals, so the line under the
  # words is 8px lower than that, or the tails of g and y would touch it
  wide = side_inner(editor(l)) - 2PANEL_EDGE - commit_left(l.lanes) - 8px
  Column(width(grow=grow), padding(COMMIT_PAD * px, 8px, COMMIT_PAD * px, commit_left(l.lanes)), radius(6px), child_gap=5px, Alignment.Start, name="Commit",
         background(on ? colours.active : ishovered(l) ? colours.hover : clear),
    ref_row(l, wide)[1]...,
    # A word too long for a line, like a branch's name in a merge commit, ends with … where the line does. Else the
    # list of commits would be as wide as that word, and every commit's words would go past the panel's edge.
    Box(width(grow=grow), Alignment.Start, clip_x=true,
      Text(fit_words(c.subject, 13px, wide), size=13px, family=SANS, color=colours.ink, wrap=WrapMode.words)),
    # The line under it is cut off at the panel's edge, so a long name doesn't make the list wider than the panel
    Box(width(grow=grow), padding(3px, 0px, 0px, 0px), Alignment.Start, clip_x=true,
      label(c.hash * "  ·  " * c.author * "  ·  " * Git.ago(c.time), 11px, color=colours.faint)))
end

"""
A commit on one line, as a row of a table, when git's panel is wide enough: its
branches and tags, its first line cut short with … to fit, the round mark of
its author, when it was made, and its hash.
"""
commit_row(l::CommitLine) = begin
  c = l.commit
  on = shown_commit(editor(l), l.root) == c.hash
  hash_face = Face(CODE_FONT, CODE_STYLE, 11px, colours.faint, false)
  ends = AUTHOR_W + AGO_W + measure(hash_face, c.hash) + 3 * 8px
  room = px(l.room) - ends
  # The branches and tags take half the room at most, and the first line the rest
  refs, used = ref_row(l, room / 2)
  # The first line has the room that the others leave, so the parts after it line up in every row
  words = room - (isempty(refs) ? 0px : used + 8px)
  Row(width(grow=grow), height(ONE_LINE_H), padding(0px, ONE_LINE_END, 0px, commit_left(l.lanes)), radius(6px), child_gap=8px,
      Alignment.Center, name="Commit", background(on ? colours.active : ishovered(l) ? colours.hover : clear),
    refs...,
    Box(width(preferred=words, grow=grow), Alignment.Start, clip_x=true, label(elide(c.subject, 13px, words), 13px)),
    author_mark(c.author),
    Row(width(AGO_W), justify=Alignment.End, label(Git.ago(c.time), 11px, color=colours.faint)),
    Text(c.hash, size=11px, family=CODE_FONT, subfamily=CODE_STYLE, color=colours.faint, wrap=WrapMode.none))
end

"The round mark of the author `who` of a commit on one line: the first letter of the name, in a colour of the name's own"
author_mark(who) = begin
  colour = tree_colour(Int(hash(who) % 64) + 1)
  # The letter's Text is as wide as the circle, so it's centred in its own box
  Row(fixed(AUTHOR_W), height(AUTHOR_W), radius(AUTHOR_W / 2), background(tint(colour, 0.22)), Alignment.Center,
    Text(isempty(who) ? "?" : uppercase(string(first(who))), size=10px, family=SANS, subfamily="Semibold", color=colour,
         align=TextAlign.Center, wrap=WrapMode.none))
end

"""
Draw a line through the corners `ps`, with each corner rounded by `r` px at
the most: the tree of commits draws a line that goes to another lane this way
"""
bent_line(ctx, ps, colour, wide; r=6.0) = begin
  shape = Skia.sk_path_new()
  Skia.sk_path_move_to(shape, Float32(ps[1][1]), Float32(ps[1][2]))
  for k in 2:length(ps)-1
    before, corner, after = ps[k-1], ps[k], ps[k+1]
    d1, d2 = hypot((corner .- before)...), hypot((after .- corner)...)
    round = min(r, d1, d2)
    a = corner .+ (before .- corner) .* (round / max(d1, 1e-6))
    b = corner .+ (after .- corner) .* (round / max(d2, 1e-6))
    Skia.sk_path_line_to(shape, Float32(a[1]), Float32(a[2]))
    # A conic with this weight is a quarter of a circle
    Skia.sk_path_conic_to(shape, Float32(corner[1]), Float32(corner[2]), Float32(b[1]), Float32(b[2]), Float32(sqrt(0.5)))
  end
  Skia.sk_path_line_to(shape, Float32(ps[end][1]), Float32(ps[end][2]))
  paint = ink(colour, wide)
  Skia.sk_canvas_draw_path(ctx, shape, paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_path_delete(shape)
end

# The commit's part of the tree, over its line's background. Each line of the tree
# meets the same line in the rows over and under it, at the rows' edges.
draw(ctx, size, ui::ConcreteRect, l::CommitLine) = begin
  r = l.row
  top, bottom = num(ui.top), num(ui.top) + num(ui.height)
  y = top + dot_y(l)
  x(lane) = num(ui.left) + TREE_X + LANE_W * (lane - 1)
  with_clip(ctx, ui.left, ui.top, ui.width, ui.height) do
    # A line from the top that goes to the dot comes down its lane, then turns to the dot
    for (a, b, k) in r.above
      bent_line(ctx, a == b ? [(x(a), top), (x(a), y)] : [(x(a), top), (x(a), y), (x(b), y)], tree_colour(k), 1.5)
    end
    # A line from the dot to another lane goes across, then turns down
    for (a, b, k) in r.below
      bent_line(ctx, a == b ? [(x(a), y), (x(a), bottom)] : [(x(a), y), (x(b), y), (x(b), bottom)], tree_colour(k), 1.5)
    end
    colour = tree_colour(r.hue)
    # A merge has more than one line going down from its dot. So has a commit that brought in a branch's work, as GitHub
    # squashes it: see `Git.landed`.
    if count(((a, _, _),) -> a == r.lane, r.below) > 1
      # A merge's dot is a ring, filled with the panel's colour so the lines through it stop at its edge
      paint = ink(colours.float)
      Skia.sk_canvas_draw_circle(ctx, Float32(x(r.lane)), Float32(y), Float32(4.0), paint)
      Skia.sk_paint_delete(paint)
      paint = ink(colour, 1.5)
      Skia.sk_canvas_draw_circle(ctx, Float32(x(r.lane)), Float32(y), Float32(3.25), paint)
    else
      paint = ink(colour)
      Skia.sk_canvas_draw_circle(ctx, Float32(x(r.lane)), Float32(y), Float32(4.0), paint)
    end
    Skia.sk_paint_delete(paint)
    if l.commit.head
      paint = ink(colour, 1.5)
      Skia.sk_canvas_draw_circle(ctx, Float32(x(r.lane)), Float32(y), Float32(6.5), paint)
      Skia.sk_paint_delete(paint)
    end
  end
  nothing
end

cursor(::CommitLine) = :hand
onkey(l::CommitLine, ::KeyPress{Keys.mouse_left}) = (show_commit!(editor(l), l.root, l.commit.hash); handled)

"""
The line of git's panel for the commit `c` of the repository at `root`, with
its row `row` of the tree of `lanes` lanes. `branch` is the branch that's
checked out.
"""
commit_line(e, root, c, row=Git.TreeRow(), lanes=1, branch="", room=0.0) = begin
  l = node!(() -> CommitLine(root=root), e, (:commit_line, root, c.hash))
  l.commit, l.row, l.lanes, l.branch, l.room = c, row, lanes, branch, room
  l
end

"How wide the lines of the changes of `v` are, as the commit's page `p` lays them out: as wide as its column, less the line at each side"
diff_wide(p::CommitView, v::ChangesView) = p.wide - 2

"How many lines file `k` of the commit `s` gains and loses"
file_tally(v::CommitView, s, k) = get!(v.tallies, k) do
  added = removed = 0
  inside = false
  for l in view(s.diff, s.files[k].lines)
    inside |= startswith(l, "@@")
    inside || continue
    startswith(l, '+') && (added += 1)
    startswith(l, '-') && (removed += 1)
  end
  (added, removed)
end

"Which files of the commit `s` show their lines when its page opens: each one in order, until they would show too many"
open_first!(v::CommitView, s) = begin
  total = 0
  for (k, f) in enumerate(s.files)
    n = length(f.lines)
    # A file that isn't text has no lines, only words that say so
    v.open[k] = f.binary || (n <= OPEN_MOST && total + n <= OPEN_ALL)
    v.open[k] && (total += n)
  end
  v
end

"The changes of file `k` of the commit `s`, read once, as a block of changes that's only shown"
file_changes(v::CommitView, s, k) = get!(v.views, k) do
  lines = s.diff[s.files[k].lines]
  own!(v, ChangesView(data=Diffs.changes(lines), lines=lines))
end

"""
The message of a commit as lines to show: its paragraphs, each as one line,
since git wraps a message by hand. A line of a list, and a line like
`Co-Authored-By: …`, stays a line of its own.
"""
message_lines(message) = begin
  out = String[]
  for para in split(strip(message), r"\n\s*\n")
    for line in split(para, '\n')
      line = strip(line)
      isempty(line) && continue
      own = occursin(r"^([-*•]\s|\d+[.)]\s|[A-Za-z-]+:\s)", line)
      isempty(out) || own || out[end] == "" ? push!(out, String(line)) : (out[end] *= " " * line)
    end
    push!(out, "")   # an empty line ends a paragraph
  end
  isempty(out) || pop!(out)
  out
end

"When `t` was, as a date and a time, like `22 Nov 2026, 4:21 pm`"
commit_when(t) = replace(time_text("%-d %b %Y, %-I:%M %p", t), "AM" => "am", "PM" => "pm")

"What the commit's page says of file `f`, after its name: that it's new, deleted or moved"
touched_words(f) = f.kind == :new ? "New" : f.kind == :deleted ? "Deleted" : f.kind == :renamed ? "Moved from $(f.from)" : ""

"The part of the commit's page for file `k` of the commit `s`: a row with its name, then its lines"
commit_file(v::CommitView, e, s, k) = begin
  f = s.files[k]
  path = joinpath(v.root, f.path)
  open = get(v.open, k, false)
  dir = dirname(f.path)
  added, removed = file_tally(v, s, k)
  words = touched_words(f)
  head = page_row!(v, (:file, k), _ -> (v.open[k] = !open; redraw_in!(e, 0); nothing),
    Box(width(12px), Icon(open ? "chevron-down" : "chevron-right", size=10px, color=colours.dim)),
    Row(width(grow=grow), height(grow=grow), clip=true, child_gap=6px,
      Box(label(basename(f.path), 13px, weight="Semibold")),
      (isempty(dir) ? () : (Box(label(dir, 12px, color=colours.faint)),))...,
      (isempty(words) ? () : (Box(label(words, 12px, color=git_colour(f.kind))),))...),
    tally_words(added, removed)...,
    # The file as it is now. A file that's gone has nothing to show.
    (isfile(path) ? (block_button!(v, (:show, k), (:show, path), icon="box-arrow-up-right", tip="Show $(basename(f.path)) as it is now"),) : ())...)
  top = Box(width(grow=grow), padding(4px, 4px), background(colours.stripe), head)
  note(words) = Box(width(grow=grow), padding(12px, 10px), border(1px, :solid, colours.line)[:top], label(words, 12.5px, color=colours.dim))
  # A file whose lines have never shown says why they don't
  hidden = added + removed
  !open && !haskey(v.views, k) && hidden > 0 &&
    return Column(block_look()..., clip=true, name="File", top,
                  note("Its $(commas(hidden)) changed lines are hidden, as they're many. A click on its row shows them."))
  open || return Column(block_look()..., clip=true, name="File", top)
  c = file_changes(v, s, k)
  hunks = c.data.hunks
  # A file with no lines to show says why
  why = f.binary ? "Ladder can't show the lines of this file, because it isn't text." :
        !isempty(hunks) ? nothing :
        f.kind == :renamed ? "Its lines are the same as before." :
        f.kind == :new ? "It's an empty file." : "Its lines didn't change."
  why === nothing || return Column(block_look()..., clip=true, name="File", top, note(why))
  parts = Any[]
  for (j, h) in enumerate(hunks)
    place = lowercasefirst(Diffs.place(h))
    push!(parts, Row(width(grow=grow), height(26px), padding(12px, 0px), child_gap=8px, Alignment.Center, clip=true,
                     border(1px, :solid, colours.line)[:top], background(colours.block),
      Box(label(isempty(place) ? "" : uppercasefirst(place), 11.5px, color=colours.dim)),
      Row(width(grow=grow), height(grow=grow), clip=true,
          Box(Text(h.about, size=11.5px, family=codefont(), subfamily=codestyle(), color=colours.faint, wrap=WrapMode.none)))))
    push!(parts, block_part!(() -> HunkArea(of=c, k=j), c, (:hunk, j)))
  end
  Column(block_look()..., clip=true, name="File", top, parts...)
end

act!(v::CommitView, action, w) = begin
  e = editor(v)
  action[1] == :beside && return (beside!(e, action[2]); handled)
  action[1] == :copy && return (clipboard!(w, action[2]); handled)
  action[1] == :show && return (show_path!(e, action[2]); handled)
  action[1] == :close && return (close_commit!(e, v.root); handled)
  handled
end

describe(v::CommitView) = begin
  e = editor(v)
  s = Git.shown(v.root, v.hash)
  room, _ = page_room(e)
  # As wide as the room beside the sidebar and git's panel, since lines of code are long
  v.wide = max(num(room) - 2num(PAGE_X), 240.0)
  # It goes back to the folder where the commit was clicked
  back = block_button!(v, :close, (:close,), icon="arrow-left", words=basename(v.at),
                       tip=v.at == v.root ? "Show the repository's files again" : "Show the folder's files again")
  top = Row(width(grow=grow), back)
  body = if s === nothing
    (page_title("git", "No such commit", "git can't find the commit $(v.hash) in this repository."),)
  elseif !s.known
    redraw_in!(e, 0.1)   # git answers in a later frame
    (page_note("Asking git…"),)
  else
    isempty(v.open) && open_first!(v, s)
    lines = message_lines(s.message)
    added = sum(k -> file_tally(v, s, k)[1], eachindex(s.files), init=0)
    removed = sum(k -> file_tally(v, s, k)[2], eachindex(s.files), init=0)
    n = length(s.files)
    two = e.beside && v.wide - 2 >= BESIDE_LEAST
    narrow = v.wide - 2 < BESIDE_LEAST
    short = first(s.hash, 7)
    message = Column(width(grow=grow, max=e.widest * e.zoom), Alignment.Start, padding(8px, 0px, 18px, 8px), child_gap=8px,
      Box(width(grow=grow), Alignment.Start, Text(isempty(lines) ? "(No message)" : lines[1], size=22px, family=SANS, subfamily="Bold", color=colours.ink, wrap=WrapMode.words)),
      Row(child_gap=8px, Alignment.Center,
        Box(label(s.author * "  ·  " * commit_when(s.time), 13px, color=colours.dim)),
        block_button!(v, :copy, (:copy, s.hash), icon="clipboard", words=short, tip="Copy the commit's whole hash")),
      [isempty(l) ? Box(height(4px)) : Box(width(grow=grow), Alignment.Start, Text(l, size=14px, family=SANS, color=colours.ink, wrap=WrapMode.words))
       for l in lines[2:end]]...)
    bar = Row(width(grow=grow), height(34px), padding(0px, 0px, 0px, 8px), child_gap=8px, Alignment.Center,
      Box(label(n == 0 ? "No file changed" : n == 1 ? "1 file changed" : "$(commas(n)) files changed", 13px, color=colours.dim, weight="Semibold")),
      tally_words(added, removed)..., Box(width(grow=grow)),
      block_button!(v, :under, (:beside, false), icon="view-stacked", on=!two, tip="Show the new lines under the old lines"),
      block_button!(v, :beside, (:beside, true), icon="layout-split", on=two, off=narrow,
                    tip=narrow ? "The window is too narrow to show the old lines beside the new lines" : "Show the old lines beside the new lines"))
    (message, bar, [commit_file(v, e, s, k) for k in eachindex(s.files)]...)
  end
  reuse!(v.scroll, Row(width(grow=grow), Alignment.Start, justify=Alignment.Center, padding(PAGE_TOP, PAGE_X, PAGE_BOTTOM, PAGE_X),
    Column(width(px(v.wide)), Alignment.Start, child_gap=10px, name="Commit", top, body...)))
end

cursor(::CommitView) = :arrow

# --- a commit of the file that shows ---------------------------------------------------------
#
# While the window shows a file that git keeps, and the file has changes since
# the last commit, the top bar has a button with git's mark. A click commits
# the file with a message that the agent that Settings chose writes: see "an
# agent writes the commit's message". The palette's Commit takes words that you write. Run commits that
# file alone, as the window has it. The other files with changes stay as they
# are, and so does what git was given for the next commit of them.

"""
The change since the last commit of the file at `path`, as git said it last,
that a commit of the file alone can take: `:changed`, `:added` or `:new`. A
window with changes to the file that aren't saved makes it `:changed` too.
It's nothing for a file that git doesn't keep, one with no change, one with a
new name, and one that a merge left in two forms.
"""
commit_change(e, path::AbstractString) = begin
  (isempty(path) || !isfile(path)) && return nothing
  root = git_top(dirname(path))
  isempty(root) && return nothing
  kind = Git.mark(watch_git!(e, root), relpath(path, root))
  kind in (:changed, :added, :new) && return kind
  kind === nothing && any(o -> unsaved_in(o, path), with_windows(e)) ? :changed : nothing
end

"True when the window of `o` shows the file at `path`, with changes that aren't saved yet"
unsaved_in(o, path) = !isempty(o.buf.path) && dirty(o.buf) && writes(o.buf) && page_key(o.buf.path) == page_key(path)

"The editor `e` and the editor of each other window"
with_windows(e) = e in editors ? editors : Editor[e; editors]

"""
Commit the file `file` to its git repository, with the words `message`. The
commit holds that file alone, as its windows have it: changes that aren't
saved are saved first.
"""
commit_file!(e, file::FS.File, message::String) = begin
  path = path_of(file)
  words = strip(message)
  isempty(words) && error("Write what the commit changes")
  root = git_top(dirname(path))
  isempty(root) && error("git doesn't keep $(basename(path))")
  for o in with_windows(e)
    unsaved_in(o, path) && save!(o.buf)
  end
  # git is asked about the file now, not what it said some seconds ago, which can be from before a commit
  rel = relpath(path, root)
  kind = Git.mark(Git.read_status(something(Git.ask(root, `status --porcelain=v2 -z -- $rel`), "")), rel)
  kind in (:changed, :added, :new) || error("$(basename(path)) has no change to commit")
  # A file that git doesn't keep yet is added first. When the commit fails, git forgets it again.
  done, why = kind == :new ? Git.act(root, `add -- $rel`) : (true, "")
  done && ((done, why) = Git.act(root, `commit -m $words -- $rel`))
  !done && kind == :new && Git.act(root, `rm --cached -q -- $rel`)
  Git.forget!()
  redraw_in!(e, 0)
  done || error("git didn't commit it: " * String(first(split(isempty(strip(why)) ? "it gave no reason" : strip(why), '\n'))))
  untoast!(:commit)
  nothing
end
add_command!(commit_file!, name=:commit, title="Commit the file to its git repository, with words that say what changed")

# The palette lists Commit only while the file in focus has a change to commit
works_here(e, ::Val{:commit}) = begin
  focus = in_focus(e)
  k = findfirst(x -> x isa FS.File, focus)
  k !== nothing && commit_change(e, path_of(focus[k])) !== nothing
end
wide_words(::Val{:commit}) = true

"""
The button of the top bar that commits the file that shows, while it has a
change to commit, and the chevron beside it: see `commit_change`. While the
list under the chevron shows, the two are on the list's colour, as one tab of
the list's envelope: see `commit_envelope`.
"""
commit_part(e) = begin
  s = state_of(e, CommitState)
  s.writing === nothing && commit_change(e, e.buf.path) === nothing && return ()
  open = commit_list_open(e)
  s.button = button(e, :commit, "git")
  s.more === nothing && (s.more = own!(e, CommitMore()))
  (Row(Alignment.Center, name="Commit", radius(px(COMMIT_ROUND), px(COMMIT_ROUND), 0px, 0px), background(open ? found_colours().frame : clear),
       s.button, s.more),)
end

# --- an agent writes the commit's message --------------------------------------------------------
#
# A click on the Commit button saves the window's changes to the file, and
# gives the file's diff since the last commit to the agent that Settings
# chose, Claude Code unless you changed it, which writes the message as the
# repository's last messages are written. Then Ladder commits the file, and
# a toast says so. The button spins while the agent writes. When it can't
# write it, a toast says why, and the palette opens
# with Commit, for a message that you write. The words of the button and of
# the list name the agent.
#
# In agent mode, once you have talked with the agent beside the page, that
# agent writes the message, as it knows why the page changed: see
# `commit_talk`. The Commit button asks it in the conversation, after the
# turn that's under way, and the pane shows the question and the message. The
# diff goes with the question, though the pane doesn't show it. If you stop
# the agent, or it fails, nothing is committed. Before you have talked with
# it, the agent of Settings writes the message in a run of its own, as above.
#
# The chevron beside the button opens a list of the three ways to commit:
#
#   - Commit this file, as the button does.
#   - Commit part of this file shows what changed in the file itself, with a
#     tick box on each change. The Commit button then commits only the ticked
#     changes. The file stays as it is, so the changes that weren't ticked are
#     still changes after the commit.
#   - Commit all changed files commits every file that git's panel lists.
#
# Under them, a switch says who writes the message of each way: the agent, or
# you. With it on, a commit opens the palette for your words. It's a setting,
# so it stays as you leave it.

"The command that writes a commit's message from the diff that it reads on its stdin. Nothing means the command of the agent that Settings chose. A test puts a command of its own here."
const MESSAGE_COMMAND = Ref{Any}(nothing)

"The most of a diff that the agent reads for a message. A longer diff is cut short, and says so."
const MOST_DIFF = 60_000

"""
The command that writes the message of a commit of the repository at `root`
for the window of `e`, and what the command reads on its stdin: the agent
that Settings chose, asked for a message of `diff`. Claude Code reads the
diff on its stdin. An agent that doesn't, like Grok, gets it in its words.
"""
message_command(e, root, diff) = begin
  MESSAGE_COMMAND[] === nothing || return (`$(MESSAGE_COMMAND[]) $(message_prompt(root))`, diff)
  k = agent_kind(e.ai)
  k.piped ? (`$(kind_command(k, k.message)) $(message_prompt(root))`, diff) :
            (`$(kind_command(k, k.message)) $(message_prompt(root, piped=false) * "\n\nThe diff:\n\n" * diff)`, "")
end

"The last commit messages of the repository at `root`, the newest first, with no lines that say who helped"
recent_messages(root, n=5) = begin
  log = something(Git.ask(root, `log -$n --format=%B%x1e`), "")
  messages = String[]
  for m in split(log, '\x1e')
    lines = filter(l -> !occursin(r"^(Co-Authored-By|Claude-Session|Signed-off-by):"i, l), split(strip(m), '\n'))
    text = strip(join(lines, "\n"))
    isempty(text) || push!(messages, text)
  end
  messages
end

"What the agent is asked, for the message of a commit of the repository at `root`. With `piped` false, the diff comes after these words."
message_prompt(root; piped=true) = begin
  examples = recent_messages(root)
  "Write the git commit message for the change in the diff that $(piped ? "you read on stdin" : "comes at the end of these words"). " *
  "Write it as the recent messages of this repository are written: a first line of less than 72 characters " *
  "that says what the change does, and then a blank line and a short body only when the change needs one. " *
  "Reply with the message alone, with no quotes and no code fence. " *
  "Don't run any commands or tools, and don't change any files." *
  (isempty(examples) ? "" : "\n\nThe recent messages, newest first:\n\n" * join(examples, "\n\n---\n\n"))
end

"""
The words that Ladder gives the agent of a conversation for the message of a
commit of `what` (see `commit_now!`) in the repository at `root`, and the
diff `diff` of it: the words that the pane shows, and the rest, which it
doesn't. `name` is the file's name.
"""
talk_prompt(root, what, name, diff) = begin
  examples = recent_messages(root)
  of = what == :all ? "all the changed files" : what == :staged ? "the files that are ticked in git's panel" :
       what == :part ? "the ticked changes of $name" : name
  shown = "Write the commit message for $of."
  told = "The user clicked the Commit button in Ladder's top bar, and Ladder wrote these words for it. " *
    "Write the git commit message for the change in the diff at the end of these words: it's all that the commit holds. " *
    "You know from this conversation why some of it was made, so say what the change does, and why when that helps. " *
    "Write it as the recent messages of this repository are written: a first line of less than 72 characters " *
    "that says what the change does, and then a blank line and a short body only when the change needs one. " *
    "Reply with the message alone, with no words before or after it, no quotes and no code fence. " *
    "Don't run git and don't change a file: Ladder makes the commit with your reply." *
    (isempty(examples) ? "" : "\n\nThe recent messages, newest first:\n\n" * join(examples, "\n\n---\n\n")) *
    "\n\nThe diff:\n\n" * diff
  (shown, told)
end

"""
The message that the command `cmd` wrote from `input`, which it reads on its
stdin, with no code fence and no blank lines round it. It fails with what the
command said when it fails. `who` is the agent, by its name.
"""
read_message(cmd, input; who="Claude") = begin
  said = IOBuffer()
  out = try
    read(pipeline(cmd, stdin=IOBuffer(input), stderr=said), String)
  catch
    why = strip(String(take!(said)))
    error(isempty(why) ? "$who didn't write a message." : "$who didn't write a message: " * first(split(why, '\n')))
  end
  clean_message(out; who)
end

"The message in `out`, what the agent `who` wrote, with no code fence, no blank lines round it, no line that says who helped, and a blank line after its first line when more lines follow. It fails when that leaves nothing."
clean_message(out; who="Claude") = begin
  text = strip(replace(strip(out), r"^```[a-z]*\n" => "", r"\n```$" => ""))
  # Claude adds a line that says it wrote the commit with you. It wrote the message, not the change, so the line goes.
  lines = filter(l -> !occursin(r"^(Co-Authored-By|Claude-Session):"i, l), split(text, '\n'))
  # git takes the lines up to the first blank one as the first line, so the body starts after a blank line
  length(lines) > 1 && !isempty(strip(lines[2])) && insert!(lines, 2, "")
  text = strip(join(lines, "\n"))
  isempty(text) && error("$who wrote an empty message.")
  String(text)
end

"The diff of `rel` from the text `was` to the text `now`, as git writes it"
text_diff(rel, was, now) = join(change_diff(rel, was, now), "\n")

"The diff of a new untracked file `f` in `root`, or a short binary-file note when it isn't UTF-8 text"
fresh_file_diff(root, f) = begin
  bytes = try read(joinpath(root, f)) catch; UInt8[] end
  (0x00 in bytes || !isvalid(String, bytes)) && return "diff --git a/$f b/$f\nnew file\nBinary files /dev/null and b/$f differ"
  text_diff(f, "", String(bytes))
end

"Short summary of all changed files when a diff is too long to pass in full"
diff_summary(root, what, fresh) = begin
  stat = what == :all ? something(Git.ask(root, `diff --stat HEAD`), "") :
         what == :staged ? something(Git.ask(root, `diff --cached --stat`), "") : ""
  parts = String[]
  isempty(strip(stat)) || push!(parts, strip(stat))
  isempty(fresh) || push!(parts, "New files:\n" * join(fresh, "\n"))
  isempty(parts) ? "" : "Summary of all changed files:\n" * join(parts, "\n\n") * "\n\n"
end

"The text of the file at `rel` in the last commit of the repository at `root`, or \"\" for a file that it hasn't got"
committed_text(root, rel) = something(Git.at_commit(root, "HEAD", rel), "")

"The lines `old` with the changes `chosen` made, each a run of old lines and the new lines that take their place"
with_changes(old, new, chosen) = begin
  out = copy(old)
  # From the bottom, so that the changes above keep their places
  for (o, n) in sort(chosen, by=c -> -first(c[1]))
    splice!(out, o, new[n])
  end
  out
end

"""
Start a commit of the window's file with a message that the agent writes: of the
whole file with `:file`, of every changed file of its repository with
`:all`, of the ticked changes of the file with `:part`, or of the files that
are ticked in git's panel with `:staged`. Changes that aren't saved are saved
first. The agent writes while the window goes on, and `commit_tick!` commits
when the message comes. The agent is the one of the conversation beside the
page, once you have talked with it, else the one that Settings chose.
"""
commit_now!(e, what::Symbol) = begin
  state_of(e, CommitState).writing === nothing || return e   # one at a time
  try
    path = e.buf.path
    root = repo_of(e)
    isempty(root) && error("git doesn't keep $(basename(path))")
    save_for_commit!(e, root, path, what)
    rel = relpath(realpath(path), realpath(root))
    part = nothing
    fresh = String[]
    diff = if what == :all
      tracked = something(Git.ask(root, `diff HEAD`), "")
      fresh = String.(split(something(Git.ask(root, `ls-files --others --exclude-standard`), ""), '\n', keepempty=false))
      # A file that git doesn't keep yet has no diff of its own, so its lines are the diff
      join([tracked; [fresh_file_diff(root, f) for f in first(fresh, 20)]], "\n")
    elseif what == :part
      part, diff = ticked_text(e, rel)
      diff
    elseif what == :staged
      something(Git.ask(root, `diff --cached`), "")
    else
      text_diff(rel, committed_text(root, rel), read(path, String))
    end
    what == :staged && isempty(strip(diff)) && error("Tick the files to commit.")
    isempty(strip(diff)) && error("$(what == :all ? basename(root) : basename(path)) has no change to commit.")
    if length(diff) > MOST_DIFF
      summary = diff_summary(root, what, fresh)
      room = max(0, MOST_DIFF - length(summary))
      diff = summary * first(diff, room) * "\n… (the diff goes on)"
    end
    talk = commit_talk(e)
    who = talk === nothing ? e.ai : talk.session.agent
    task = if talk === nothing
      cmd, input = message_command(e, root, diff)
      Threads.@spawn read_message(cmd, input; who=who)
    else
      # The agent of the conversation writes it. Its session lives on this thread, so the task does too.
      shown, told = talk_prompt(root, what, basename(path), diff)
      @async clean_message(ask_talk!(talk, shown, told); who)
    end
    untoast!(:commit)
    state_of(e, CommitState).writing = (task=task, what=what, root=root, path=path, rel=rel, part=part, who=who)
    redraw_in!(e, 0.05)
  catch err
    toast!(:commit, "Couldn't commit", trouble(err))
    redraw_in!(e, 0)
  end
  e
end

"""
The top folder of the repository of what the window `e` shows: a file, or a
folder like a repository's page. It's "" when git keeps neither.
"""
repo_of(e) = repo_at(e.buf.path)
"The top folder of the repository of the file or folder at `path`, or \"\" when git keeps neither"
repo_at(path) = isempty(path) ? "" : git_top(isdir(path) ? path : dirname(path))

"Save the windows' changes that a commit of `what` takes: those of the file at `path`, or with `:all` those of every file of the repository at `root`"
save_for_commit!(e, root, path, what) = begin
  for o in with_windows(e)
    b = o.buf
    what == :all ? (startswith(b.path, root * "/") && dirty(b) && writes(b) && save!(b)) : (unsaved_in(o, path) && save!(b))
  end
  Git.forget!()   # git is asked again, since what it said can be from before the save
end

"The text of the window's file at `rel` with only its ticked changes, as a commit of them has it, and the diff of that from the last commit"
ticked_text(e, rel) = begin
  d = diff_now(e)
  chosen = d === nothing ? [] : [d.changes[k] for k in ticked(e)]
  isempty(chosen) && error("Tick the changes to commit.")
  part = join(with_changes(d.old, e.buf.lines, chosen), "\n")
  (part, text_diff(rel, join(d.old, "\n"), part))
end

"""
Commit the window's file with `:file`, its ticked changes with `:part`, every
changed file of its repository with `:all`, or the files that are ticked in
git's panel with `:staged`. The agent writes the message, unless the setting says
that you write it. Then the palette asks for it.
"""
commit_scope!(e, what::Symbol) = begin
  e.own || return commit_now!(e, what)
  # The keyboard goes to the page first, so the file that shows is the one in focus, not a row of the sidebar
  focus(e)
  open_palette!(e, what == :file ? :commit : what == :all ? :commit_all : what == :staged ? :commit_staged : :commit_ticked)
  e
end

# The Commit button of the top bar. In agent mode, once you have talked with
# the agent beside the page, the button asks that agent for the commit's
# message in the conversation, as it knows why the page changed. See "an agent
# writes the commit's message", and `commit_talk` and `ask_talk!` in agent/pane.jl.

"Who writes the message of a commit from the Commit button of `e`, in words that go after what it commits"
message_by(e) = e.own ? ", with a message that you write" :
  (p = commit_talk(e); p === nothing ? ", with a message that $(e.ai) writes" : ", with a message that $(p.session.agent) writes in the conversation")

# A click commits the file with a message that the agent of the conversation beside the page writes, or else the
# agent that Settings chose, or that you write when the setting says so. While ticked changes are chosen, it commits only those.
BUTTONS[:commit] = ButtonSpec(run=e -> commit_scope!(e, choosing(e) ? :part : :file), off=e -> choosing(e) && isempty(ticked(e)), strong=false,
                              busy=e -> state_of(e, CommitState).writing !== nothing,
                              tip=e -> (w = state_of(e, CommitState).writing) !== nothing ? "$(w.who) is writing the commit message…" :
                                       (!choosing(e) ? "Commit $(basename(e.buf.path))" :
                                        (n = length(ticked(e)); n == 0 ? "Tick the changes to commit" : n == 1 ? "Commit the ticked change" : "Commit the $n ticked changes")) *
                                       (choosing(e) && isempty(ticked(e)) ? "" : message_by(e)))

"Commit every file of the repository that has a change, with words that say what changed"
commit_all_files!(e, message::String) = begin
  words = strip(message)
  isempty(words) && error("Write what the commit changes")
  root = repo_of(e)
  isempty(root) && error("git doesn't keep $(basename(e.buf.path))")
  save_for_commit!(e, root, e.buf.path, :all)
  commit_all!(e, root, String(words))
  news!(:commit, "Committed all changed files", first_line(words))
  nothing
end
add_command!(commit_all_files!, name=:commit_all, title="Commit every changed file of the repository, with words that say what changed")

"Commit the files that are ticked in git's panel, with words that say what changed"
commit_staged_files!(e, message::String) = begin
  words = strip(message)
  isempty(words) && error("Write what the commit changes")
  root = repo_of(e)
  isempty(root) && error("git doesn't keep $(basename(e.buf.path))")
  commit_staged!(e, root, String(words))
  news!(:commit, "Committed the ticked files", first_line(words))
  nothing
end
add_command!(commit_staged_files!, name=:commit_staged, title="Commit the files that are ticked in git's panel, with words that say what changed")

"Commit the ticked changes of the file, with words that say what they change. The file keeps the changes that aren't ticked."
commit_ticked!(e, message::String) = begin
  words = strip(message)
  isempty(words) && error("Write what the commit changes")
  path = e.buf.path
  root = git_top(dirname(path))
  isempty(root) && error("git doesn't keep $(basename(path))")
  save_for_commit!(e, root, path, :part)
  rel = relpath(realpath(path), realpath(root))
  part, _ = ticked_text(e, rel)
  commit_text!(e, root, rel, part, String(words))
  news!(:commit, "Committed the ticked changes of $(basename(path))", first_line(words))
  nothing
end
add_command!(commit_ticked!, name=:commit_ticked, title="Commit the ticked changes of the file, with words that say what they change")

# The palette lists these while they have something to commit
works_here(e, ::Val{:commit_all}) = (root = repo_of(e); !isempty(root) && !isempty(watch_git!(e, root).changes))
works_here(e, ::Val{:commit_ticked}) = choosing(e) && !isempty(ticked(e))
works_here(e, ::Val{:commit_staged}) = (root = repo_of(e); !isempty(root) && !isempty(watch_git!(e, root).staged))
wide_words(::Val{:commit_all}) = true
wide_words(::Val{:commit_ticked}) = true
wide_words(::Val{:commit_staged}) = true
"The first line of a commit's message `m`"
first_line(m) = String(strip(first(split(m, '\n'))))

"Commit what `commit_now!` started, once the agent has written its message. Each window does this in each frame."
commit_tick!(e) = begin
  w = state_of(e, CommitState).writing
  w === nothing && return
  istaskdone(w.task) || return (yield(); redraw_in!(e, 0.05))   # the button spins, and the task that reads the agent gets its turn
  state_of(e, CommitState).writing = nothing
  message = try
    fetch(w.task)
  catch err
    err = err isa TaskFailedException ? err.task.exception : err
    toast!(:commit, "Couldn't write commit message", trouble(err))
    redraw_in!(e, 0)
    # A message that you write commits the whole file, as the button did before
    w.what == :file && (focus(e); open_palette!(e, :commit))
    return
  end
  try
    w.what == :file ? commit_file!(e, FS.File(w.path), message) :
    w.what == :all ? commit_all!(e, w.root, message) :
    w.what == :staged ? commit_staged!(e, w.root, message) : commit_text!(e, w.root, w.rel, w.part, message)
    what = w.what == :all ? "all changed files" : w.what == :staged ? "the ticked files" : basename(w.path)
    news!(:commit, "Committed $what", first_line(message))
  catch err
    toast!(:commit, "Couldn't commit", trouble(err))
    redraw_in!(e, 0)
  end
  nothing
end

each_frame!(commit_tick!)

"Commit what git has for the next commit of the repository at `root`, the files that are ticked in git's panel, with the message `message`"
commit_staged!(e, root, message) = begin
  done, why = Git.act(root, `commit -m $message`)
  Git.forget!()
  redraw_in!(e, 0)
  done || error("git didn't commit them: " * String(first(split(isempty(strip(why)) ? "it gave no reason" : strip(why), '\n'))))
  nothing
end

"Commit every file of the repository at `root` that has a change, with the message `message`"
commit_all!(e, root, message) = begin
  done, why = Git.act(root, `add -A`)
  done && ((done, why) = Git.act(root, `commit -m $message`))
  Git.forget!()
  redraw_in!(e, 0)
  done || error("git didn't commit them: " * String(first(split(isempty(strip(why)) ? "it gave no reason" : strip(why), '\n'))))
  nothing
end

"Commit the text `text` as the file at `rel` of the repository at `root`, and leave the file as it is. The window stops choosing changes."
commit_text!(e, root, rel, text, message) = begin
  done, why = Git.commit_text(root, rel, text, message)
  Git.forget!()
  state_of(e, CommitState).choosing = nothing
  redraw_in!(e, 0)
  done || error("git didn't commit it: " * why)
  nothing
end

# --- choosing the changes to commit ---

"True while the window shows a tick box on each change of its file, for a commit of the ticked ones"
choosing(e) = (c = state_of(e, CommitState).choosing; c !== nothing && c.path == e.buf.path && diffing(e))

"Show what changed in the file, with a tick box on each change, or stop"
choose_changes!(e) = begin
  if choosing(e)
    state_of(e, CommitState).choosing = nothing
  else
    state_of(e, DiffState).path = e.buf.path
    state_of(e, CommitState).choosing = (path=e.buf.path, ticked=Set{Any}())
  end
  redraw_in!(e, 0)
  e
end

"What keeps the tick of change `k` of the file: its old lines and its new lines, so the tick stays with the change while the lines above it move"
tick_key(e, d, k) = ((o, n) = d.changes[k]; (d.old[o], e.buf.lines[n]))

"The numbers of the changes of the file that are ticked, from the top"
ticked(e) = begin
  choosing(e) || return Int[]
  d = diff_now(e)
  d === nothing && return Int[]
  set = state_of(e, CommitState).choosing.ticked
  [k for k in eachindex(d.changes) if tick_key(e, d, k) in set]
end

"A tick box over the page beside one change of the file, while the window chooses the changes to commit"
@def mutable struct TickChange <: SemanticUI
  k::Int = 0   # which change of the file, from the top
end

describe(t::TickChange) = begin
  e = editor(t)
  on = t.k in ticked(e)
  Box(height(20px), padding(7px, 0px), radius(5px), name="Tick", background(ishovered(t) ? colours.active : colours.hover),
    Row(child_gap=4px, Icon(on ? "check2-square" : "square", size=11px, color=on ? colours.accent : colours.dim),
        Box(label("Commit", 11px, color=colours.dim))))
end

cursor(::TickChange) = :hand
onkey(t::TickChange, ::KeyPress{Keys.mouse_left}) = begin
  e = editor(t)
  d = diff_now(e)
  (d === nothing || !choosing(e) || t.k > length(d.changes)) && return handled
  key = tick_key(e, d, t.k)
  set = state_of(e, CommitState).choosing.ticked
  key in set ? delete!(set, key) : push!(set, key)
  redraw_in!(e, 0)
  handled
end

# --- the list under the chevron beside the Commit button ---
#
# It has the colours of the other lists that float beside what they're for,
# like the list of a filter's tables: see `float_list`. One outline goes round
# the list, curves in at its top and goes round the Commit button and the
# chevron, so the buttons are a tab of the list, as Centient's lists wrap the
# button that opened them. A click on a way commits that way. Commit part of
# this file shows the tick boxes, and the Commit button commits the ticked
# changes. The switch under them stays open for another click.

"The chevron beside the Commit button: a click shows the list of the ways to commit"
@def mutable struct CommitMore <: SemanticUI end

"What a window keeps of a commit that it makes from the Commit button, between frames"
@def mutable struct CommitState
  # The commit whose message an agent is writing: `task`, the task that reads the agent, `what`, what it commits,
  # `root`, `path`, `rel` and `part`, the repository, the file, its place there and the ticked text, and `who`, the agent.
  # Nothing while no commit waits for its message.
  writing::Union{Nothing,NamedTuple} = nothing
  choosing::Union{Nothing,@NamedTuple{path::String, ticked::Set{Any}}} = nothing   # the file whose changes have tick boxes, and the ticked ones: see `tick_key`
  button::Union{Nothing,ToolButton} = nothing   # the Commit button of the top bar, once it has shown
  more::Union{Nothing,CommitMore} = nothing     # the chevron beside it, once it has shown
end

describe(c::CommitMore) =
  Box(width(16px), height(28px), radius(6px), Alignment.Center, name="CommitMore", background(ishovered(c) ? colours.hover : clear),
    Icon("chevron-down", size=10px, color=colours.dim))

cursor(::CommitMore) = :hand

onkey(c::CommitMore, ev::KeyPress{Keys.mouse_left}) = (open_commit_list!(editor(c), ev.window); handled)

const COMMIT_LIST = :commit_list   # the key of the list's popup
const COMMIT_WAYS = (:file, :part, :all)
const COMMIT_LIST_W = 280px        # how wide the list is
const COMMIT_GAP = 6.0             # px between the buttons and the list, where the outline curves in to the buttons
const COMMIT_ROUND = 6.0           # px: how round the top corners of the buttons' tab are

"The list under the chevron: the three ways to commit, and the switch that says who writes the message"
@def mutable struct CommitList <: SemanticUI
  side::Symbol = :bottom   # where it is beside the chevron, for its caret
end

"A row of the list under the chevron, that commits one way"
@def mutable struct CommitWay <: SemanticUI
  way::Symbol = :file
end

"The row of the list with the switch. On, you write the message of each commit. Off, the agent that Settings chose does."
@def mutable struct OwnMessage <: SemanticUI end

"True while the list of the ways to commit shows under the chevron"
commit_list_open(e) = (w = window_of(e); w !== nothing && any(p -> p.key == COMMIT_LIST, popups(w)))

"Where the Commit button and its chevron are in the window, as one rectangle in px, or nothing before both are drawn"
commit_target(e) = begin
  s = state_of(e, CommitState)
  b, c = s.button, s.more
  (b === nothing || c === nothing) && return nothing
  rb, rc = rect(b), rect(c)
  (rb === nothing || rc === nothing) && return nothing
  (x=num(rb.left), y=num(rb.top), w=num(rc.left + rc.width - rb.left), h=num(rb.height))
end

"Show the list of the ways to commit under the chevron, or take it away when it shows"
open_commit_list!(e, w) = begin
  commit_list_open(e) && return (close_popup!(w, COMMIT_LIST); handled)
  t = commit_target(e)
  t === nothing && return handled
  list = node!(CommitList, e, :commit_list)
  # The list's right edge is in line with the chevron's, so the outline goes straight down that side
  anchor = (px(t.x + t.w) - COMMIT_LIST_W, px(t.y), COMMIT_LIST_W, px(t.h))
  popup!(w, list, anchor=anchor, placement=:below, gap=px(COMMIT_GAP), width=COMMIT_LIST_W, key=COMMIT_LIST, theme=component_theme(e.zoom))
  redraw_in!(e, 0)   # the buttons take the list's colour
  handled
end

describe(l::CommitList) = begin
  e = editor(l)
  c = found_colours()
  ways = [node!(() -> CommitWay(way=w), e, (:commit_way, w)) for w in COMMIT_WAYS]
  # The envelope is under the rows, with its colour, its line and its shadow
  Stack(width(grow=grow), Alignment.Start, name="CommitList",
    node!(CommitEnvelope, e, :commit_envelope),
    Box(width(grow=grow), padding(6px),
      Column(width(grow=grow), Alignment.Start, child_gap=2px,
        ways...,
        Box(width(grow=grow), padding(8px, 4px), Box(width(grow=grow), height(1px), background(c.rule))),
        node!(OwnMessage, e, :own_message))))
end

"What draws the envelope of the list under the chevron, under the list's rows. It's as big as the list."
@def mutable struct CommitEnvelope <: SemanticUI end
describe(::CommitEnvelope) = Box(width(grow=grow), height(grow=grow), name="Envelope")

placed!(l::CommitList, side) = (l.side = side; nothing)
# The list draws nothing itself: its envelope is drawn under its rows, by `CommitEnvelope`. A node's own `draw`
# comes after its rows, so an envelope drawn here would hide them. A window that loaded the code when the list drew
# its envelope itself still has that method until this one takes its place.
draw(ctx, size, ui::ConcreteRect, ::CommitList) = nothing

"""
The outline of the list `frame` under the buttons `target`, as the places
along it, and the outline of what has the list's colour. It goes round the
list, curves in to the buttons' sides and goes round their top, so the list
and the buttons are one shape. It's the shape of the palette's list over a
chip, upside down: see `lens_shapes`.
"""
commit_envelope(frame, target) = begin
  flip(p) = (p[1], -p[2])
  f = (x=frame.x, y=-(frame.y + frame.h), w=frame.w, h=frame.h)
  t = (x=target.x, y=-(target.y + target.h), w=target.w, h=target.h)
  outline, inside, closed = lens_shapes((frame=f, target=t, kind=:chip, round=COMMIT_ROUND))
  (map(flip, outline), map(flip, inside), closed)
end

draw(ctx, size, ui::ConcreteRect, l::CommitEnvelope) = (t = commit_target(editor(l)); t === nothing || draw_envelope(ctx, ui, t); nothing)

"""
Draw the envelope of a list as big as `ui` under the buttons at `t`, a
rectangle in px: the list's shadow, its colour, and its outline, which goes
round the buttons too, as `commit_envelope` says
"""
draw_envelope(ctx, ui, t) = begin
  c = found_colours()
  f = (x=num(ui.left), y=num(ui.top), w=num(ui.width), h=num(ui.height))
  outline, inside, closed = commit_envelope(f, t)
  # The list's shadow, which doesn't fall on the top bar
  with_clip(ctx, 0px, px(t.y + t.h), px(f.x + f.w + 40), px(f.y + f.h + 40)) do
    shade = ink(RGBA(0, 0, 0, dark_page() ? 0.5 : 0.14))
    blur = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, 9f0, true)
    Skia.sk_paint_set_maskfilter(shade, blur)
    shape = path_through([(f.x, f.y + 4); (f.x + f.w, f.y + 4); (f.x + f.w, f.y + f.h + 4); (f.x, f.y + f.h + 4)], true)
    Skia.sk_canvas_draw_path(ctx, shape, shade)
    Skia.sk_path_delete(shape)
    Skia.sk_maskfilter_unref(blur)
    Skia.sk_paint_delete(shade)
  end
  paint = ink(c.frame)
  shape = path_through(inside, true)
  Skia.sk_canvas_draw_path(ctx, shape, paint)
  Skia.sk_path_delete(shape)
  Skia.sk_paint_delete(paint)
  trace(ctx, outline, c.line, 1; closed)
end

"What the row of the way `way` says, and the word at its right"
way_words(e, way) = begin
  way == :file && return ("Commit this file", basename(e.buf.path))
  if way == :part
    choosing(e) || return ("Commit part of this file", "")
    n = length(ticked(e))
    return ("Stop choosing changes", n == 0 ? "none ticked" : "$n ticked")
  end
  root = git_top(dirname(e.buf.path))
  n = isempty(root) ? 0 : length(watch_git!(e, root).changes)
  ("Commit all changed files", n == 1 ? "1 file" : "$n files")
end

describe(r::CommitWay) = begin
  words, note = way_words(editor(r), r.way)
  float_row(words, note, picked=ishovered(r))
end
cursor(::CommitWay) = :hand

onkey(r::CommitWay, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(r)
  close_popup!(ev.window, COMMIT_LIST)
  state_of(e, CommitState).writing === nothing || return handled   # the agent is writing a message
  r.way == :part ? choose_changes!(e) : commit_scope!(e, r.way)
  handled
end

"A switch, on or off, as a `Toggle` of UI.jl looks"
switch_look(on) =
  Row(width(30px), height(18px), radius(9px), padding(2px), Alignment.Center, justify=on ? Alignment.End : Alignment.Start,
      background(on ? colours.accent : found_colours().line),
    Box(width(14px), height(14px), radius(7px), background(colorant"white")))

describe(o::OwnMessage) = begin
  e = editor(o)
  c = found_colours()
  Row(width(grow=grow), height(FLOAT_ROW), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(ishovered(o) ? c.pick : c.frame),
    Row(width(grow=grow), height(grow=grow), Alignment.Center, clip=true, label("Write the message myself", 13px, color=c.ink)),
    switch_look(e.own))
end

cursor(::OwnMessage) = :hand
onkey(o::OwnMessage, ::KeyPress{Keys.mouse_left}) = (e = editor(o); e.own = !e.own; save_settings!(e); redraw_in!(e, 0); handled)

push!(BLOCK_ICONS, "chevron-down", "square", "check2-square")

# --- what changed in the file that shows ------------------------------------------------------
#
# Beside the Commit button, a button with a diff's mark shows what changed in
# the file since the last commit, in the file itself, as Zed shows it:
#
#   - The lines that are new or changed have a green background, and a green
#     bar in the margin.
#   - The lines that went show in red under the line before them, in the font
#     of code, with a red bar in the margin. They aren't part of the text. A
#     click on them puts the caret at the end of the line above.
#   - A button at the right end of the first line of each change puts the last
#     commit's lines back in its place, as one edit that ⌘Z takes back.
#   - A block that shows a file with a change of its own since the last
#     commit, like a `view` block of it, has that change's colour over its
#     box, a line of it round the box, and a bar in the margin: orange for a
#     changed file. The block's lines are the same, so nothing else would mark
#     it. The button shows for a page with no change too, while such a block
#     is on it. A block of an extension says which file it shows with
#     `block_file`.
#
# The changes follow what you type. The button is shaded while they show, and
# a click on it hides them. They show for that file until then.
#
# While the changes show, two chevrons beside the button, one over the other,
# go from change to change: up to the change before the caret, down to the
# next one. After the last change comes the first again. Each puts the caret
# at the start of its change, near the top of the window.
#
# The lines that went take room on the page. After `layout!`, in each frame of
# the window, `inline_diff!` moves each item down by the height of the old
# lines over it, in a new list, since `file_lines` keeps the list that it gave.
# It keeps what it did in the window's `DiffState`. The Document draws the old lines
# only for the layout that it made, so printing and slides, which lay the page
# out again, never have them.
#
# On a page in columns, a change in a column is marked in its column. The old
# lines in a column move down only the lines of that column under them, and
# the page under the columns goes on under the lowest of them.

"""
The page whose changes by the agent keep their bars beside them, which the
window keeps: see `marking` and `toggle_marks!`. It's here, and not with the
agent's page, since hiding what changed in a file hides the bars too.
"""
@def mutable struct AgentMarks
  page::String = ""   # the path of the page, or "" for none
end

"What a window keeps of the changes of its file that it shows in the file itself, between frames"
@def mutable struct DiffState
  path::String = ""                                # the file whose changes show, or "" when none show
  now::Union{Nothing,Tuple{Tuple,NamedTuple}} = nothing   # the file, its version and git's HEAD that the changes were last found for, and the changes: see `diff_now`
  # What `inline_diff!` did: `from`, the layout that it was given, `layout`, the one that it made, `diff`, the changes,
  # `after`, `over` and `above`, the old lines under an item, over one and over the first, `lh`, how tall an old line is, `tops`,
  # where each change starts on the page, and `rights`, how far across the text its column ends. Nothing while no change shows.
  gone::Union{Nothing,NamedTuple} = nothing
end

"True while the window shows what changed in its file since the last commit, in the file itself"
diffing(e) = !isempty(e.buf.path) && state_of(e, DiffState).path == e.buf.path

"""
Show what changed in the file since the last commit, in the file itself, or
hide it again. Hiding it hides the bars beside the agent's changes too, since
their button goes with it.
"""
toggle_diff!(e) = (diffing(e) ? (state_of(e, DiffState).path = ""; state_of(e, AgentMarks).page = "") : (state_of(e, DiffState).path = e.buf.path); redraw_in!(e, 0); e)
add_command!(toggle_diff!, name=:show_changes_in_place, title="Show or hide what changed in the file since the last commit, in the file itself")

BUTTONS[:diff] = ButtonSpec(run=toggle_diff!, off=e -> false, strong=false, on=diffing,
                            tip=e -> (diffing(e) ? "Hide what changed in " : "Show what changed in ") * basename(e.buf.path) * " since the last commit")

"""
Show the file at `path` with what changed in it since the last commit marked
in it, as the diff button marks it, and put the caret at the start of its
first change, so the change is in sight. A click on a file in git's panel
does this. A folder, or a file that Ladder shows only in a viewer, just shows.
"""
show_changes!(e, path) = begin
  show_path!(e, path)
  e.buf.path == path || return e
  state_of(e, DiffState).path = e.buf.path
  d = diff_now(e)
  (d === nothing || isempty(d.changes)) && return e
  go_change!(e, 1)
end

"""
The first and the last line of the file that change `(o, n)` has: its new
lines. A change that only took lines away has none of the file's lines, so
the line after them is both: the lines that went show over it.
"""
change_span(b, (o, n)) = (i = clamp(first(n), 1, length(b.lines)); (i, isempty(n) ? i : last(n)))

"Put the caret at the start of change `k` of the file, from the top, near the top of the window"
go_change!(e, k) = begin
  b = e.buf
  i = change_span(b, diff_now(e).changes[k])[1]
  b.caret = b.anchor = (i, 0)
  touch!(e)
  # The change is near the top of the window, with a few lines over it, so the lines under it show too
  hold!(e, max(i - 3, 1), 24px - PAGE_TOP)
  redraw_in!(e, 0)
  e
end

"""
Which change of the file is the next one after the caret, or with `by` of -1
the one before it, from the top. After the last change comes the first, and
before the first comes the last. Nothing while the window shows no change.
"""
change_after(e, by=1) = begin
  d = diff_now(e)
  (d === nothing || isempty(d.changes)) && return nothing
  b = e.buf
  c = b.caret[1]
  # From inside a change, the next one is the one under it, and the one before is the one over it
  k = by > 0 ? findfirst(ch -> change_span(b, ch)[1] > c, d.changes) : findlast(ch -> change_span(b, ch)[2] < c, d.changes)
  something(k, by > 0 ? 1 : length(d.changes))
end

"""
Go to the next change of the file after the caret, or with `by` of -1 to the
one before it. The chevrons beside the diff button do this. From the palette,
the window shows what changed first, if it doesn't yet.
"""
step_change!(e, by=1) = begin
  diffing(e) || (state_of(e, DiffState).path = e.buf.path)
  k = change_after(e, by)
  k === nothing ? (redraw_in!(e, 0); e) : go_change!(e, k)
end

"Go to the next change in the file since the last commit, after the caret"
next_change!(e) = step_change!(e, 1)
"Go to the change in the file since the last commit before the caret"
previous_change!(e) = step_change!(e, -1)
add_command!(next_change!, title="Go to the next change in the file since the last commit, after the caret")
add_command!(previous_change!, title="Go to the change in the file since the last commit before the caret")

"What the tooltip of a chevron beside the diff button says: which change it goes to, of how many, while they show"
step_tip(e, by) = begin
  words = by > 0 ? "Next change" : "Previous change"
  k = change_after(e, by)
  k === nothing ? words : "$words ($k of $(length(diff_now(e).changes)))"
end

"The lines of each file in a commit, by the repository's top folder, the file's place in it and the commit's hash. A file that the commit hasn't got has none."
const COMMITTED = Dict{Tuple{String,String,String},Vector{String}}()

"The lines of the file at `rel` in the commit `head` of the repository at `root`, split as a page splits a file's text"
committed_lines(root, rel, head) = begin
  length(COMMITTED) > 100 && empty!(COMMITTED)
  get!(COMMITTED, (root, rel, head)) do
    # Before its first commit a repository's head is "(initial)", which is no commit
    text = isempty(head) || startswith(head, "(") ? nothing : Git.at_commit(root, head, rel)
    text === nothing ? String[] : String.(split(replace(text, "\r\n" => "\n"), '\n'))
  end
end

"""
What changed in the file that shows since the last commit, while the window
shows it in the file: the changes, each a run of the old lines and the run of
the new lines that took its place, and the old lines. It's nothing while the
window doesn't show them, and on a page that's in slides or under a block
that fills the window. It's worked out again when the text changes, and after
a commit.
"""
diff_now(e) = begin
  diffing(e) || return nothing
  b = e.buf
  b.view in (:code, :markdown, :text) || return nothing
  (lowered(e) === nothing && slideshow(e) === nothing) || return nothing
  root = git_top(dirname(b.path))
  isempty(root) && return nothing
  s = watch_git!(e, root)
  s.known || return nothing
  key = (b.path, b.version, s.head)
  kept = state_of(e, DiffState).now
  kept !== nothing && kept[1] == key && return kept[2]
  rel = try relpath(realpath(b.path), realpath(root)) catch; return nothing end
  old = committed_lines(root, rel, s.head)
  found = (changes=changes(old, b.lines), old=old)
  state_of(e, DiffState).now = (key, found)
  found
end

"How tall a line that went from the file is: as tall as a line of a file of code"
gone_h(e) = code_size(e) * 1.5 / CODE_SCALE

"""
The group of columns `g` moves down by `base`, and its lowest column now ends
`low` down the page, with the old lines in it. This gives how far the page
under the group moves down.
"""
push_group!(g, base, low) = begin
  moves = low - (g.top + g.tall)
  g.top += base
  g.tall = low - g.top
  moves
end

"""
Make room in the layout for the lines that went from the file, while the
window shows what changed: each item moves down by the height of the old
lines over it. The old lines go under the item that has the line before them.
In a group of columns, an item moves down by the old lines over it in its own
column. The group moves with it, so a click finds the column, and the page
under the group goes on under its lowest column. The old lines of a change at
the top of a column, or just under a group of columns, go over its own line,
as the line before it is in another column.
"""
inline_diff!(e) = begin
  d = diff_now(e)
  (d === nothing || isempty(e.layout)) && return (state_of(e, DiffState).gone = nothing; nothing)
  items = e.layout
  was = state_of(e, DiffState).gone
  # A file of code keeps its layout while its text is the same, so the room is made once
  was !== nothing && was.from === items && was.diff === d && return (e.layout = was.layout; nothing)
  lh = gone_h(e)
  firsts = Int[it.first for it in items]
  shows(i) = clamp(searchsortedlast(firsts, i), 1, length(items))   # the item that shows line `i`
  lines = length(e.buf.lines)
  # Where each change shows: the item that it's by, and whether it's in the item (:in, a change with no old line),
  # or its old lines are over the first line of the page (:above), over the item (:over) or under it (:under)
  place((o, n)) = (i = first(n);
    isempty(o) ? (:in, shows(i)) :
    i <= 1 ? (:above, 1) :
    i <= lines && column_at(e, i) !== column_at(e, i - 1) ? (:over, shows(i)) : (:under, shows(i - 1)))
  places = map(place, d.changes)
  after = Dict{Int,Vector{String}}()   # the old lines under each item, by the item's last line
  over = Dict{Int,Vector{String}}()    # and over an item at the top of a column or under a group of columns, by its first line
  above = String[]                     # the old lines over the first line
  for ((o, _), (at, k)) in zip(d.changes, places)
    at === :above ? append!(above, d.old[o]) :
    at === :over ? append!(get!(Vector{String}, over, items[k].first), d.old[o]) :
    at === :under && append!(get!(Vector{String}, after, items[k].last), d.old[o])
  end
  # Only new lines are marked where they are, and nothing moves
  out = isempty(above) && isempty(after) && isempty(over) ? items : Vector{Item}(undef, length(items))
  if out !== items
    s = laid_columns(e)
    shift = lh * length(above)
    # The group of columns that the item is in, and its column, the shift over the group, and how far down its lowest column ends
    group, col, base, low = nothing, nothing, 0px, 0px
    for (k, it) in enumerate(items)
      c = column_at(e, it.first)
      g = c === nothing ? nothing : s.groups[c.group]
      if g !== group
        group === nothing || (shift = push_group!(group, base, low))
        group, base = g, shift
        g === nothing || (low = g.top + g.tall + shift)
      end
      # Each column starts level with the first
      c === col || g === nothing || (shift = base)
      col = c
      rows = get(over, it.first, nothing)
      rows === nothing || (shift += lh * length(rows))
      out[k] = shift == 0px ? it : Item(it.first, it.last, it.top + shift, it.tall, it.content)
      rows = get(after, it.last, nothing)
      rows === nothing || (shift += lh * length(rows))
      g === nothing || (low = max(low, it.top + it.tall + shift))
    end
    group === nothing || push_group!(group, base, low)
  end
  # Where each change starts on the page: at its first line that went, or else at its first new line
  tops = map(places) do (at, k)
    it = out[k]
    at === :in ? it.top : at === :under ? it.top + it.tall :
    it.top - lh * length(at === :above ? above : over[it.first])
  end
  # How far across the text the column of each change ends
  rights = map(places) do (_, k)
    c = column_at(e, items[k].first)
    c === nothing ? e.width : c.left + c.wide
  end
  e.layout = out
  state_of(e, DiffState).gone = (from=items, layout=out, diff=d, after=after, over=over, above=above, lh=lh, tops=tops, rights=rights)
  nothing
end

"How far from the left edge of the page's text the item `it` starts, and how wide it is: its column's, or the text's"
diff_room(e, it, wide) = (c = column_at(e, it.first); c === nothing ? (0px, wide) : (c.left, c.wide))

"What `inline_diff!` did to the layout that the window shows now, or nothing"
gone_now(e) = (g = state_of(e, DiffState).gone; g !== nothing && g.layout === e.layout ? g : nothing)

"The lines `lines` that went from the file: red rows each `lh` tall, with the colours of code in the file's language"
gone_rows(e, lines, lh) = begin
  lang, size = file_lang(e.buf.path), code_size(e)
  face(kind) = Face(codefont(), kind == :comment ? codeslant() : codestyle(), size, kind == :plain ? colours.ink : getfield(colours, kind), false)
  rows = Any[]
  texts = [replace(l, '\t' => " "^e.indent) for l in lines]
  for (text, open) in zip(texts, line_opens(texts, lang))   # a docstring of several lines goes on in the next line
    parts = [p for t in tokens(text, lang, open) if !isempty(t.text) for p in spared(t.text, face(t.kind))]
    push!(rows, Row(width(grow=grow), height(lh), clip=true, background(RGBA(git_colour(:deleted), 0.13)), parts...))
  end
  Column(width(grow=grow), Alignment.Start, name="Gone", rows...)
end

"The geometry `g` of the item `it`, with the lines that went from over it and from under it, while the window shows what changed"
gone_under(e, it, g) = begin
  gone = gone_now(e)
  gone === nothing && return g
  up, down = get(gone.over, it.first, nothing), get(gone.after, it.last, nothing)
  up === nothing && down === nothing && return g
  Column(width(grow=grow), Alignment.Start, (up === nothing ? () : (gone_rows(e, up, gone.lh),))..., g,
         (down === nothing ? () : (gone_rows(e, down, gone.lh),))...)
end

"""
The room over the first item that the Document builds, with the lines that
went from over the first line when that item is the first. The lines that went
from over the item itself are part of it: see `gone_under`.
"""
gone_over(e, items, lo) = begin
  gone = gone_now(e)
  gone === nothing && return (spacer(items[lo].top),)
  up = (rows = get(gone.over, items[lo].first, nothing); rows === nothing ? 0px : gone.lh * length(rows))
  (lo == 1 && !isempty(gone.above)) || return (spacer(items[lo].top - up),)
  (spacer(items[1].top - up - gone.lh * length(gone.above)), gone_rows(e, gone.above, gone.lh))
end

"True when the item `it` shows a line that's new or changed since the last commit"
is_new(gone, it) = any(((_, n),) -> !isempty(n) && first(n) <= it.last && last(n) >= it.first, gone.diff.changes)

"""
The change since the last commit of the file that the item `it` shows, when
it's a block that shows a file, like a `view` block: `:changed`, `:added` or
`:new`, as `commit_change` gives it. A block says which file it shows with
`block_file`. It's nothing for any other item, and for a view of a folder, of
a page of the web, or of a file with no change. The lines of the block are the
same as before, so the page's own changes don't have it.
"""
block_change(e, it) = begin
  l = it.content
  l isa Live || return nothing
  commit_change(e, in_latest(block_file, l.node))
end

"True when a file that a block of the page shows has a change since the last commit"
block_changed(e) = e.buf.view === :markdown && any(it -> block_change(e, it) !== nothing, e.layout)

"""
Draw a green background behind each line on screen that's new or changed since
the last commit. A block that shows a file with a change, like a view of it,
gets the colour of that change over the whole of its box, and a line of it
round the box, as what it shows isn't lines. The Document is at `ui`.
"""
tint_new(ctx, e, ui) = begin
  gone = gone_now(e)
  gone === nothing && return
  tint = RGBA(git_colour(:new), 0.12)
  for it in e.layout[e.shown]
    if is_new(gone, it)
      # A line in a column is marked across its column
      left, wide = diff_room(e, it, ui.width)
      rectangle(ctx, ui.left + left, ui.top + it.top, wide, it.tall, background=tint, border=0px)
    else
      kind = block_change(e, it)
      kind === nothing && continue
      # The block's box is in from the top and the bottom of its item, and can be wider than the text
      left, wide = item_room(e, it)
      colour = git_colour(kind)
      rounded_rectangle(ctx, ui.left + left, ui.top + it.top + LIVE_GAP, wide, it.tall - 2LIVE_GAP, BLOCK_ROUND,
                        background=RGBA(colour, 0.14), color=RGBA(colour, 0.8), stroke_width=1.5px)
    end
  end
end

"Draw a bar in the margin beside each line on screen that's new or changed, and beside the lines that went. The text starts at `left`, and its first line is at `top`."
draw_diff_bars(ctx, e, left, top) = begin
  gone = gone_now(e)
  gone === nothing && return
  green, red = RGBA(git_colour(:new), 0.8), RGBA(git_colour(:deleted), 0.8)
  shown = e.layout[e.shown]
  isempty(shown) && return
  # Beside numbered lines the bar is in the gap between the numbers and the text
  left = numbered(e.buf) ? left + 8px : left
  if first(e.shown) == 1 && !isempty(gone.above)
    h = gone.lh * length(gone.above)
    rectangle(ctx, left - 16px, top + e.layout[1].top - h, 3px, h, background=red, border=0px)
  end
  for it in shown
    # Beside a column that isn't the first, the bar is in the gap before the column
    x = left - 16px + diff_room(e, it, 0px)[1]
    is_new(gone, it) && rectangle(ctx, x, top + it.top, 3px, it.tall, background=green, border=0px)
    # A block that shows a file with a change has a bar in the colour of that change, as tall as its box
    kind = is_new(gone, it) ? nothing : block_change(e, it)
    kind === nothing || rectangle(ctx, left - 16px + item_room(e, it)[1], top + it.top + LIVE_GAP, 3px, it.tall - 2LIVE_GAP,
                                  background=RGBA(git_colour(kind), 0.8), border=0px)
    rows = get(gone.over, it.first, nothing)
    rows === nothing || rectangle(ctx, x, top + it.top - gone.lh * length(rows), 3px, gone.lh * length(rows), background=red, border=0px)
    rows = get(gone.after, it.last, nothing)
    rows === nothing || rectangle(ctx, x, top + it.top + it.tall, 3px, gone.lh * length(rows), background=red, border=0px)
  end
end

"""
Put the last commit's lines back in place of change `k` of the file, from the
top, as one edit that ⌘Z takes back. A change that only added lines takes
them out, and one that only took lines away puts them back. The caret stays
with the text it was in: the button is clicked with the mouse, so the caret
doesn't go to the change. If it did, it could stop on a ``` line, and the
block would show its code.
"""
put_change_back!(e, k::Int) = begin
  d = diff_now(e)
  (d === nothing || !(1 <= k <= length(d.changes))) && return e
  o, n = d.changes[k]
  b = e.buf
  old, lines = d.old[o], b.lines
  if isempty(n)
    # The old lines go back over the line that's in their place now, or after the last line
    at = first(n)
    lo, hi, new = at <= length(lines) ? ((at, 0), (at, 0), join(old, "\n") * "\n") :
                  (line_end(b, length(lines)), line_end(b, length(lines)), "\n" * join(old, "\n"))
  elseif isempty(o)
    # The new lines go, with the line break after them, or the one before them at the end of the file
    lo, hi, new = (first(n), 0), line_end(b, last(n)), ""
    last(n) < length(lines) ? (hi = (last(n) + 1, 0)) : first(n) > 1 && (lo = line_end(b, first(n) - 1))
  else
    lo, hi, new = (first(n), 0), line_end(b, last(n)), join(old, "\n")
  end
  caret, anchor = b.caret, b.anchor
  edit!(b, lo, hi, new)
  b.caret, b.anchor = moved(caret, lo, hi, b.caret), moved(anchor, lo, hi, b.caret)
  redraw_in!(e, 0)
  e
end

"A button over the page that puts back one change of the file: the last commit's lines take its place"
@def mutable struct PutBack <: SemanticUI
  k::Int = 0   # which change of the file, from the top
end

describe(p::PutBack) =
  Box(height(20px), padding(7px, 0px), radius(5px), name="PutBack", background(ishovered(p) ? colours.active : colours.hover),
    Row(child_gap=4px, Icon("arrow-counterclockwise", size=11px, color=colours.dim), Box(label("Put back", 11px, color=colours.dim))))

cursor(::PutBack) = :hand
onkey(p::PutBack, ::KeyPress{Keys.mouse_left}) = (put_change_back!(editor(p), p.k); handled)

"""
The buttons that put back each change on screen, over the page at the right
end of each change's first line: the first line that went, or else the first
new line. A window that can't write its file has none.
"""
put_back_over(e) = begin
  gone = gone_now(e)
  (gone === nothing || !writes(e.buf)) && return ()
  w, h = window_size(e)
  out = Any[]
  for (k, y) in enumerate(gone.tops)
    y = above_page(e) + page_top(e) + y - e.scroll.offset + 1px
    above_page(e) <= y <= h - 20px || continue
    # A change in a column has its button at the right end of the column
    right = text_left(e) + gone.rights[k]
    # While the window chooses the changes to commit, each has a tick box too
    tick = choosing(e) ? (node!(() -> TickChange(k=k), e, (:tick_change, k)),) : ()
    push!(out, Row(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.End, padding(y, max(w - right, 0px), 0px, 0px),
                   child_gap=6px, tick..., node!(() -> PutBack(k=k), e, (:put_back, k))))
  end
  out
end

"""
True when the file that shows has a change since the last commit, and the last
commit has the file. A file that git doesn't keep yet, or that it adds with
the next commit, is all new: what changed in it would be the whole file.
"""
has_diff(e) = commit_change(e, e.buf.path) === :changed

"""
True when the window has something to show of what changed since the last
commit: the file has a change (see `has_diff`), or the file is as the last
commit has it and a file that one of its blocks shows has a change.
"""
shows_diff(e) = has_diff(e) || (commit_change(e, e.buf.path) === nothing && !isempty(git_top(dirname(e.buf.path))) && block_changed(e))

"""
The button of the top bar that shows what changed in the file since the last
commit, while it has a change and the last commit has the file, or a file
that one of its blocks shows has a change (see `shows_diff`). While what changed shows, the chevrons beside it go to the change
before the caret and the next one, and if an agent changed the page, a button
with an eye before it shows the agent's changes.
"""
diff_part(e) = !shows_diff(e) ? () : begin
  on = diffing(e)
  marks = on && !isempty(theirs(e)) ? (button(e, :marks, "eye"), Box(width(4px))) : ()
  (Row(Alignment.Center, name="Diff", marks..., button(e, :diff, "file-diff"),
       (on ? (Column(Alignment.Center, button(e, :previous_change, "chevron-up"), button(e, :next_change, "chevron-down")),) : ())...),)
end

# The chevrons are half buttons, one over the other. Each does nothing while what changed shows and there's no change
# to go to, as in slides.
for (action, by, half) in ((:previous_change, -1, :top), (:next_change, 1, :bottom))
  BUTTONS[action] = ButtonSpec(run=e -> step_change!(e, by), off=e -> change_after(e) === nothing, strong=false, half=half,
                               tip=e -> step_tip(e, by))
end
push!(BLOCK_ICONS, "arrow-counterclockwise")

works_here(e, ::Val{:show_changes_in_place}) = diffing(e) || shows_diff(e)
works_here(e, ::Val{:next_change}) = has_diff(e)
works_here(e, ::Val{:previous_change}) = has_diff(e)

"The diff of the text `was` of the file `file` to the text `now`, as `git diff` writes it, with the file's whole path"
change_diff(file, was, now) = begin
  dir = mktempdir()
  a, b = joinpath(dir, "before"), joinpath(dir, "after")
  write(a, was); write(b, now)
  out = IOBuffer()
  try run(pipeline(ignorestatus(`git diff --no-index --no-color -U3 -- $a $b`), stdout=out, stderr=devnull)) catch end
  rm(dir, recursive=true, force=true)
  lines = split(String(take!(out)), '\n')
  k = findfirst(startswith("@@"), lines)
  k === nothing && return String[]
  ["--- $file"; "+++ $file"; [String(l) for l in lines[k:end] if !startswith(l, "\\") && !isempty(l)]]
end
