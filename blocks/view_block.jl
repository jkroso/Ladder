# The view of a `view` block: a view of another file
#
# A code block in the language `view` shows another file in the document, as
# the file is. Its line names the file:
#
#     ```view
#     plan.pdf
#     ```
#
# The name can be of a file or a folder beside the document, a path like
# ~/Desktop/plan.pdf, or the address of a page of the web. What shows depends
# on the kind of file:
#
#   - An HTML file and a page of the web show the page that their HTML makes,
#     and so does a block whose first line starts with a tag, like `<h1>`,
#     which holds the HTML itself. The page is yours to use where it is: see
#     "a page of the web". Its scripts read the document's sums.
#   - A Markdown page shows as it reads, a little smaller than the document.
#   - A picture, a model, a sound, a video, a PDF file, a CSV file, a zip, a
#     Word file, a font and a file of text show as they do under a path.
#   - A SolidCraft design shows alone, with none of its editor: you turn it,
#     and nothing changes it. The button that goes to the file shows the editor.
#   - A Julia file shows its code. A `result` block shows what the code comes
#     to: see "what code comes to".
#   - A folder shows the files and the folders in it. A click on one goes to it.
#   - A file of a kind that an extension knows can show itself in its own way,
#     with `file_embed`, like a beam of Beam.lad. It can give the sums of the
#     document its values, by the name of its file, and the document its
#     tables: see `embed_names` and `embed_tables`. Lines like `spec: bmp.ksy`
#     under the file's name are the extension's: see `view_option`.
#   - A file with a level above its text, like a circuit board of TSCircuit.lad,
#     shows that level as a block of its kind would show the same lines in the
#     document. So a block and a view of a file look and work alike, and you
#     can change one into the other with nothing lost. Such a view can fill the
#     window by itself, as the block can, and takes the keyboard as it does.
#
# While the mouse is over the block, two buttons show beside its top right
# corner. The first makes what the block shows fill the window, over the
# document: a page, a model, a video, a picture or a PDF file. The window goes
# to no other file, and Esc puts the document back. A view that would show no
# more that way, like a table, has only the second button. That one goes to the
# file: the window shows it, as a click on a link to it does, and ⌘⌥← comes
# back. A click on the block with ⌘ held does the same, and one with ⌥ held
# shows the block's line. An HTML file that you go to keeps the sums that
# the block gave its page, so the page there looks as it did in the document.
#
# A line like `aspect: 16:9` under the name sets the shape of a page, a model
# or a video: its width to its height. The view is as wide as the document's
# text, so it keeps that shape at any width of the window. `aspect: 2` is the
# same as `aspect: 2:1`. With no such line, a page is as tall as what it shows
# and a model is 260 pixels tall.

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe focus with_theme handled cursor redraw_in! MouseScroll STLViewer VideoPlayer
@use "../dates" time_text
@use "../html" html escape
@use "../html_runtime" wrap_live need!
@use "../html_ui" mesh_html_from_shapes mesh_html_from_file
@use "github.com/jkroso/JSON.jl" parse_json
@use "../blocks/csv" => Csvs
@use "../markdown" words
@use "./sheet" shown ident
@use "github.com/jkroso/UI.jl/Interface/Web/browser" => Browsers
@use "../files/remote" => Remote
@use "../cad/view" => Designs
@use "../image/view" => Images
@use "../video/view" => Videos
@use "../base" exports...
@use "../page/page_async" page_async page_load_state LoadingBox
@use "../files/pictures" pictures_busy
@use "./linkcard_view" exports...
@use "../window/fill_view" exports...
@use "../files/file_view" exports...
@use "./live_view" exports...
@use "../files/webpage_view" exports...
@use "../code/levels_view" BLOCK_LEVELS short_name page_block in_block_lines block_level!
@use "../window/showed_before" in_tab!
@use "./sleep" sleeper

export view_setting, view_parts, aspect_of, view_high, has_scheme, view_target, view_named, VIEW_COPIES,
       trail_steps, view_copy, view_coming, view_web, page_takes, view_crumb, view_fills, in_page,
       view_content, bare_view, how_many, SHEET_VALUES, design_sums, design_names, view_html, WebBlock, embedded, view_embed, view_option, view_block_at

push!(BLOCK_ICONS, "eye", "arrow-up-right")

"A line of settings of a `view` block, like `aspect: 16:9`, or nothing for any other line"
view_setting(line) = match(r"^\s*(aspect)\s*:\s*(.*?)\s*$"i, line)

"""
The lines of a `view` block, `lines`, in two parts: those that name what it
shows, or hold its HTML, and its lines of settings. A line of HTML is no
setting, so the settings of a page that the block holds are above its first tag.
"""
view_parts(lines) = begin
  html = findfirst(l -> startswith(strip(l), '<'), lines)
  upto = html === nothing ? length(lines) : html - 1
  set = [i for i in 1:upto if view_setting(lines[i]) !== nothing]
  (source=String.(lines[setdiff(eachindex(lines), set)]), settings=String.(lines[set]))
end

"""
The width over the height that `text` says, like 16:9, 16/9, 2 or 1.5, or 0
when it says none.
"""
aspect_of(text) = begin
  m = match(r"^(\d+(?:\.\d+)?)\s*(?:[:/x×]\s*(\d+(?:\.\d+)?))?$", strip(text))
  m === nothing && return 0.0
  wide = parse(Float64, m[1])
  high = m[2] === nothing ? 1.0 : parse(Float64, m[2])
  wide > 0 && high > 0 ? wide / high : 0.0
end

"How tall a model or a video of the `view` or `result` block `v` is in the document `e`: as its line `aspect:` says, or `MODEL_HEIGHT`"
view_high(v, e) = v.aspect > 0 ? px(round(num(e.width) / v.aspect)) : MODEL_HEIGHT

"True when `name` is the address of a page of the web, or of anything with a scheme, and not a path on the Mac"
has_scheme(name::AbstractString) = occursin(r"^[a-z][a-z0-9+.-]*:"i, name)

"""
What the lines of a `view` block name: the whole path of a file or a folder,
or the address of a page of the web. A name with no / at its start is beside
the document, and one with ~ at its start is in the home folder. It's "" when
the block names nothing. A page from a web server names a file beside its own
address, and the block shows a copy of it: see `view_copy`.
"""
view_target(e, lines) = begin
  name = view_named(lines)
  isempty(name) && return ""
  in_browser(e.buf.path) && return view_copy(e, name)
  has_scheme(name) && return name
  path = abspath(docdir(e), expanduser(name))
  length(path) > 1 ? String(rstrip(path, '/')) : path
end

"The name that the lines of a `view` block give, as it's written, or \"\" when they give none"
view_named(lines) = (i = findfirst(l -> !isempty(strip(l)), lines); i === nothing ? "" : String(strip(lines[i])))

"""
Each file that a `view` block of a page from a web server names, by its
address: the `Remote.Coming` while it's on its way, then the path of its copy
on this Mac, or the `Remote.Answer` of a server that sent none. Ladder asks
for each file once while it's open, and again when you reload its page.
"""
const VIEW_COPIES = Dict{String,Any}()

"The names in the path to `path` in the top bar, each with where it goes, from the home folder or from a server's name"
trail_steps(path::AbstractString) = (at = web_address(path); isempty(at) ? steps(path, home_folder()) : Remote.trail(at))

"""
What a `view` block of a page of the browser folder that `e` shows names, when
the block names `name`: the file of the browser folder that keeps the file
`name` beside the page's web address. Until the file has come, `view_coming`
says why it isn't there. A page of HTML and a folder are the address itself,
which the block shows as a page of the web. It's "" for a name that's no
address on the web, like a path of the Mac, and for a page that runs no code.
"""
view_copy(e, name::AbstractString) = begin
  (foreign(e.buf.path) || sandboxed(e.buf.path)) && return ""
  url = remote_src(e, name)
  url === nothing && return ""
  named = basename(Remote.unescaped(Remote.path(url)))
  (isempty(named) || lowercase(splitext(named)[2]) in HTMLS) && return url
  file = browser_path(url)
  file === nothing && return ""
  view_coming(e, url, file)
  file
end

"""
Why the file at `file` of the browser folder, which keeps the file at the
address `url`, isn't there for the window of `e`, or nothing when it is. The
first time while Ladder is open, this asks the server for the file, when the
window may ask the web. A file that the browser folder has already shows while
it comes. What comes takes its place, unless you changed it.
"""
view_coming(e, url::AbstractString, file::AbstractString) = begin
  state = get(VIEW_COPIES, url, nothing)
  if state === nothing
    page_online(e) || return isfile(file) ? nothing : "Ladder gets $(basename(file)) when the window shows."
    length(VIEW_COPIES) > 256 && empty!(VIEW_COPIES)
    state = VIEW_COPIES[url] = Remote.ask(url, getter=(a...) -> PAGE_GETTER[](a...))
  end
  if state isa Remote.Coming
    a = Remote.landed(state)
    a === nothing && (redraw_in!(e, 0.1); return isfile(file) ? nothing : "Getting $(basename(file)) from $(Remote.host(url))…")
    if Remote.ok(a)
      changed_here(file) || keep_got!(file, url, a.bytes) === nothing || redraw_in!(e, 0)
      state = VIEW_COPIES[url] = file
    else
      # Retain only the HTTP status code instead of the full Remote.Answer response bytes
      state = VIEW_COPIES[url] = a.status
    end
  end
  (state == file || isfile(file)) && return nothing
  state == 404 && return "$(Remote.host(url)) has no $(basename(file))."
  "$(Remote.host(url)) didn't send $(basename(file))."
end

"What a tooltip calls the file or the page at `target`: its name, or the address of a page of the web"
view_name(target) = has_scheme(target) ? target : basename(target)

"True when the `view` block `v` shows a page that its HTML makes: of an HTML file, of the web, or that its lines hold"
view_web(v::ViewBlock) = v.held || !isempty(v.target) && (has_scheme(v.target) || lowercase(splitext(v.target)[2]) in HTMLS && isfile(v.target))

"""
True when the page of the `view` block `v` gets `ev`, a click, a turn of the
wheel or a pinch. A click with ⌘ or ⌥ held isn't the page's, and the wheel
scrolls the document unless ⌘ is held, as over a model. A page that fills
the window gets them all.
"""
page_takes(v::ViewBlock, ev) = zoomed_node(editor(v), v.browser) ? true :
                               ev isa MouseScroll ? only_held(ev, Keys.cmd) :
                               ev isa KeyPress ? !(only_held(ev, Keys.cmd) || only_held(ev, Keys.opt)) : true

"The Browser of the `view` block `v`, for an HTML file or a page of the web"
web_browser(v::ViewBlock) = begin
  v.browser === nothing || return v.browser
  e = editor(v)
  files = web_files(e)
  v.browser = own!(v, Browsers.Browser(files=files, open=url -> BROWSER[](url), takes=ev -> page_takes(v, ev)))
end

"The Breadcrumb that keeps what shows the file of `v` when it's no page of HTML: its model, its player, its text"
view_crumb(v::ViewBlock) = v.crumb === nothing ? (v.crumb = own!(v, Breadcrumb())) : v.crumb

reread!(v::ViewBlock, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  e = editor(v)
  v.source, v.settings = view_parts(lines)
  said = filter(!isnothing, view_setting.(v.settings))
  v.aspect = isempty(said) ? 0.0 : aspect_of(last(said)[2])
  src = web_source(e, v.source)
  v.held = !isempty(src.html)
  v.target = v.held ? "" : view_target(e, v.source)
  if view_web(v)
    b = web_browser(v)
    b.address, b.html, b.base = src
  elseif v.browser !== nothing
    # It showed a page before, and its scripts end with it
    v.browser = nothing
    v.sent = nothing
  end
  v
end

block_deferred(v::ViewBlock) =
  get(v.parts, :view_deferred, false) === true ||
  (v.crumb !== nothing && v.crumb.viewer isa Pages && pictures_busy())

describe(v::ViewBlock) = begin
  e = editor(v)
  isempty(v.target) && !v.held &&
    return Column(block_look()..., name="View", block_note("Write the name of a file in this block, like plan.pdf, or the address of a page of the web"))
  # A page from a web server shows a copy of the file, which may still be on its way
  if !v.held && in_browser(e.buf.path) && !has_scheme(v.target)
    url = remote_src(e, view_named(v.source))
    why = url === nothing ? nothing : view_coming(e, url, v.target)
    why === nothing || return Column(block_look()..., name="View", block_note(why))
  end
  # Under async page loading, defer uncached first-open `view` blocks past frame 1 and budget 1 per frame
  if page_async(e) && !get(v.parts, :view_inited, false)
    st = page_load_state(e)
    if st.page_frames <= 1 || st.views_started_this_frame >= 1
      st.views_deferred = true
      v.parts[:view_deferred] = true
      redraw_in!(e, 0)
      tall = v.held ? 160px : view_high(v, e)
      lbl = "Loading $(isempty(v.target) ? "view" : view_name(v.target))…"
      return Box(width(grow=grow), Alignment.Start, LoadingBox(label=lbl, tall=tall))
    else
      v.parts[:view_inited] = true
      delete!(v.parts, :view_deferred)
      st.views_started_this_frame += 1
    end
  end
  # A file that isn't there yet shows all the same when its kind says so: see `embeds_unmade`
  v.held || has_scheme(v.target) || ispath(v.target) || embedded(v) !== nothing ||
    return Column(block_look()..., name="View", block_note("$(basename(v.target)) isn't there"))
  with_theme(component_theme(e.zoom)) do
    content = view_content(v, e)
    fills = view_fills(v, e)
    # A page that the block holds is in no file, so it has no button that goes to one: its one button makes it fill the window
    f = v.held ? fillable(v, fills, content, wide=:grow) : fillable(v, (:go, v.target), content, wide=:grow)
    v.held || (f.also = fills)
    Box(width(grow=grow), Alignment.Start, f)
  end
end

"""
What fills the window when you click the first button beside the `view` block
`v`: its page of the web, its model, its video, its picture or its PDF file.
The window shows it over the document, and goes to no other file, so Esc puts
the document back as it was. It's nothing for a view that would show no more
with the window to itself, like a table, a page of Markdown or a folder: the
button that goes to the file shows the whole of those.
"""
view_fills(v::ViewBlock, e) = begin
  view_web(v) && return (:node, web_browser(v))
  # A file that shows itself in its own way says what of it fills the window: see `embed_fills`
  node = v.held || isempty(v.target) || isdir(v.target) ? nothing : embedded(v)
  node === nothing || return Base.invokelatest(embed_fills, node)
  l = v.crumb
  l === nothing && return nothing
  # What the file shows under a path has a Fillable of its own, with no button while it's in a view
  for owner in (l, l.viewer)
    f = owner === nothing ? nothing : get(fills(e), objectid(owner), nothing)
    f === nothing || f.what === nothing || return f.what
  end
  nothing
end

"""
The buttons of the `view` block `v` beside its top right corner, under the
ones that make it fill the window: those of the file that it shows, when the
file shows itself in its own way. See `corner_buttons`.
"""
corner_buttons(v::ViewBlock) = begin
  node = v.held || isempty(v.target) || isdir(v.target) || view_web(v) ? nothing : get(v.parts, :embed, (nothing, nothing))[2]
  node === nothing ? () : Base.invokelatest(corner_buttons, node)
end

"`node`, or the empty room that the page keeps for it while it fills the window"
in_page(e, node) = node isa SemanticUI && zoomed_node(e, node) ? held_room(e) : node

"What shows in the `view` block `v`: the page that an HTML file makes, the list of a folder, or what any other file shows under a path"
view_content(v::ViewBlock, e) = begin
  if view_web(v)
    b = web_browser(v)
    send_sums!(v)
    # A page in a block is dark in a dark page, as a frame in a browser takes the colour scheme of the page that it's in
    b.dark = dark_page()
    # While the page fills the window, the window says how big it is
    zoomed_node(e, b) && return held_room(e)
    b.zoom = round(Float64(e.zoom), digits=2)
    b.wide = e.width - 2px
    p = b.view.page
    # Until a page has come, the block is as tall as it's likely to be with one
    b.high = v.aspect > 0 ? px(round(num(b.wide) / v.aspect)) :
             p === nothing || isempty(b.view.html) ? WEB_HIGH * e.zoom : clamp(px(p.tall), WEB_LEAST * e.zoom, WEB_HIGH * e.zoom)
    return Column(block_look()..., clip=true, name="Web page", b)
  end
  l = view_crumb(v)
  path = v.target
  if isdir(path)
    preview = folder_preview_path(object(e, path))
    if preview === nothing
      l.at = path
      rows = listing_entries(path)
      folders = count(x -> x[2], rows)
      held = filter(!isempty, [how_many(length(rows) - folders, "file"), how_many(folders, "folder")])
      about = isempty(held) ? basename(path) : basename(path) * "  ·  " * join(held, " and ")
      return Column(block_look()..., padding(6px), child_gap=1px, name="View", contents(l)...,
                    Box(padding(10px, 6px, 0px, 10px), label(about, 12px, color=colours.dim)))
    end
    path = preview
  end
  # A file that shows itself in its own way is all that the block shows. While it fills the window, its room stays empty.
  node = embedded(v, path)
  node === nothing || return bare_view(filling(node) ? Box(width(grow=grow), height(hasproperty(node, :tall) ? node.tall : MODEL_HEIGHT)) : node)
  # A player that was made for another file stops when the block names another
  l.viewer !== nothing && l.viewer.path != path && (hush!(l); l.viewer = nothing)
  l.at = path
  # What could fill the window is found again in each frame, so that a file of another kind leaves none behind: see `view_fills`
  for owner in (l, l.viewer)
    inner = owner === nothing ? nothing : get(fills(e), objectid(owner), nothing)
    inner === nothing || (inner.what = nothing)
  end
  now = time()
  about_hit = get(v.parts, :about_mtime, nothing)
  about = if about_hit isa Tuple && about_hit[1] == path && now - about_hit[2] < 1.0
    about_hit[3]::String
  else
    s = basename(path) * "  ·  Changed " * time_text("%-d %b %Y, %H:%M", mtime(path))
    v.parts[:about_mtime] = (path, now, s)
    s
  end
  # A SolidCraft design takes the page's numbers whose names its parameters have. It has them before it opens.
  # The page's run gives it them when the page runs from the top down: see code/page_run.jl
  if lowercase(splitext(path)[2]) in DESIGNS
    Designs.Designs.Engines.warm!()
    dv = design(l, path)
    if !page_runs(e)
      Designs.give!(dv, design_sums(e, path))
    else
      # When waking from a sleeping picture, hand over cached camera state and page values before the first open
      s = sleeper(e, VIEW_BLOCK, v.n)
      if s !== nothing
        !s.restored && !isempty(s.note.state) && (s.restored = Designs.seen_state!(dv, s.note.state))
        if !s.gave && s.values !== nothing
          s.gave = true
          Designs.give!(dv, Dict{String,Any}(s.values))
        end
      end
      # On a fresh page open, wait for page_run to deliver sums before opening a parameterized design so we don't open twice
      if dv.model === nothing && !haskey(dv.parts, :sums)
        if page_busy(e) && !isempty(Designs.file_params(dv))
          dv.parts[:await_sums] = true
        else
          delete!(dv.parts, :await_sums)
        end
      end
    end
  end
  content = try
    peek(l, path, lowercase(splitext(path)[2]), words -> (about *= "  ·  " * words))
  catch
    nothing
  end
  content === nothing && (content = label("This file has no preview", 12px, color=colours.dim))
  # A model, video, design, video project or image project is as tall as the block's line `aspect:` says, except while it fills the window
  (l.viewer isa STLViewer || l.viewer isa VideoPlayer || l.viewer isa Designs.DesignView || l.viewer isa Videos.VideoView || l.viewer isa Images.ImageView) &&
    !zoomed_node(e, l.viewer) && (l.viewer.height = view_high(v, e))
  # A model in a view has no line under it, as it has under a path: the model is all that shows
  l.viewer isa STLViewer && (l.viewer.foot = false; return bare_view(content))
  # A SolidCraft design, video project or image project is the same: the viewer is all that shows
  (l.viewer isa Designs.DesignView || l.viewer isa Videos.VideoView || l.viewer isa Images.ImageView) && return bare_view(content)
  Column(block_look()..., padding(6px), child_gap=8px, name="View", content, Box(padding(4px, 0px), label(about, 12px, color=colours.dim)))
end

"""
A `view` block that shows only `content`, the viewer of a model. The viewer
has a frame of its own, so the block adds none round it. It names no file
either: the model is all that shows.
"""
bare_view(content) = Column(width(grow=grow), Alignment.Start, name="View", content)

"What the file system has at `path`: a :file, something :else like a folder, or :nothing"
what_is_at(path) = isfile(path) ? :file : ispath(path) ? :else : :nothing

"""
The node that the `view` block `v` shows for the file at `path`, when the
file's kind makes one with `file_embed`, or nothing. The block keeps it while
it names that file and its other lines stay as they are. A kind that makes
none is asked again in the next frame, as an extension can start after the
page shows.
"""
block_close!(v::ViewBlock) = begin
  v.crumb === nothing || hush!(v.crumb)
  forget_fill!(v)
  for b in (v.browser, get(v.parts, :web, nothing))
    b !== nothing && hasproperty(b, :view) && b.view.live !== nothing && try close(b.view.live) catch end
  end
  v.browser = nothing
  empty!(v.parts)
  nothing
end

embedded(v::ViewBlock, path=v.target) = begin
  get(v.parts, :view_deferred, false) === true && page_async(editor(v)) && return nothing
  had = get(v.parts, :embed, nothing)
  # Fast path when neither `path` nor `v.source` has changed since the last lookup
  if had !== nothing && had[1] == path && (had[5] === v.source || had[3] == filter(!level_line, v.source))
    had[2] !== nothing && return keep_level!(v, had[2])
    had[4] == Base.get_world_counter() && (had[6] === :file || had[6] === what_is_at(path)) && return nothing
  end
  named = filter(!level_line, v.source)
  at = what_is_at(path)
  there = at === :file
  o = there ? file_object(path) : unmade_object(path)
  node = o === nothing ? nothing : Base.invokelatest(file_embed, v, o)
  world = Base.get_world_counter()
  if node === nothing
    # A file that isn't there is asked again once it is
    v.parts[:embed] = (path, nothing, named, world, v.source, at)
    return nothing
  end
  forget_fill!(v)
  v.parts[:embed] = (path, own!(v, node), named, world, v.source, at)
  # A node that can fill the window by itself, as a block can, does so from the page's list of them: see `full!`
  e = editor(v)
  in_latest(can_fill, node) && push!(fillable_registry(e), (e.buf.path, node))
  keep_level!(v, node)
end

"Take the node that the `view` block `v` showed with `file_embed` off the page's list of what can fill the window"
forget_fill!(v::ViewBlock) = begin
  had = get(v.parts, :embed, nothing)
  (had === nothing || had[2] === nothing) && return nothing
  node = had[2]
  in_latest(can_fill, node) && node.full && (node.full = false)
  e = try editor(v) catch; nothing end
  reg = e === nothing ? nothing : get(e.nodes, :fillable_registry, nothing)
  reg === nothing || filter!(x -> x[2] !== node, reg)
  nothing
end

"""
What the line `key: …` under the name of the file of the `view` block `v`
says, like bmp.ksy for `spec: bmp.ksy`, or nothing. An extension reads these
lines in `file_embed`: Ladder reads only `aspect:`.
"""
view_option(v::ViewBlock, key::AbstractString) = begin
  for l in v.source[2:end]
    m = match(r"^\s*([\w-]+)\s*:\s*(.*?)\s*$", l)
    m !== nothing && lowercase(m[1]) == lowercase(key) && !isempty(m[2]) && return String(m[2])
  end
  nothing
end

# --- the levels of a `view` block ------------------------------------------------------------
#
# A file that shows itself in its own way, with `file_embed`, can have levels
# of abstraction: a toolpath of GCode.lad has its G-code a level down. The node
# that `file_embed` makes has them when it has a method of `levels`. Then the
# block has them too, with its own lines under them, as any block's lines are
# its lowest level. So the block has a ladder beside it, and the ladder in the
# top bar is its while it's selected: see "the levels of a block" in
# sum_functions.jl.
#
# A line like `level: g-code` under the file's name says the level that the
# block shows the file at, by the name on the level's tag. With no such line,
# the file shows at its highest level. A click on a ladder writes the line, so
# the page opens at that level again, ⌘Z takes it back, and two blocks can show
# one file at two levels.

"True of a line of a `view` block that says the level that the block shows its file at"
level_line(line) = occursin(r"^\s*level\s*:"i, line)

"The node that `file_embed` made for the `view` block `v`, when it has levels of its own, or nothing"
leveled_embed(v::ViewBlock) = begin
  (v.held || isempty(v.target)) && return nothing
  node = embedded(v)
  node !== nothing && own_levels(node) ? node : nothing
end

"The level of `node`, made by `file_embed` for the `view` block `v`, that the block's line `level: …` names, or its highest level"
said_level(v::ViewBlock, node) = begin
  ls = collect(levels(node))
  said = view_option(v, "level")
  said === nothing && return length(ls)
  want = lowercase(strip(said))
  something(findfirst(s -> lowercase(short_name(s)) == want || lowercase(s) == want, ls), length(ls))
end

"Show `node`, made by `file_embed` for the `view` block `v`, at the level that the block's lines say"
keep_level!(v::ViewBlock, node) = begin
  own_levels(node) || return node
  k = said_level(v, node)
  level(node) == k || level!(node, k)
  node
end

# A view of a file with no levels of its own has the two of any block: its lines, and the file
own_levels(v::ViewBlock) = leveled_embed(v) !== nothing || page_block(v) !== nothing

"True while the caret is in the lines of the `view` block `v`, so that the page shows them"
view_in_lines(v::ViewBlock) = (b = editor(v).buf; span = block_lines(b, v.lang, v.n); span !== nothing && incode(b, span[1]))

levels(v::ViewBlock) = begin
  node = leveled_embed(v)
  node === nothing || return (BLOCK_LEVELS[1], levels(node)...)
  page_block(v) === nothing ? levels(v.parent) : BLOCK_LEVELS
end

level(v::ViewBlock) = begin
  node = leveled_embed(v)
  node === nothing || return view_in_lines(v) ? 1 : 1 + said_level(v, node)
  span = page_block(v)
  span === nothing ? level(v.parent) : in_block_lines(v, span) ? 1 : 2
end

"""
Show the `view` block `v` at level `i` of `levels(v)`. Level 1 is its lines: the
caret goes into them, as a click with ⌥ held puts it. Any other level is one
of its file's: a caret in the lines goes onto the block as a whole, and the
block's line `level: …` says the level. The highest level needs no line.
"""
level!(v::ViewBlock, i::Int) = begin
  node = leveled_embed(v)
  node === nothing && return (span = page_block(v); span === nothing ? level!(v.parent, i) : block_level!(v, span, i))
  e = editor(v)
  b = e.buf
  span = block_lines(b, v.lang, v.n)
  span === nothing && return v
  s, t = span
  if i <= 1
    b.caret = b.anchor = (min(s + 1, t), 0)
    touch!(e)
    return v
  end
  view_in_lines(v) && (b.caret = b.anchor = (s, 0))
  ls = levels(node)
  k = clamp(i - 1, 1, length(ls))
  old = b.lines[s+1:t-1]
  at = findfirst(level_line, old)
  said = "level: " * lowercase(short_name(ls[k]))
  new = k == length(ls) ? filter(!level_line, old) :
        at === nothing ? [old..., said] : [old[1:at-1]..., said, old[at+1:end]...]
  new == old || write_block!(v, v.lang, new)
  level!(node, k)
  touch!(e)
  redraw_in!(v, 0)
  v
end

"The `view` block of the page of `e` whose fence opens on line `i`, if it has been made"
view_block_at(e, i::Int) = begin
  n = 0
  while true
    at = block_lines(e.buf, VIEW_BLOCK, n += 1)
    (at === nothing || at[1] > i) && return nothing
    at[1] == i || continue
    v = get(e.nodes, (:block, VIEW_BLOCK, e.buf.path, n), nothing)
    return v isa ViewBlock ? v : nothing
  end
end

"`n` things of a kind, like 3 files or 1 folder, or nothing when there are none"
how_many(n, thing) = n == 0 ? "" : "$n $thing$(n == 1 ? "" : "s")"

"What gives each name of a page its value: `page_values` of code/sheet_field.jl, which is loaded after this file and puts itself here"
const SHEET_VALUES = Ref{Any}(nothing)

"The names that the SolidCraft design at `path` gives its page, as `design_names` makes them"
design_gives(path::AbstractString) = begin
  stem = ident(splitext(basename(path))[1])
  Tuple("$stem $what" for what in ("mass", "volume", "area", "size", "bodies", "materials"))
end

"""
The numbers of the document of `e` that the SolidCraft design at `path` gets,
in SI units, as the scripts of a page get them: its sums in lines of text, and
the rows of its sheets. A row has its name as `ident` gives it, so `Wall width`
is `wall_width`. When two give one name, the lower one counts.

A row that uses what the design itself gives the page, like its mass, is left
out. The design would change it, and it would change the design, for ever.

They're read again only when the sums or the rows may have changed.
"""
design_sums(e, path::AbstractString) = begin
  rows = SHEET_VALUES[] === nothing ? nothing : Base.invokelatest(SHEET_VALUES[], e; besides=design_gives(path))[1]
  key = (:design_sums, e.buf.path, path)
  had = get(e.nodes, key, nothing)
  had !== nothing && had[1] == sums_run[] && had[2] === rows && return had[3]
  sums = script_sums(e)[1]
  for (name, x) in something(rows, ())
    value = script_value(x)
    value === nothing || (sums[name] = value)
  end
  e.nodes[key] = (sums_run[], rows, sums)
  sums
end

own_button(::ViewBlock) = true

"""
Show the file of the `view` block `v` in the window, as a click on a link to
it does: in the tab of the page, so the agent of a tab in agent mode stays
beside it (see `in_tab!`). The block's button does it. ⌘⌥← comes back. An HTML file there keeps the sums that the block gave
its page: see `carry_sums!`.
"""
go_view!(v::ViewBlock) = begin
  e = top_editor(editor(v))
  to = v.target
  isempty(to) && return handled
  # A page of Markdown or of HTML on a web server shows in the window, and anything else in your browser
  has_scheme(to) && return (Remote.isaddress(to) && page_online(e) ? in_tab!(() -> get_page!(e, to, else_browser=true), e) : BROWSER[](to); handled)
  ispath(to) || return handled
  sent = v.sent
  in_tab!(() -> show_path!(e, to), e)
  if sent !== nothing && e.buf.path == to && html_shown(e)
    e.nodes[(:carried_sums, to)] = (sums=sent[3], shown=sent[4], page=html_part(e), given=nothing)
  end
  handled
end



# What the block shows saves its own changes with the page, like the lines of a file that it lets you change
before_save!(v::ViewBlock) = begin
  had = get(v.parts, :embed, nothing)
  had === nothing || had[2] === nothing || in_latest(before_save!, had[2])
  v
end

# When a link goes to another page, the block's line changes to say it. It changes once the view has read the line:
# until then, the line is what the view goes by. A SolidCraft design also keeps ticking here when scrolled off-screen
# so background mesh/property replies drain and the titlebar spinner settles.
block_tick!(v::ViewBlock) = begin
  d = shown_design(v)
  if d !== nothing && d.path == v.target
    e = editor(v)
    if d.model === nothing && get(d.parts, :await_sums, false) === true && !page_busy(e)
      delete!(d.parts, :await_sums)
      redraw_in!(e, 0)
    elseif haskey(d.parts, :next) || (d.model !== nothing && d.model.engine !== nothing)
      m = haskey(d.parts, :next) ? Designs.follow!(d) : d.model
      if m !== nothing
        Designs.Designs.tick!(m)
        if haskey(d.parts, :next) || Designs.Designs.busy(m)
          redraw_in!(e, 0.016)
        elseif d.readonly && (!isempty(m.doc) || !isempty(m.problem)) && m.engine !== nothing && !Designs.kept_open(d)
          Designs.Designs.close!(m)
          redraw_in!(e, 0)
        end
      end
    end
  end
  b = v.browser
  (b === nothing || v.lines === nothing || !view_web(v)) && return v
  page = Browsers.page_now(b)
  (page === nothing || b.asked != (b.address, b.html, b.base)) && return v
  e = editor(v)
  (readonly(e.buf) || e.buf.fixed || web_says(e, v.source, page)) && return v
  # The block's settings stay. Those of a page that the block holds stay above its HTML.
  said = web_lines(e, page)
  write_block!(v, v.lang, page isa Browsers.Written ? vcat(v.settings, said) : vcat(said, v.settings))
  # The view is at that page already, so it doesn't get it again
  view_web(v) && v.browser === b && Browsers.asked!(b)
  v
end

cursor(v::ViewBlock) = :arrow

# A click is the page's or the viewer's, or goes on to the document, which picks the block, or shows its line with ⌥
# held. A ⌘-click opens no file: the block's button goes to it.

# Esc gives the keyboard back to the document, once no field of the page has it. A page that fills the window goes
# back into the document.
onkey(v::ViewBlock, ev::KeyPress{Keys.escape}) = begin
  unmodified(ev) || return nothing
  (v.browser !== nothing && ev.window.focus === v.browser) || return nothing
  e = editor(v)
  zoomed_node(e, v.browser) && return zoom_out!(zooming(e))
  focus(e)
  handled
end

keyboard_part(v::ViewBlock) = begin
  view_web(v) && return web_browser(v)
  # A file that shows itself in its own way has the part of it that takes the keyboard, as the block of its kind has
  had = get(v.parts, :embed, nothing)
  had === nothing || had[2] === nothing || return in_latest(keyboard_part, had[2])
  v.crumb !== nothing && v.crumb.viewer isa Pages ? v.crumb.viewer : nothing
end

"The `view` block as HTML: embedded viewer, interactive 3D/data/media view, iframe, picture, or link"
view_html(e, v::ViewBlock) = begin
  node = v.held || isempty(v.target) ? nothing : embedded(v)
  shown = node === nothing ? nothing : Base.invokelatest(embed_html, node)
  shown === nothing || return shown
  if v.held
    held = replace(join(v.source, "\n"), '&' => "&amp;", '"' => "&quot;")
    shape = v.aspect > 0 ? "aspect-ratio:$(v.aspect)" : "height:$(round(Int, num(WEB_HIGH)))px"
    return "<iframe srcdoc=\"$held\" style=\"width:100%;$shape;border:1px solid #d8d2c8;border-radius:8px\"></iframe>"
  end
  isempty(v.target) && return nothing
  name = has_scheme(v.target) ? Browsers.whole(v.target) : String(strip(v.source[findfirst(l -> !isempty(strip(l)), v.source)]))
  shown = replace(name, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")
  if !has_scheme(v.target) && isfile(v.target)
    ext = lowercase(splitext(v.target)[2])
    # SolidCraft CAD design (.sc)
    if ext == ".sc" && v.crumb !== nothing && v.crumb.viewer isa Designs.DesignView && v.crumb.viewer.model !== nothing
      m = v.crumb.viewer.model
      m3d = mesh_html_from_shapes(m.shapes, m.colours; title=basename(v.target), unit=" mm")
      m3d === nothing || return m3d
    elseif ext in (".stl", ".3mf", ".glb")
      m3d = mesh_html_from_file(v.target; title=basename(v.target))
      m3d === nothing || return m3d
    elseif ext == ".json" && filesize(v.target) < 2_000_000
      parsed = try parse_json(read(v.target, String)) catch; nothing end
      parsed === nothing || return wrap_live("json", "<pre>$(escape(read(v.target, String)))</pre>", Dict("name" => basename(v.target), "value" => parsed); needs=(:json,))
    elseif ext in (".csv", ".tsv") && filesize(v.target) < 2_000_000
      lines = filter(!isempty, readlines(v.target))
      if !isempty(lines)
        mark = argmax(c -> count(==(c), lines[1]), (',', '\t', ';'))
        rows = [Csvs.cells(l, mark) for l in lines[1:min(end, 500)]]
        head = "<tr>" * join("<th>$(escape(c))</th>" for c in rows[1]) * "</tr>"
        body = join(("<tr>" * join("<td>$(escape(c))</td>" for c in r) * "</tr>" for r in rows[2:end]), "\n")
        tbl = "<table>\n<caption>$(escape(basename(v.target)))</caption>\n<thead>$head</thead>\n<tbody>\n$body\n</tbody>\n</table>"
        return wrap_live("table", tbl, Dict("name" => basename(v.target), "headers" => rows[1], "rows" => rows[2:end]))
      end
    elseif ext == ".pdf"
      return "<div class=\"ladder-widget\"><object data=\"$shown\" type=\"application/pdf\" style=\"width:100%;height:520px;border:1px solid var(--ld-line);border-radius:8px\"><p><a href=\"$shown\">$shown</a></p></object></div>"
    elseif ext in (".mp4", ".mov", ".m4v")
      need!(:media)
      return wrap_live("media", "<div class=\"ld-media\"><video controls preload=\"metadata\" src=\"$shown\"></video><div class=\"ld-media-bar\"><span>$(escape(basename(v.target)))</span><button class=\"ladder-btn ld-media-speed\" type=\"button\" style=\"margin-left:auto\">1×</button></div></div>"; needs=(:media,))
    elseif ext in (".mp3", ".m4a", ".wav", ".aif", ".aiff", ".aac", ".flac")
      need!(:media)
      return wrap_live("media", "<div class=\"ld-media\"><audio controls preload=\"metadata\" src=\"$shown\"></audio><div class=\"ld-media-bar\"><span>$(escape(basename(v.target)))</span><button class=\"ladder-btn ld-media-speed\" type=\"button\" style=\"margin-left:auto\">1×</button></div></div>"; needs=(:media,))
    end
  end
  ispicture(v.target) && return "<p><img src=\"$shown\" style=\"max-width:100%\"></p>"
  "<p><a href=\"$shown\">$shown</a></p>"
end

"The `Designs.DesignView` of the `n`th `view` block on the page `e`, or nothing"
view_design(e, n::Int) = begin
  v = get(e.nodes, (:block, VIEW_BLOCK, e.buf.path, n), nothing)
  (v isa ViewBlock && v.crumb !== nothing && v.crumb.viewer isa Designs.DesignView) ? (v, v.crumb.viewer) : nothing
end

"The measured physical properties of the `n`th `view` block's SolidCraft design on `e`, as `(stem, props)`, or nothing"
view_design_props(e, n::Int) = begin
  got = view_design(e, n)
  got === nothing && return nothing
  v, dv = got
  m = dv.model
  m === nothing && return nothing
  p = Designs.Designs.properties(m)
  p === nothing && return nothing
  stem = ident(splitext(basename(v.target))[1])
  isempty(stem) ? nothing : (stem, p)
end

"""
The node of `file_embed` that the `n`th `view` block of the page `e` shows,
after the name of its file as Julia knows it, or nothing
"""
view_embed(e, n::Int) = begin
  v = get(e.nodes, (:block, VIEW_BLOCK, e.buf.path, n), nothing)
  v isa ViewBlock || return nothing
  node = embedded(v)
  node === nothing && return nothing
  stem = ident(splitext(basename(v.target))[1])
  isempty(stem) ? nothing : (stem, node)
end

block_table_kind(::Type{ViewBlock}) = "view"

block_tables!(::Type{ViewBlock}, e, i::Int, t::Int, under::AbstractString, out) = begin
  v = view_block_at(e, i)
  node = v === nothing ? nothing : embedded(v)
  node === nothing && return nothing
  for (name, rows) in Base.invokelatest(embed_tables, node)
    called = isempty(name) ? String(under) : isempty(under) ? String(name) : "$under $name"
    push!(out, (first=i, last=t, under=called, rows=rows, headed=true, ranged=false))
  end
  nothing
end

block_names_whole(::Type{ViewBlock}) = true

block_names_version(::Type{ViewBlock}, e, n::Int) = begin
  v = get(e.nodes, (:block, VIEW_BLOCK, e.buf.path, n), nothing)
  v isa ViewBlock || return UInt(0)
  if v.crumb !== nothing && v.crumb.viewer isa Designs.DesignView
    m = v.crumb.viewer.model
    m === nothing && return UInt(0)
    had = get(v.parts, :design_props_ver, nothing)
    if had !== nothing && had[1] === m && had[2] == m.version && had[3] === m.properties &&
       had[4] == length(m.properties) && had[5] === m.materials && had[6] == length(m.materials) &&
       had[7] == v.target
      return had[8]::UInt
    end
    p = Designs.Designs.properties(m)
    h = if p === nothing
      UInt(0)
    else
      stem = ident(splitext(basename(v.target))[1])
      isempty(stem) ? UInt(0) : hash((stem, p))
    end
    v.parts[:design_props_ver] = (m, m.version, m.properties, length(m.properties), m.materials, length(m.materials), v.target, h)
    return h
  end
  shown = view_embed(e, n)
  shown === nothing ? UInt(0) : hash((shown[1], Base.invokelatest(embed_names_version, shown[2])))
end

"A rounded number as Julia code, without a trailing `.0` when whole"
design_num(x::Real; sigdigits::Int=5) = begin
  r = round(Float64(x), sigdigits=sigdigits)
  isinteger(r) && abs(r) < 1e15 ? string(Int(r)) : string(r)
end

design_mass(g::Real) = g >= 1000 ? "$(design_num(g / 1000))kg" : "$(design_num(g))g"
design_volume(mm3::Real) = mm3 >= 1e6 ? "$(design_num(mm3 / 1e6))litre" : mm3 >= 1000 ? "$(design_num(mm3 / 1000))cm^3" : "$(design_num(mm3))mm^3"
design_area(mm2::Real) = mm2 >= 1e6 ? "$(design_num(mm2 / 1e6))m^2" : mm2 >= 100 ? "$(design_num(mm2 / 100))cm^2" : "$(design_num(mm2))mm^2"
design_density(g_cm3::Real) = "$(design_num(g_cm3 * 1000))kg/m^3"
design_pressure(pa::Real) = pa >= 1e9 ? "$(design_num(pa / 1e9))GPa" : pa >= 1e6 ? "$(design_num(pa / 1e6))MPa" : pa >= 1e3 ? "$(design_num(pa / 1e3))kPa" : "$(design_num(pa))Pa"
design_size((x, y, z)::NTuple{3,Float64}) = "(x = $(design_num(x))mm, y = $(design_num(y))mm, z = $(design_num(z))mm)"
design_axes(v::Real, unit::AbstractString) = "$(design_num(v))$unit"
design_axes((x, y, z)::NTuple{3,Float64}, unit::AbstractString) = "(x = $(design_num(x))$unit, y = $(design_num(y))$unit, z = $(design_num(z))$unit)"

# (mass = 2kg) would be a sum that gives mass a value: a named tuple of one needs its comma
named_tuple_expr(parts::Vector{String}) = "(" * join(parts, ", ") * (length(parts) == 1 ? ",)" : ")")

# What `valid_field` found for each name. Julia's parser takes a while, and a design asks it for each of its bodies.
const VALID_FIELDS = Dict{String,Bool}()
const VALID_FIELDS_LOCK = ReentrantLock()

"True when `s` can stand as a field name in a Julia NamedTuple literal"
valid_field(s::AbstractString) = begin
  isempty(s) && return false
  hit = @lock VALID_FIELDS_LOCK get(VALID_FIELDS, s, nothing)
  hit === nothing || return hit
  ex = Meta.parse("($s = 1,)"; raise=false)
  ok = ex isa Expr && ex.head == :tuple && length(ex.args) == 1 && ex.args[1] isa Expr && ex.args[1].head == :(=) && ex.args[1].args[1] === Symbol(s)
  @lock VALID_FIELDS_LOCK VALID_FIELDS[String(s)] = ok
  ok
end

"The field name of the `k`th item `name` inside a design's `bodies` or `materials` NamedTuple"
design_field(name::AbstractString, fallback::AbstractString, k::Int) = begin
  id = ident(name)
  isempty(id) ? "$(fallback)_$k" : valid_field(id) ? id : "$(fallback)_$id"
end

"A NamedTuple expression keyed by each item's cleaned name, deduplicating collisions"
named_collection_expr(items, fallback::AbstractString, render) = begin
  used = Dict{String,Int}()
  entries = String[]
  for (k, item) in enumerate(items)
    base = design_field(item.name, fallback, k)
    n = used[base] = get(used, base, 0) + 1
    key = n == 1 ? base : "$(base)_$n"
    push!(entries, "$key = $(render(item))")
  end
  named_tuple_expr(entries)
end

"The NamedTuple expression for one body's measured physical properties"
design_body_expr(b) = begin
  parts = String["name = $(repr(b.name))"]
  b.mass_g === nothing || push!(parts, "mass = $(design_mass(b.mass_g))")
  b.volume_mm3 === nothing || push!(parts, "volume = $(design_volume(b.volume_mm3))")
  b.area_mm2 === nothing || push!(parts, "area = $(design_area(b.area_mm2))")
  b.density_g_cm3 === nothing || push!(parts, "density = $(design_density(b.density_g_cm3))")
  b.material === nothing || push!(parts, "material = $(repr(b.material))")
  b.size_mm === nothing || push!(parts, "size = $(design_size(b.size_mm))")
  named_tuple_expr(parts)
end

"The NamedTuple expression for one material used in a design"
design_material_expr(mat) = begin
  parts = String["name = $(repr(mat.name))"]
  mat.mass_g === nothing || push!(parts, "mass = $(design_mass(mat.mass_g))")
  mat.volume_mm3 === nothing || push!(parts, "volume = $(design_volume(mat.volume_mm3))")
  mat.area_mm2 === nothing || push!(parts, "area = $(design_area(mat.area_mm2))")
  mat.density_g_cm3 === nothing || push!(parts, "density = $(design_density(mat.density_g_cm3))")
  mat.young_modulus_pa === nothing || push!(parts, "young_modulus = $(design_pressure(mat.young_modulus_pa))")
  mat.poisson_ratio === nothing || push!(parts, "poisson_ratio = $(design_num(mat.poisson_ratio))")
  mat.yield_strength_pa === nothing || push!(parts, "yield_strength = $(design_pressure(mat.yield_strength_pa))")
  mat.tensile_strength_pa === nothing || push!(parts, "tensile_strength = $(design_pressure(mat.tensile_strength_pa))")
  mat.compressive_strength_pa === nothing || push!(parts, "compressive_strength = $(design_pressure(mat.compressive_strength_pa))")
  mat.thermal_conductivity_w_m_k === nothing || push!(parts, "thermal_conductivity = $(design_axes(mat.thermal_conductivity_w_m_k, "W/(m*K)"))")
  mat.specific_heat_j_kg_k === nothing || push!(parts, "specific_heat = $(design_num(mat.specific_heat_j_kg_k))J/(kg*K)")
  mat.thermal_expansion_per_k === nothing || push!(parts, "thermal_expansion = $(design_axes(mat.thermal_expansion_per_k, "/K"))")
  mat.color === nothing || push!(parts, "color = $(repr(mat.color))")
  mat.designation === nothing || push!(parts, "designation = $(repr(mat.designation))")
  named_tuple_expr(parts)
end

"The `(name, expr)` bindings a SolidCraft design gives to its page's sheets and sums"
design_names(stem::AbstractString, p) = begin
  out = Tuple{String,String}[]
  parts = String[]
  if p.mass_g !== nothing
    mass = design_mass(p.mass_g)
    push!(parts, "mass = $mass")
    push!(out, ("$stem mass", mass))
  end
  if p.volume_mm3 !== nothing
    vol = design_volume(p.volume_mm3)
    push!(parts, "volume = $vol")
    push!(out, ("$stem volume", vol))
  end
  if p.area_mm2 !== nothing
    area = design_area(p.area_mm2)
    push!(parts, "area = $area")
    push!(out, ("$stem area", area))
  end
  if hasproperty(p, :size_mm) && p.size_mm !== nothing
    sz = design_size(p.size_mm)
    push!(parts, "size = $sz")
    push!(out, ("$stem size", sz))
  end
  if hasproperty(p, :bodies) && !isempty(p.bodies)
    bodies_expr = named_collection_expr(p.bodies, "body", design_body_expr)
    push!(parts, "bodies = $bodies_expr")
    push!(out, ("$stem bodies", bodies_expr))
  end
  if hasproperty(p, :materials) && !isempty(p.materials)
    mats_expr = named_collection_expr(p.materials, "material", design_material_expr)
    push!(parts, "materials = $mats_expr")
    push!(out, ("$stem materials", mats_expr))
  end
  isempty(parts) || pushfirst!(out, (String(stem), named_tuple_expr(parts)))
  out
end

block_names(::Type{ViewBlock}, e, lines, n::Int) = begin
  shown = view_embed(e, n)
  shown === nothing || return Base.invokelatest(embed_names, shown[2], shown[1])
  got = view_design_props(e, n)
  got === nothing && return Tuple{String,String}[]
  design_names(got[1], got[2])
end

# --- a design in the page's run -------------------------------------------------------------
#
# A page runs from the top down: see code/page_run.jl. A `view` block of a
# SolidCraft design is a step of that run. It takes the numbers of the page
# over it, by the names of its parameters, and SolidCraft makes the design
# again with them. The steps under it that use its mass or its size wait until
# SolidCraft has measured the new design. The window doesn't have to draw the
# block for that: the run lets the design go on while it's out of sight.

"The path of the file that the `n`th `view` block of the page `e` shows. It's read from the block's lines when the window hasn't made the block yet."
view_path(e, n::Int) = begin
  v = get(e.nodes, (:block, VIEW_BLOCK, e.buf.path, n), nothing)
  v isa ViewBlock && return v.held ? "" : v.target
  span = block_lines(e.buf, VIEW_BLOCK, n)
  span === nothing && return ""
  try view_target(e, view_parts(e.buf.lines[span[1]+1:span[2]-1])[1]) catch; "" end
end

"True when the `n`th `view` block of `e` shows a SolidCraft design"
shows_design(e, n::Int) = begin
  yes = lowercase(splitext(view_path(e, n))[2]) in DESIGNS
  yes && Designs.Designs.Engines.warm!()
  yes
end

block_takes(::Type{ViewBlock}, e, n::Int) = begin
  got = view_design(e, n)
  got === nothing && return String[]
  unique!(String[x for p in Designs.file_params(got[2]) for x in (p.name, lowercase(p.name))])
end

block_take!(::Type{ViewBlock}, e, n::Int, values) = begin
  got = view_design(e, n)
  got === nothing || Designs.give!(got[2], Dict{String,Any}(values))
  nothing
end

block_follow!(::Type{ViewBlock}, e, n::Int) = begin
  got = view_design(e, n)
  got === nothing && return nothing
  dv = got[2]
  m = Designs.follow!(dv)
  m === nothing || Designs.Designs.tick!(m)
  nothing
end

block_waits(::Type{ViewBlock}, e, n::Int) = begin
  # Another kind of file's own view, like a board that its compiler still makes, says when it's done
  shown = view_embed(e, n)
  shown === nothing || return Base.invokelatest(embed_waits, shown[2]) === true
  shows_design(e, n) || return false
  # A design file that isn't there gives the page nothing, so nothing waits for it
  isfile(view_path(e, n)) || return false
  got = view_design(e, n)
  # Until the window has laid the block out once, it has no design to ask
  got === nothing && return true
  dv = got[2]
  m = dv.model
  m === nothing && return true
  # A design that SolidCraft can't make gives the page nothing, and nothing waits for it
  isempty(m.problem) || return false
  haskey(dv.parts, :next) && return true
  Designs.Designs.props_ready(m) || return true
  isempty(m.doc) && return true
  isfile(dv.path) && mtime(dv.path) != m.read && return true
  get(dv.parts, :given, Designs.NO_CHANGES) != Designs.from_page(dv)
end

block_will_give(::Type{ViewBlock}, e, n::Int) = begin
  shown = view_embed(e, n)
  if shown !== nothing
    Base.invokelatest(embed_waits, shown[2]) === true || return nothing
    will = Base.invokelatest(embed_will_give, shown[2], shown[1])
    return will === nothing ? nothing : filter!(!isempty, String[ident(String(x)) for x in will])
  end
  shows_design(e, n) || return nothing
  path = view_path(e, n)
  stem = ident(splitext(basename(path))[1])
  isempty(stem) ? String[] : String[stem; [ident(x) for x in design_gives(path)]]
end

# --- a costly view sleeps behind its picture ------------------------------------------------
#
# A design that SolidCraft opens, or a board that tscircuit compiles, takes
# seconds to start. Its `view` block shows a picture of it when the page opens
# again, and starts when it's used: see blocks/sleep.jl.

"The node of another kind of file's own view that `v` shows now, or nothing. It makes none."
shown_embed(v::ViewBlock) = (had = get(v.parts, :embed, nothing); had === nothing ? nothing : had[2])

block_costly(v::ViewBlock) = begin
  shown_design(v) === nothing || return true
  node = shown_embed(v)
  node !== nothing && Base.invokelatest(embed_costly, node) === true
end

block_reads(v::ViewBlock) = (node = shown_embed(v); node === nothing ? String[] : String.(Base.invokelatest(embed_reads, node)))

block_files(v::ViewBlock) = begin
  out = v.held || isempty(v.target) || has_scheme(v.target) ? String[] : String[v.target]
  node = shown_embed(v)
  node === nothing || append!(out, String.(Base.invokelatest(embed_files, node)))
  out
end

"The design that `v` shows, or nothing"
shown_design(v::ViewBlock) = v.crumb !== nothing && v.crumb.viewer isa Designs.DesignView ? v.crumb.viewer : nothing

block_ready(v::ViewBlock) = begin
  d = shown_design(v)
  d === nothing || return Designs.drawn(d)
  node = shown_embed(v)
  node === nothing || Base.invokelatest(embed_ready, node) === true
end

block_loading(v::ViewBlock) = begin
  get(v.parts, :view_deferred, false) === true && return true
  v.browser !== nothing && Browsers.loading(v.browser) && return true
  d = shown_design(v)
  if d !== nothing
    m = d.model
    (m === nothing && get(d.parts, :await_sums, false) === true) && return true
    m !== nothing && isempty(m.problem) && (haskey(d.parts, :next) || Designs.Designs.busy(m)) && return true
  end
  node = shown_embed(v)
  node !== nothing && Base.invokelatest(embed_waits, node) === true
end

# Where a design's eye is, or how another file's view is seen, goes with its picture
block_state(v::ViewBlock) = begin
  d = shown_design(v)
  d === nothing || return Designs.seen_state(d)
  node = shown_embed(v)
  node === nothing ? nothing : Base.invokelatest(embed_state, node)
end

block_state!(v::ViewBlock, state) = begin
  d = shown_design(v)
  d === nothing || return Designs.seen_state!(d, state)
  node = shown_embed(v)
  # The view of the file isn't made until the block is laid out
  node === nothing ? isempty(v.target) : Base.invokelatest(embed_state!, node, state) === true
end

BLOCKS[VIEW_BLOCK] = ViewBlock
block_name(::Type{ViewBlock}) = "View"
block_icon(::Type{ViewBlock}) = "eye"
block_insert(::Type{ViewBlock}) = ("View", ["```$VIEW_BLOCK", "", "```"], (2, 0))
block_html(e, v::ViewBlock) = view_html(e, v)
# A page of the web and a folder are no file with a change of its own, and `commit_change` says so
block_file(v::ViewBlock) = v.target
# A block in the language `web` is a view by the name that it had before. It writes its line back in its own language.
struct WebBlock end
BLOCKS[WEBVIEW] = WebBlock
block_name(::Type{WebBlock}) = "View"
block_icon(::Type{WebBlock}) = "eye"
block_make(::Type{WebBlock}, n::Int) = ViewBlock(n=n, lang=WEBVIEW)
