# Asks the system what it knows of a file: on a Mac its NSURL resource values
# and dates, like when it was made and when it was added to its folder, the
# kind that the Finder calls it, and the site that it was downloaded from. desktop.jl,
# blog.jl and main.jl's folder pages use it.
#
#     date_of(path, "NSURLCreationDateKey")   # seconds since 1970, or nothing
#     made(path)                              # when the file was made, or mtime
#     added(path)                             # when the file came into its folder, or mtime
#     finder_kind(path)                       # "PNG image", as the Finder's Kind column says
#     site(path)                              # "github.com", the site that a downloaded file came from, or ""

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg get_value nsstring jstring with_pool
@use "github.com/jkroso/UI.jl/Interface/Web/url" site_name

const Object = Ptr{Cvoid}

"What macOS says of the file at `path` under `key`, one of the keys of an NSURL: an object, or C_NULL. Run inside `with_pool`."
resource(path, key) = begin
  Sys.isapple() || return C_NULL
  url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(path))
  out = Ref{Object}(C_NULL)
  ok = ccall((:objc_msgSend, libobjc), Bool, (Object, Object, Ref{Object}, Object, Object),
             url, sel("getResourceValue:forKey:error:"), out, nsstring(key), C_NULL)
  ok ? out[] : C_NULL
end

"""
When the file at `path` was made, as the disk has it on Windows or Linux, in
seconds since 1970. It's nothing where the disk doesn't keep that.
"""
born(path) = try
  GC.@preserve path if Sys.iswindows()
    said = zeros(UInt32, 9)   # a WIN32_FILE_ATTRIBUTE_DATA: what it is, and then three times of two numbers each
    (@ccall "kernel32".GetFileAttributesExW(path::Cwstring, 0::Cint, said::Ptr{UInt32})::Cint) == 0 && return nothing
    # Windows counts tenths of a microsecond since 1601
    (UInt64(said[3]) << 32 | said[2]) / 1e7 - 11644473600
  elseif Sys.islinux()
    said = zeros(UInt32, 64)  # a statx. Its first number says which of the facts asked for it has.
    (@ccall statx((-100)::Cint, path::Cstring, 0::Cint, 0x800::Cuint, said::Ptr{UInt32})::Cint) == 0 && said[1] & 0x800 != 0 || return nothing
    (UInt64(said[22]) << 32 | said[21]) + said[23] / 1e9
  end
catch
  nothing
end

"""
What macOS says of the file at `path` under `key`, a key of an NSURL that names
a date: the date in seconds, or nothing. Windows and Linux say only when the
file was made, which is also when it came to the folder that it was made in.
"""
date_of(path, key) = begin
  Sys.isapple() || return key in ("NSURLCreationDateKey", "NSURLAddedToDirectoryDateKey") ? born(path) : nothing
  try
    with_pool() do
      val = resource(path, key)
      val != C_NULL ? get_value(Float64, val, "timeIntervalSince1970") : nothing
    end
  catch
    nothing
  end
end

"When the folder or the file at `path` came into the folder that it's in, as the Finder's Date Added. It's when it last changed where the system doesn't say."
added(path::AbstractString) = something(date_of(path, "NSURLAddedToDirectoryDateKey"), Some(mtime(path)))

"When the folder or the file at `path` was made. It's when it last changed where the system doesn't say."
made(path::AbstractString) = something(date_of(path, "NSURLCreationDateKey"), Some(mtime(path)))

"""
What the Finder calls the kind of the folder or the file at `path`, as its Kind
column says it: `Folder`, `PNG image`, `Markdown`, or the app that opens it, like
`Zed.app Document`. It's `Document` where macOS doesn't say. macOS answers in
about 0.1 ms. Windows and Linux aren't asked: there it's from the end of the
file's name, like `PNG file`.
"""
finder_kind(path::AbstractString) = begin
  if !Sys.isapple()
    isdir(path) && return "Folder"
    ext = splitext(path)[2]
    return length(ext) < 2 ? "Document" : uppercase(ext[2:end]) * " file"
  end
  try
    with_pool() do
      said = resource(path, "NSURLLocalizedTypeDescriptionKey")
      said != C_NULL ? jstring(said) : "Document"
    end
  catch
    "Document"
  end
end

# --- where a file came from ---------------------------------------------------------------

"""
The bytes that the system keeps with the file at `path` under `name`, beside
what's in it, or nothing when it keeps none. A Mac and Linux keep them as an
extended attribute, and Windows as a second stream of the file.
"""
extra(path::AbstractString, name::AbstractString) = begin
  if Sys.iswindows()
    data = try open(read, "$path:$name") catch; UInt8[] end
    return isempty(data) ? nothing : data
  elseif Sys.islinux()
    # Linux lets a program choose the names that start with user.
    n = @ccall getxattr(path::Cstring, "user.$name"::Cstring, C_NULL::Ptr{Cvoid}, 0::Csize_t)::Cssize_t
    n > 0 || return nothing
    data = Vector{UInt8}(undef, n)
    got = @ccall getxattr(path::Cstring, "user.$name"::Cstring, data::Ptr{UInt8}, n::Csize_t)::Cssize_t
    return got == n ? data : nothing
  end
  n = ccall(:getxattr, Cssize_t, (Cstring, Cstring, Ptr{Cvoid}, Csize_t, UInt32, Cint), path, name, C_NULL, 0, 0, 0)
  n > 0 || return nothing
  data = Vector{UInt8}(undef, n)
  got = ccall(:getxattr, Cssize_t, (Cstring, Cstring, Ptr{UInt8}, Csize_t, UInt32, Cint), path, name, data, n, 0, 0)
  got == n ? data : nothing
end

"""
Keep `value` with the file at `path` under `name`: `extra` gives it back.
Nothing happens where the disk can't keep it, such as on a memory stick.
"""
keep_extra!(path::AbstractString, name::AbstractString, value::AbstractString) = begin
  if Sys.isapple()
    @ccall setxattr(path::Cstring, name::Cstring, value::Cstring, sizeof(value)::Csize_t, 0::UInt32, 0::Cint)::Cint
  elseif Sys.islinux()
    @ccall setxattr(path::Cstring, "user.$name"::Cstring, value::Cstring, sizeof(value)::Csize_t, 0::Cint)::Cint
  else
    # Writing the second stream sets the time that the file was last changed, so it gets its own time back
    try
      was = mtime(path)
      write("$path:$name", value)
      f = Base.Filesystem.open(path, Base.Filesystem.JL_O_RDWR)
      try Base.Filesystem.futime(f, was, was) finally close(f) end
    catch
    end
  end
  nothing
end

"The texts of a list that macOS wrote as a property list in `data`"
texts(data::Vector{UInt8}) = begin
  found = String[]
  try
    with_pool() do
      d = ccall((:objc_msgSend, libobjc), Object, (Object, Object, Ptr{UInt8}, UInt), cls("NSData"), sel("dataWithBytes:length:"), data, length(data))
      list = ccall((:objc_msgSend, libobjc), Object, (Object, Object, Object, UInt, Object, Object),
                   cls("NSPropertyListSerialization"), sel("propertyListWithData:options:format:error:"), d, 0, C_NULL, C_NULL)
      (list != C_NULL && ccall((:objc_msgSend, libobjc), Bool, (Object, Object, Object), list, sel("isKindOfClass:"), cls("NSArray"))) || return
      for i in 0:get_value(UInt, list, "count")-1
        item = ccall((:objc_msgSend, libobjc), Object, (Object, Object, UInt), list, sel("objectAtIndex:"), i)
        ccall((:objc_msgSend, libobjc), Bool, (Object, Object, Object), item, sel("isKindOfClass:"), cls("NSString")) && push!(found, jstring(item))
      end
    end
  catch
  end
  found
end

"The addresses that the file at `path` was downloaded from, as the browser wrote them: the file's own address, and the page that had the link"
sources(path::AbstractString) = begin
  data = extra(path, Sys.isapple() ? "com.apple.metadata:kMDItemWhereFroms" : Sys.iswindows() ? "Zone.Identifier" : "xdg.origin.url")
  data === nothing && return String[]
  Sys.isapple() && return texts(data)
  text = String(data)
  isvalid(text) || return String[]
  Sys.iswindows() || return [text]   # few browsers on Linux write it
  # Lines like HostUrl=https://…, which a browser on Windows writes beside the mark that the file came from the web
  [String(strip(m[1])) for name in ("HostUrl", "ReferrerUrl") for m in eachmatch(Regex("^$name=(.*)\$", "m"), text)]
end

"The site that the file at `path` was downloaded from: the site of the page that had the link, or else of the file's own address. It's \"\" for a file that wasn't downloaded."
site(path::AbstractString) = begin
  found = filter(!isempty, map(site_name, sources(path)))
  isempty(found) ? "" : last(found)
end
