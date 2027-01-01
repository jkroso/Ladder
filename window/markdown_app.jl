# The app for Markdown files: the button that makes Ladder the app that opens them, and the files that macOS asks it to open

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of open_url redraw_in!
@use "github.com/jkroso/UI.jl/Interface/objc" cls msg nsstring with_pool
@use "../app/facts" APP_ID
@use "../system/opener" opener_name is_installed ask_default!
@use "../base" exports...
@use "../blocks/live_view" DefaultAsked
@use "../files/webpage_view" html_page
@use "../files/remote" => Remote
@use "../files/remote_page" navigate!

export MARKDOWN_TYPE, app_path, await_default!, inbox, markdown_type, open_outside, open_outside!,
       outside_button, receive!

# --- the app for Markdown files ----------------------------------------------------------
#
# macOS keeps, for each kind of file, the app that opens it when you
# double-click one. The settings page has a button that makes Ladder that app
# for Markdown files. macOS then tells Ladder which file to open with a
# message, not with an argument, so the app keeps a list of the files it's
# been asked for and the window opens them.

const MARKDOWN_TYPE = "net.daringfireball.markdown"   # macOS's name for the kind of file that Markdown is

"macOS's object for the kind of file that Markdown is"
markdown_type() = begin
  # The class is in a framework that a window loads, but a test without a window hasn't
  ccall(:dlopen, Ptr{Cvoid}, (Cstring, Cint), "/System/Library/Frameworks/UniformTypeIdentifiers.framework/UniformTypeIdentifiers", 1)
  msg(cls("UTType"), "typeWithIdentifier:", nsstring(MARKDOWN_TYPE))
end

"Where the Ladder app is on this Mac, or its name on Windows and Linux, or an empty string when it isn't installed"
app_path() = Sys.isapple() ? with_pool(() -> url_path(msg(workspace(), "URLForApplicationWithBundleIdentifier:", nsstring(APP_ID)))) :
             is_installed() ? "Ladder" : ""

"The app that opens a Markdown file when you double-click one, or an empty string when macOS can't say"
markdown_app() = begin
  Sys.isapple() || return opener_name("page.md")
  with_pool() do
    type = markdown_type()
    type == C_NULL ? "" : url_path(msg(workspace(), "URLForApplicationToOpenContentType:", type))
  end
end

"""
Open the file at `path` in the app that the Mac uses for it. A file that the
Mac has no app for shows in the Finder.
"""
open_outside(path) = begin
  isfile(path) || return
  isempty(opener(path)) && Sys.isapple() ? show_in_finder(path) : open_url(path)
  nothing
end

"Open the file that the page shows in the app that the Mac uses for it"
open_outside!(e) = (open_outside(e.buf.path); e)

"""
The top bar's button that opens the file of a page that's only shown in the
app that the Mac uses for it, since that app can change it. A folder, or a
file that no app opens, has no button: it would only show it in the Finder.
Nor has a file that the Mac opens in Ladder, which shows it already. Nor has an
HTML file: its app is a web browser, and Ladder is one for it.
"""
outside_button(e) = isempty(outside_app(e.buf.path)) || html_page(e.buf) ? () : (button(e, :outside, "box-arrow-up-right"),)

"""
Ask macOS to make Ladder the app that opens Markdown files. macOS shows a
dialog of its own that asks you to confirm, and changes the app when you say
yes. It's true when macOS was asked. It's false when the Ladder app isn't
installed on this Mac, because macOS would then ask about an app with no name.
Linux changes the app at once, and Windows shows the page of its settings for it.
"""
make_default!() = begin
  Sys.isapple() || return ask_default!(open_url)
  isempty(app_path()) && return false
  with_pool() do
    # 0xffffffff is every way of opening a file: to read it, to change it and so on
    ccall((:LSSetDefaultRoleHandlerForContentType, "/System/Library/Frameworks/CoreServices.framework/CoreServices"), Int32,
          (Ptr{Cvoid}, UInt32, Ptr{Cvoid}), nsstring(MARKDOWN_TYPE), 0xffffffff, nsstring(APP_ID)) == 0
  end
end

"""
Look for your answer to macOS's dialog, twice a second for two minutes after
the button on the settings page. When the app for Markdown files changes, the
blocks that show which app it is run again.
"""
await_default!(e) = begin
  kept = state_of(e, DefaultAsked)
  asked = kept.asked
  asked === nothing && return
  at, before, checked = asked
  now = time()
  if now - checked >= 0.5
    if markdown_app() != before
      kept.asked = nothing
      return rerun!(e, :app)
    end
    now - at > 120 && return (kept.asked = nothing)
    kept.asked = (at, before, now)
  end
  # Nothing else may happen in the window while the dialog is open, so ask for the next look
  redraw_in!(e, 0.5)
end

"""
The files that macOS asked Ladder to open, which it hasn't opened yet. macOS
asks when you double-click a Markdown file in the Finder or drop one on
Ladder's icon. The app puts its own list here. On Windows and Linux another
Ladder gives the files, and an empty string when you started Ladder with none:
see app/one_ladder.jl.
"""
const inbox = Ref(String[])

"""
Show the last file or folder that macOS asked for. A window shows one file, so
that's the one to show. It's true when macOS asked for something. Another
Ladder can also give a new file, as `ladder notes.md` does, or an address.
"""
receive!(e) = begin
  files = inbox[]
  isempty(files) && return false
  path = pop!(files)
  empty!(files)
  Remote.on_web(path) ? navigate!(e, path) : isdir(path) ? open_on_folder!(e, path) :
    (isfile(path) || !isempty(path) && !Sys.isapple()) && open!(e, path)
  touch!(e)
  true
end
