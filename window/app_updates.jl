# The app's own updates, and its extensions' new code: what a window does about them in each frame, and what the settings page shows and does

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" window_of redraw_in!
@use "./update" => Update
@use "../base" exports...
@use "../blocks/live_view" reads!
@use "../cad/design_view" unsaved_designs
@use "../openscad/scad_view" unsaved_scads

export updates!, unsaved, extensions_tick!, extensions_news, extensions_act!, update_act!,
       UpdatesState, update_news, update_tick!, EXTENSION_CHECKS, check_name, check_days, extension_checks!, updater_days!

# --- the app's own updates ------------------------------------------------------------------
#
# The Ladder app gets a newer version of itself while you work, and the new
# version takes the app's place when you quit. update.jl does the work, and
# says how. The settings page has a box that turns it off, a line that says how
# far an update has got, and a button to look for one now.
#
# The app gets the new code of its extensions from GitHub too, as it opens and
# before it loads them, when the time that a menu of the settings page sets has
# gone by: see "the extensions' updates" in update.jl. The settings page has a
# line that says which extensions have new code, and a button that looks for it
# now or restarts Ladder to load it.

"What a window keeps of the app's update and of its extensions' new code"
@def mutable struct UpdatesState
  seen::Int = -1                 # the app's update as the window last saw it: its `changed`
  held::Bool = false             # a restart for the app's update waits, since a page has changes that aren't saved
  extensions_seen::Int = -1      # the extensions' new code as the window last saw it: its `changed`
  extensions_held::Bool = false  # a restart for the extensions' new code waits, for the same reason
end

"Turn on or off whether the app gets a newer version without being asked"
updates!(e, on::Bool) = begin
  e.updates = on
  Update.own().auto = on
  save_settings!(e)
  rerun!(e, :updates)
  e
end

"True when a page that's open in a window has changes that aren't in its file"
unsaved() = any(o -> dirty(o.buf) || any(dirty, values(o.buffers)) || !isempty(unsaved_designs(o)) || !isempty(unsaved_videos(o)) || !isempty(unsaved_scads(o)), editors)

"""
What happens to the app's update in each frame. Only a window of the app looks
for one: a window that a test makes doesn't. When an update gets further, the
blocks of the settings page that show it run again.
"""
update_tick!(e) = begin
  e.remember || return
  u = Update.own()
  u.auto = e.updates
  wait = Update.tick!(u)
  s = state_of(e, UpdatesState)
  if s.seen != u.changed
    s.seen = u.changed
    s.held = false
    rerun!(e, :update)
  end
  isfinite(wait) && redraw_in!(e, wait)   # while it checks or downloads, the window looks again soon
  extensions_tick!(e)
  nothing
end

"""
What happens to the extensions' new code in each frame, as `update_tick!` does
for the app. When it gets further, the block of the settings page that shows
it runs again.
"""
extensions_tick!(e) = begin
  updater_days!(e)
  x = Update.extensions()
  wait = Update.tick!(x)
  s = state_of(e, UpdatesState)
  if s.extensions_seen != x.changed
    s.extensions_seen = x.changed
    s.extensions_held = false
    rerun!(e, :extensions)
  end
  isfinite(wait) && redraw_in!(e, wait)   # while it fetches, the window looks again soon
  nothing
end

"Seconds in a day"
const DAY = 24 * 60 * 60.0

"""
How often Ladder looks for its extensions' new code, as it opens, and the
settings page's name for each: in days, with Inf for never: then only Check now looks
"""
const EXTENSION_CHECKS = [0.0 => "Each time Ladder opens", 1.0 => "Once a day", 7.0 => "Once a week", Inf => "Never"]

"The settings page's name for looking for new code each `days` days"
check_name(days) = something(get(Dict(EXTENSION_CHECKS), days, nothing), "Once a day")

"How many days from one look for new code to the next, from its name on the settings page, or nothing for a name that's no choice"
check_days(name) = (i = findfirst(p -> last(p) == name, EXTENSION_CHECKS); i === nothing ? nothing : first(EXTENSION_CHECKS[i]))

"Give the extensions' updater the days of `e` from one look to the next"
updater_days!(e) = (Update.extensions().every = e.extension_days * DAY; e)

"Look for the extensions' new code as Ladder opens, each `days` days: 0 each time, and Inf never"
extension_checks!(e, days) = begin
  days in first.(EXTENSION_CHECKS) || return e
  e.extension_days = days
  updater_days!(e)
  save_settings!(e)
  rerun!(e, :extension_days)
  e
end

"A sentence or two on the extensions' new code, for the settings page"
extensions_news(e) = begin
  reads!(e, :extension_days)
  reads!(e, :extensions)
  state_of(e, UpdatesState).extensions_held && return "Save your changes first. A page has changes that aren't in its file, and a restart would lose them."
  Update.says(Update.extensions())
end

"""
Do what the settings page's button for the extensions offers: look for new
code, or restart Ladder to load it. A restart closes every window, each
extension moves up to its new code, and Ladder opens again. It doesn't happen
while a page has changes that aren't saved.
"""
extensions_act!(e) = begin
  x = Update.extensions()
  if Update.action(x) === :restart && unsaved()
    state_of(e, UpdatesState).extensions_held = true
    return rerun!(e, :extensions)
  end
  Update.act!(x)
  rerun!(e, :extensions)
  x.again && foreach(o -> (w = window_of(o); w === nothing || close(w)), copy(editors))
  nothing
end

"A sentence or two on how far the app's update has got, for the settings page"
update_news(e) = begin
  reads!(e, :updates)
  reads!(e, :update)
  state_of(e, UpdatesState).held && return "Save your changes first. A page has changes that aren't in its file, and a restart would lose them."
  Update.says(Update.own())
end

"""
Do what the button on the settings page offers: look for a newer version, get
it, or restart to use it. A restart closes every window, and the new version
opens once it's in the app's place. It doesn't happen while a page has changes
that aren't saved.
"""
update_act!(e) = begin
  u = Update.own()
  if Update.action(u) === :restart && unsaved()
    state_of(e, UpdatesState).held = true
    return rerun!(e, :update)
  end
  Update.act!(u)
  rerun!(e, :update)
  u.again && foreach(o -> (w = window_of(o); w === nothing || close(w)), copy(editors))
  nothing
end
