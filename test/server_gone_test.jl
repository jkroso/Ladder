# Tests for a page in a shared folder whose computer goes away while the page
# shows, as when you leave the office. Windows then gives Julia an error for
# each look at the folder, and an error while a page is drawn ends Ladder: see
# `stat_of` in paths.jl. Run them with `julia -O0 --project=. test/server_gone_test.jl`.
# The folder is one of this computer. The tests change how Julia's own functions
# look at a file, so that they throw for that folder as Windows does, and they
# run on each system. The window isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const share = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")
const page = joinpath(share, "notes.md")
write(page, """
---
cover: cover.png
---

# Notes

Some words.

![A plan](plan.png)

Words with ![a mark](mark.png) in them.

![Rows](rows.csv)

```chart
from: rows.csv
```

See [other](other.md) and [[other]].

![[other]]

More words.
""")
write(joinpath(share, "other.md"), "# Other\n\nIts words.\n")
write(joinpath(share, "rows.csv"), "a,b\n1,2\n3,4\n")

# Each look at a file of the folder `GONE` throws, and its place is kept, for a failure to say
Core.eval(Base.Filesystem, quote
  const GONE, THROWN = Ref(""), Set{String}()
  look(path) = begin
    (isempty(GONE[]) || !startswith(String(path), GONE[])) && return nothing
    frames = filter(f -> occursin(r"[\\/]Ladder[\\/]", string(f.file)) && !occursin("macro", string(f.func)), stacktrace())
    push!(THROWN, join(("$(f.func) at $(basename(string(f.file))):$(f.line)" for f in Iterators.take(frames, 3)), " < "))
    throw(Base.IOError("stat($(repr(String(path)))): unknown error (UNKNOWN)", Base.UV_UNKNOWN))
  end
  stat(path::AbstractString) = (look(path); @stat_call jl_stat Cstring path)
  lstat(path::AbstractString) = (look(path); @stat_call jl_lstat Cstring path)
  ispath(path::String) = (look(path); ispath(stat(path)))
  readdir(dir::AbstractString; kwargs...) = (look(dir); _readdir(dir; return_objects=false, kwargs...)::Vector{String})
end)

const e = K.build_editor(page)
const w = Window(e, size=(1200px, 900px))
const (; frames) = drive(w, frames=3)

"Draw `n` frames while the folder is away, and give what ended them, or nothing"
away(f, n=6) = begin
  empty!(Base.Filesystem.THROWN)
  Base.Filesystem.GONE[] = share
  try
    f()
    foreach(_ -> (frames(1); sleep(0.2)), 1:n)
    nothing
  catch err
    sprint(showerror, err) * "\n" * join(Base.Filesystem.THROWN, "\n")
  finally
    Base.Filesystem.GONE[] = ""
  end
end

Base.invokelatest() do
  @testset "a page goes on when its folder's computer goes away" begin
    frames()
    was = length(e.buf.lines)
    @test away(() -> nothing) === nothing
    @test e.buf.path == page && length(e.buf.lines) == was && !K.dirty(e.buf)
  end

  @testset "words that you write while it's away stay, and go in the file when it's back" begin
    i = findfirst(==("Some words."), e.buf.lines)
    @test away(() -> (e.buf.caret = e.buf.anchor = (i, ncodeunits(e.buf.lines[i])); K.type!(e, " And more."))) === nothing
    @test e.buf.lines[i] == "Some words. And more." && K.dirty(e.buf)
    # A save then says why it can't, and the words stay
    @test away(() -> @test !K.save_or_say!(K.save_page!, e)) === nothing
    @test any(t -> t.title == "Ladder couldn't save your changes" && occursin("can't reach the folder", t.words), K.TOASTS)
    @test K.dirty(e.buf) && e.buf.lines[i] == "Some words. And more." && !occursin("And more", read(page, String))
    frames()
    @test K.dirty(e.buf)
    @test K.save_or_say!(K.save_page!, e)
    frames()
    @test !K.dirty(e.buf) && occursin("Some words. And more.", read(page, String))
  end

  @testset "the sidebar that lists the folder, and the page of the folder, go on too" begin
    K.go_folder!(e, share)
    e.panel = true
    frames()
    @test away(() -> nothing) === nothing
    frames()
    K.show_path!(e, share)
    frames()
    @test K.title(e.buf.path) == K.title(share) || e.buf.path == share
    @test away(() -> nothing) === nothing
    @test away(() -> K.open!(e, page)) === nothing   # a click on a page of the folder
    frames()
    # A toast says so, and no other app gets a file that isn't there
    @test away(() -> K.show_path!(e, joinpath(share, "other.md"))) === nothing
    @test e.buf.path == page && any(t -> t.title == "Couldn't open other.md" && occursin("that Ladder can reach", t.words), K.TOASTS)
    K.show_path!(e, joinpath(share, "gone.md"))
    @test e.buf.path == page && any(t -> t.title == "Couldn't open gone.md", K.TOASTS)
  end
end
close(w)
