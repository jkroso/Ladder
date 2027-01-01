# Which app opens a file on Windows and on Linux, when a person double-clicks
# it there. `opener_name(path)` gives the app's name, like Photos or "Image
# Viewer", or "" when the system has no app for the file. A Mac says it itself:
# see `opener` in folder_page.jl.
#
# Windows is asked. Linux has no one to ask without starting a program, so this
# reads the files that `xdg-open` and the desktops read:
#
#   mime/globs2                  the kind of a file, like image/png, by the end of its name
#   mime/subclasses              the kind that each kind is a special case of
#   mimeapps.list                the app that the person or the desktop chose for a kind
#   applications/mimeinfo.cache  the apps that say they open a kind
#   applications/*.desktop       an app, with its name

export opener_name, is_installed, ask_default!

# --- Windows ------------------------------------------------------------------------

const IGNORE_UNKNOWN, EXECUTABLE, FRIENDLY_NAME = 0x00000400, Cint(2), Cint(4)

"What Windows says of the app for the files that end in `ending`, like .png"
association(ending, what) = begin
  words, n = zeros(UInt16, 1024), Ref(UInt32(1024))
  given = push!(transcode(UInt16, String(ending)), 0x0000)
  answer = @ccall "shlwapi".AssocQueryStringW(IGNORE_UNKNOWN::UInt32, what::Cint, given::Ptr{UInt16}, C_NULL::Ptr{UInt16}, words::Ptr{UInt16}, n::Ref{UInt32})::Int32
  answer == 0 && n[] > 1 ? transcode(String, words[1:n[]-1]) : ""
end

windows_opener(path) = begin
  ending = splitext(path)[2]
  isempty(ending) && return ""
  # An app from the Microsoft Store has a name and no program. A Ladder that runs from a folder has no name of its own.
  lowercase(basename(association(ending, EXECUTABLE))) == "ladder.exe" && return "Ladder"
  name = association(ending, FRIENDLY_NAME)
  endswith(lowercase(name), ".exe") ? name[1:end-4] : name
end

# --- Linux -----------------------------------------------------------------------------

folders(name, otherwise) = (found = get(ENV, name, ""); String.(filter(!isempty, split(isempty(found) ? otherwise : found, ':'))))
config_folders() = [get(ENV, "XDG_CONFIG_HOME", joinpath(homedir(), ".config")); folders("XDG_CONFIG_DIRS", "/etc/xdg")]
data_folders() = [get(ENV, "XDG_DATA_HOME", joinpath(homedir(), ".local", "share")); folders("XDG_DATA_DIRS", "/usr/local/share:/usr/share")]

"The lines of the file at `path`, or none when it can't be read"
lines_of(path) = isfile(path) ? (try readlines(path) catch; String[] end) : String[]

"The kind of file that ends as `name` does, like image/png, or \"\""
mime_of(name) = begin
  name = lowercase(name)
  best, kind, long = -1, "", 0
  for dir in data_folders(), line in lines_of(joinpath(dir, "mime", "globs2"))
    startswith(line, '#') && continue
    parts = split(line, ':')
    length(parts) >= 3 && startswith(parts[3], "*.") && endswith(name, lowercase(parts[3][2:end])) || continue
    weight = something(tryparse(Int, parts[1]), 0)
    # The heaviest wins, and then the longest: .tar.gz before .gz
    (weight, ncodeunits(parts[3])) > (best, long) && ((best, long, kind) = (weight, ncodeunits(parts[3]), String(parts[2])))
  end
  kind
end

"The kind `mime`, then the kinds that it's a special case of. Each kind of text is plain text too."
kinds(mime) = begin
  out = [mime]
  i = 1
  while i <= length(out) && length(out) < 20
    for dir in data_folders(), line in lines_of(joinpath(dir, "mime", "subclasses"))
      pair = split(line)
      length(pair) == 2 && pair[1] == out[i] && !(pair[2] in out) && push!(out, String(pair[2]))
    end
    i += 1
  end
  startswith(mime, "text/") && !("text/plain" in out) && push!(out, "text/plain")
  out
end

"The apps that the part `[section]` of the file at `path` gives for the kind `mime`, as the names of their .desktop files"
apps_in(path, section, mime) = begin
  inside = false
  for line in lines_of(path)
    line = strip(line)
    if startswith(line, '[')
      inside = line == "[$section]"
    elseif inside && startswith(line, mime * "=")
      return String.(filter(!isempty, strip.(split(line[ncodeunits(mime)+2:end], ';'))))
    end
  end
  String[]
end

"The name of the app whose .desktop file is called `id`, or \"\" when it isn't installed"
desktop_name(id) = begin
  for dir in data_folders(), place in (id, replace(id, '-' => '/'; count=1))
    inside = false
    for line in lines_of(joinpath(dir, "applications", place))
      startswith(line, '[') && (inside = strip(line) == "[Desktop Entry]")
      inside && startswith(line, "Name=") && return String(strip(line[6:end]))
    end
  end
  ""
end

linux_opener(path) = begin
  mime = mime_of(basename(path))
  isempty(mime) && return ""
  desktop = lowercase.(split(get(ENV, "XDG_CURRENT_DESKTOP", ""), ':'; keepempty=false))
  lists = [joinpath(dir, name) for dir in [config_folders(); joinpath.(data_folders(), "applications")] for name in ["$d-mimeapps.list" for d in desktop] ∪ ["mimeapps.list"]]
  caches = [joinpath(dir, "applications", "mimeinfo.cache") for dir in data_folders()]
  for kind in kinds(mime), (files, section) in ((lists, "Default Applications"), (lists, "Added Associations"), (caches, "MIME Cache")), file in files
    for id in apps_in(file, section, kind)
      name = desktop_name(id)
      isempty(name) || return name
    end
  end
  ""
end

# --- Ladder itself, as the app for Markdown files -----------------------------------------

"Does the key `name` of the part of Windows' registry that's the person's own exist?"
has_key(name) = begin
  key = Ref{Ptr{Cvoid}}(C_NULL)
  words = push!(transcode(UInt16, String(name)), 0x0000)
  # 0x80000001 is HKEY_CURRENT_USER, and 0x20019 is to read it
  answer = @ccall "advapi32".RegOpenKeyExW(Ptr{Cvoid}(0x80000001 % Int32 % Int % UInt)::Ptr{Cvoid}, words::Ptr{UInt16}, 0::UInt32, 0x20019::UInt32, key::Ref{Ptr{Cvoid}})::Int32
  answer == 0 || return false
  @ccall "advapi32".RegCloseKey(key[]::Ptr{Cvoid})::Int32
  true
end

"Has the person installed Ladder, with app/install.cmd on Windows or app/install.sh on Linux? The system can't offer it for a kind of file before that."
is_installed() = Sys.iswindows() ? has_key("Software\\Classes\\Ladder.File") :
                 Sys.islinux() && isfile(joinpath(first(data_folders()), "applications", "ladder.desktop"))

"""
Make Ladder the app that opens Markdown files on Linux, or show the person where
to do it on Windows, which lets no app do it for them. `show(address)` opens
the address of a page of Windows' settings. False when Ladder isn't installed.
"""
ask_default!(show) = begin
  is_installed() || return false
  Sys.iswindows() && return (show("ms-settings:defaultapps?registeredAppUser=Ladder"); true)
  tool = Sys.which("xdg-mime")
  tool !== nothing && success(pipeline(`$tool default ladder.desktop text/markdown`; stdout=devnull, stderr=devnull))
end

"The name of the app that opens the file at `path`, or \"\" when Windows or Linux has none for it"
opener_name(path::AbstractString) = Sys.iswindows() ? windows_opener(path) : Sys.islinux() ? linux_opener(path) : ""
