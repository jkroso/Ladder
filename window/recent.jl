# The files, the folders and the web pages that you opened last, which the file finder (⌘O) lists first

@use "../base" exports...
@use "../files/remote" => Remote

export RECENT_MOST, keep_recent!, recent_file, recent_places, recent_name

# --- the places that you opened last -----------------------------------------------------
#
# Each file or folder that a window shows goes to the top of a list, which a
# file beside the settings keeps: one place on each line, the newest first.
# A page from the web is there as its address, like https://example.com/notes.md,
# not as its file in the browser folder. The file finder lists them first.
#
# Only a window that writes its settings to the settings file keeps this list,
# and reads it. So a test's window and the app's warm-up while it's built leave
# your list as it is. The pages of the settings aren't in it, as ⌘, shows them. The dev app and the installed app
# share the list, as they share the settings.

"How many places the list keeps. An older one goes."
const RECENT_MOST = 50

"The file that keeps the places that you opened last. It's beside the settings file."
recent_file() = joinpath(dirname(settings_file()), "recent")

"""
The place that the file or the folder at `path` is in the list: a page of the
browser folder is its web address, and anything else is its path. It's
nothing for what's neither on the Mac nor on the web, like a new tab.
"""
recent_place(path::AbstractString) = begin
  in_browser(path) && return web_address(path)
  (isremote(path) || ispath(path)) ? String(path) : nothing
end

"""
Put the file or the folder at `path`, which the window of `e` shows, at the top
of the list of places that you opened last. It was in the list once at most.
"""
keep_recent!(e, path) = begin
  (e.remember && !issettings(path)) || return nothing
  place = recent_place(path)
  place === nothing && return nothing
  try
    file = recent_file()
    was = isfile(file) ? readlines(file) : String[]
    # The place was at the top already, so the file needn't change
    !isempty(was) && first(was) == place && return nothing
    kept = first([place; filter(p -> p != place && !isempty(p), was)], RECENT_MOST)
    mkpath(dirname(file))
    write(file, join(kept, "\n") * "\n")
  catch
    # A list that can't be written only means that the finder doesn't list this place
  end
  nothing
end

"The places that you opened last, the newest first: those that are still on the Mac, and the web pages. A window that doesn't write its settings has none."
recent_places(e) = begin
  e.remember || return String[]
  file = recent_file()
  isfile(file) || return String[]
  places = try readlines(file) catch; String[] end
  filter(p -> isremote(p) || (isabspath(p) && ispath(p)), places)
end

"What the finder's row calls `place`: the name of a file or a folder, and a web page's address without its https://"
recent_name(place::AbstractString) =
  isremote(place) ? Remote.label(place) : (name = basename(rstrip(place, '/')); isempty(name) ? String(place) : name)
