# A folder's own theme: colours for the pages of one folder, and of each folder in it
#
# A folder can have colours of its own: Sepia, Paper or Night. Its own page,
# the file `.ladder`, says which, with a line of front matter:
#
#     ---
#     theme: night
#     ---
#
# A window that shows a page or a folder in that folder, or in any folder in
# it, has those colours, and so do its sidebar, its top bar and its panels.
# The nearest folder with a theme of its own wins, so a folder in it can have
# other colours. Everywhere else a window has the theme of the settings. The
# settings window always has the theme of the settings, as its page is where
# you choose that theme.
#
# The menu of a folder has Theme, which writes that line or takes it away.
# The palette's Theme command asks where first: in the folder that the window
# is in, or everywhere. In a folder with a theme of its own, it starts with
# that folder. A folder that had no page gets one with only that line, and a
# page that's left with nothing goes. The line changes nothing else that the
# page does: a page that gives the folder a kind still gives it.
#
# The theme is front matter, and not code, so a window reads it in a frame and
# doesn't wait for the page to run. A window looks for its folder's theme
# when it shows another page or folder, when Ladder wrote a theme, and a
# second after it last looked, for a page that changed outside Ladder.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" redraw_in!
@use "../markdown" front_matter matter_keys
@use "../base" exports...

export own_theme, theme_from, theme_place, window_theme, folder_theme!, with_theme_line, folder_theme_tick!,
       theme_here!, THEMES_WRITTEN, ThemeLooked, theme_name

"Each folder's theme, as its page says it, by the folder's path: when the page was saved, and the theme or nothing"
const OWN_THEMES = Dict{String,Tuple{Float64,Union{Nothing,Symbol}}}()

"How many times Ladder wrote a folder's theme. A window looks for its folder's theme again when this has grown."
const THEMES_WRITTEN = Ref(0)

"What the palette and a folder's menu call the theme `t`, like Night"
theme_name(t::Symbol) = titlecase(string(t))

"""
The theme that the page of the folder at `dir` gives the folder, or nothing:
the `theme` of its front matter, when it's Sepia, Paper or Night.
"""
own_theme(dir::AbstractString) = begin
  file = joinpath(dir, FOLDER_PAGE)
  # A folder that macOS doesn't let Ladder look in, like the Trash without Full Disk Access, has no page
  st = try stat(file) catch; nothing end
  if st === nothing || !isfile(st)
    delete!(OWN_THEMES, dir)
    return nothing
  end
  kept = get(OWN_THEMES, dir, nothing)
  kept !== nothing && kept[1] == st.mtime && return kept[2]
  said = try get(matter_keys(readlines(file)), "theme", "") catch; "" end
  t = Symbol(lowercase(strip(said)))
  t = t in THEME_ORDER ? t : nothing
  OWN_THEMES[dir] = (st.mtime, t)
  t
end

"""
The nearest folder from `dir` up that has a theme of its own, with the
theme, as `(folder, theme)`. Nothing when no folder on the way has one.
"""
theme_from(dir::AbstractString) = begin
  isabspath(dir) || return nothing
  d = normpath(dir)
  length(d) > 1 && (d = rstrip(d, '/'))
  while true
    t = own_theme(d)
    t === nothing || return (String(d), t)
    up = dirname(d)
    up == d && return nothing
    d = up
  end
end

"""
The folder that the window of `e` is in, for its theme: the folder that its
page shows, or the folder of the file that it shows, or the sidebar's folder
while it shows no file. Nothing for a page that isn't on the Mac.
"""
theme_place(e) = begin
  path = e.buf.path
  isempty(path) && return isabspath(e.folder) ? e.folder : nothing
  isabspath(path) || return nothing
  e.buf.view == :file && isdir(path) ? path : dirname(path)
end

"What a window found when it last looked for its folder's theme"
@def mutable struct ThemeLooked
  key::Tuple = ()      # the page's path, its view and the sidebar's folder then
  written::Int = -1    # THEMES_WRITTEN then
  at::Float64 = 0.0    # when
  found::Union{Nothing,Tuple{String,Symbol}} = nothing   # the folder whose theme the window has, and the theme
end

"""
The folder whose theme the window of `e` has, with the theme, as
`(folder, theme)`, or nothing when it has the theme of the settings.
"""
window_theme(e) = begin
  e.settings && return nothing
  s = state_of(e, ThemeLooked)
  key = (e.buf.path, e.buf.view, e.folder)
  if s.key != key || s.written != THEMES_WRITTEN[] || time() - s.at > 1
    place = try theme_place(e) catch; nothing end
    s.found = place === nothing ? nothing : theme_from(place)
    s.key, s.written, s.at = key, THEMES_WRITTEN[], time()
  end
  s.found
end

"""
Give the window of `e` the theme that it shows in this frame, and give it
back: the one that the palette shows for now, or else its folder's, or else
the theme of the settings. When the theme in place of the settings' changes,
the page's text is laid out again in the new colours, and each live block that
reads the theme runs again. A change to the settings' theme does that itself.
"""
folder_theme_tick!(e) = begin
  s = state_of(e, ShownTheme)
  found = window_theme(e)
  over = something(s.preview, found === nothing ? nothing : found[2], Some(nothing))
  starting, was = s.name === :none, s.over
  s.over, s.name = over, something(over, e.theme)
  if starting
    over === nothing || empty!(e.flows)
  elseif was != over
    empty!(e.flows)
    rerun!(e, :theme)
  end
  s.name
end

"""
The text of a folder's page `text` with the theme `name` in its front matter,
or with no theme for nothing. Its other lines stay as they are. Front matter
that's left with no line goes.
"""
with_theme_line(text::AbstractString, name::Union{Nothing,Symbol}) = begin
  lines = split(text, '\n')
  stop = front_matter(lines)
  toml = stop > 0 && rstrip(lines[1]) == "+++"
  said = toml ? r"^\s*theme\s*="i : r"^theme\s*:"i
  keys = String[l for l in (stop > 0 ? lines[2:stop-1] : ()) if !occursin(said, l)]
  name === nothing || push!(keys, toml ? "theme = \"$name\"" : "theme: $name")
  body = join(lines[stop+1:end], '\n')
  all(l -> isempty(strip(l)), keys) && return body
  fence = toml ? "+++" : "---"
  join([fence; keys; fence], '\n') * "\n" * body
end

"""
Give the folder at `dir`, and each folder in it with no theme of its own, the
theme called `name`. With nothing, the folder has no theme of its own, and it
has the colours of the folder that it's in, or the theme of the settings. It
writes the folder's own page: see "a folder's own theme".
"""
folder_theme!(dir::AbstractString, name::Union{Nothing,Symbol}) = begin
  name === nothing || name in THEME_ORDER || error("The colours are Sepia, Paper and Night. $name isn't one of them.")
  file = joinpath(dir, FOLDER_PAGE)
  was = isfile(file) ? read(file, String) : ""
  text = with_theme_line(was, name)
  text == was && return nothing
  isempty(strip(text)) ? rm(file) : write(file, text)
  THEMES_WRITTEN[] += 1
  foreach(o -> redraw_in!(o, 0), editors)
  nothing
end

"""
Use the colours called `name` where the window of `e` is: for the folder
whose theme it has, or else everywhere, as the settings' theme. It's what a
page's code does with `page_theme!`.
"""
theme_here!(e, name::Symbol) = begin
  found = window_theme(e)
  found === nothing ? theme!(e, name) : folder_theme!(found[1], name)
end

"""
The Theme item of the menu of the folder at `path`: Sepia, Paper and Night,
and last, the colours that the folder has with none of its own, like
"Same as Notes" or "Same as Everywhere".
"""
theme_item(path::AbstractString) = begin
  above = path == dirname(path) ? nothing : theme_from(dirname(path))
  "Theme" => [theme_name.(THEME_ORDER)..., above === nothing ? "Same as Everywhere" : "Same as $(basename(above[1]))"]
end

"The place of the folder's own theme in its menu's Theme item, for a tick: the last for none"
theme_ticked(path::AbstractString) = (t = own_theme(path); t === nothing ? length(THEME_ORDER) + 1 : findfirst(==(t), THEME_ORDER))

"""
Give the folder at `path` the `j`th theme of its menu's Theme item: one of
the colours, or none of its own for the last. A toast says so when its page
can't be written.
"""
theme_act!(e, path::AbstractString, j::Integer) = begin
  j in 1:length(THEME_ORDER)+1 || return nothing
  try
    folder_theme!(path, j <= length(THEME_ORDER) ? THEME_ORDER[j] : nothing)
  catch err
    say_result!(e, "Ladder couldn't change the theme of $(basename(path)). " * trouble(err))
  end
  nothing
end
