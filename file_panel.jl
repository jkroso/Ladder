# file_panel.jl: asks which file or folder to open, or where to save a file,
# with the system's own panel. It's AppKit's on a Mac. On Windows and on Linux
# it's the one of `choose_path` in MiniFB.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use "github.com/jkroso/MiniFB.jl" Keys choose_path can_choose

export ask_path, NO_PANEL

"What tells the person that window `w` has no panel to ask with, and what gives it one. toasts.jl puts a toast here."
const NO_PANEL = Ref{Any}(w -> @warn "Ladder found no program that shows a window for choosing a file. Install zenity or kdialog.")

"""
Ask the person for a path, with the system's own panel, and wait for it. It's
nothing when they cancel, and when window `w` isn't on the screen, like one a
test makes, since that has nothing to show a panel over.

- `save`: a name for the file, when it asks where to save one
- `folder`: true when it asks for a folder
- `from`: the folder that the panel starts in
- `kinds`: the endings of the files that can be chosen, like `["png", "jpg"]`

Some Linux desktops have no program for such a panel. There a file is saved in
`from`, with a name that no file there has, and one to open can't be chosen.
"""
ask_path(w; save::AbstractString="", folder::Bool=false, from::AbstractString="", kinds=String[]) = begin
  (w !== nothing && isopen(w)) || return nothing
  path = try
    Sys.isapple() ? mac_panel(; save, folder, from, kinds) :
    can_choose() ? choose_path(w; save, folder, from, kinds) :
    isempty(save) ? (NO_PANEL[](w); nothing) : unused(isdir(from) ? from : homedir(), save)
  catch err
    @error "Ladder couldn't ask for a file" exception=(err, catch_backtrace())
    nothing
  end
  # The panel took the keyboard and the mouse, so the window never heard them come up
  w.keys = Keys(0)
  path
end

"The path of a file called `name` in `folder`, with a number after the name when there's one already"
unused(folder, name) = begin
  stem, ending = splitext(name)
  path = joinpath(folder, name)
  n = 2
  while ispath(path)
    path = joinpath(folder, "$stem $n$ending")
    n += 1
  end
  path
end

mac_panel(; save="", folder=false, from="", kinds=String[]) = with_pool() do
  panel = isempty(save) ? msg(cls("NSOpenPanel"), "openPanel") : msg(cls("NSSavePanel"), "savePanel")
  isempty(save) || msg(panel, "setNameFieldStringValue:", nsstring(String(save)))
  isdir(from) && msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(from)))))
  if folder
    for (what, on) in ("setCanChooseFiles:" => false, "setCanChooseDirectories:" => true, "setCanCreateDirectories:" => true)
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Bool), panel, sel(what), on)
    end
  elseif !isempty(kinds)
    list = msg(cls("NSMutableArray"), "array")
    foreach(k -> msg(list, "addObject:", nsstring(String(lstrip(lowercase(k), '.')))), kinds)
    msg(panel, "setAllowedFileTypes:", list)
  end
  # 1 is the panel's Open or Save button
  ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
  jstring(msg(msg(panel, "URL"), "path"))
end
