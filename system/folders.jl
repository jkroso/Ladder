# Where Windows and Linux have the person's own folders. They can be on
# another disk, or have a name in the person's language, like Bilder.
#
#     own_folder(:downloads)   # "C:\\Users\\Sam\\Downloads". Also :pictures, :desktop and :screenshots.
#
# A folder that the system doesn't name is "". So is each one on a Mac, where
# macfolders.jl knows them.

@use "./com" guid GUID wide_at

# Windows' numbers for its folders, and the names in the file of a Linux desktop
const WINDOWS = Dict(:downloads => guid("374de290-123f-4565-9164-39c4925e467b"), :pictures => guid("33e28130-4e1e-4676-835a-98395c3bc3bb"),
                     :desktop => guid("b4bfcc3a-db2c-424c-b029-7fe99a87c641"), :screenshots => guid("b7bede81-df94-4682-a7d8-57a52620b86f"))
const LINUX = Dict(:downloads => "XDG_DOWNLOAD_DIR", :pictures => "XDG_PICTURES_DIR", :desktop => "XDG_DESKTOP_DIR")

"The folders that were found, and when. A person can move one, so the system is asked again after 10 seconds."
const found = Dict{Symbol,Tuple{Float64,String}}()
const guard = ReentrantLock()

__init__() = (empty!(found); nothing)

"The person's folder of the kind `which`, or \"\" when there's none"
own_folder(which::Symbol) = lock(guard) do
  at, path = get(found, which, (0.0, ""))
  time() - at < 10 && return path
  path = Sys.iswindows() ? windows_folder(WINDOWS[which]) : Sys.islinux() ? linux_folder(which) : ""
  found[which] = (time(), path)
  path
end

windows_folder(id::GUID) = begin
  out = Ref{Ptr{UInt16}}(C_NULL)
  # 0x4000 is for a folder that isn't there yet, so that Windows makes none
  ok = @ccall "shell32".SHGetKnownFolderPath(id::Ref{GUID}, 0x4000::UInt32, C_NULL::Ptr{Cvoid}, out::Ref{Ptr{UInt16}})::Int32
  path = ok < 0 || out[] == C_NULL ? "" : wide_at(out[])
  @ccall "ole32".CoTaskMemFree(out[]::Ptr{UInt16})::Cvoid
  path
end

linux_folder(which) = begin
  if which == :screenshots   # where GNOME and KDE save them
    path = joinpath(own_folder(:pictures), "Screenshots")
    return isdir(path) ? path : ""
  end
  file = joinpath(get(ENV, "XDG_CONFIG_HOME", joinpath(homedir(), ".config")), "user-dirs.dirs")
  named = isfile(file) ? named_folder(read(file, String), LINUX[which]) : ""
  # The system gives a folder that the person threw away the home folder as its path
  isempty(named) ? joinpath(homedir(), which == :downloads ? "Downloads" : which == :pictures ? "Pictures" : "Desktop") :
  named == homedir() ? "" : named
end

"The folder that the file of a Linux desktop's folders, `text`, gives the name `name`"
named_folder(text, name) = begin
  m = match(Regex("^\\s*$name=\"(.*)\"", "m"), text)
  m === nothing && return ""
  path = replace(replace(m[1], r"^\$HOME(?=/|$)" => homedir()), r"\\(.)" => s"\1")
  startswith(path, '/') ? (length(path) > 1 ? String(rstrip(path, '/')) : path) : ""
end

export own_folder
