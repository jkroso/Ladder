# Tests for general FS.File view and syntax highlighting extension hooks.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/file_view_hooks_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../code/highlight" => Highlight
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px SemanticUI describe
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window
@use "./drive" drive

const DefaultDemoFile = FS.File{:demoext_default}
const DemoFile = FS.File{:demoext}

@testset "file view hooks default behavior" begin
  dir = mktempdir()
  try
    path = joinpath(dir, "sample.demoext_default")
    write(path, "room living\n")
    o = FS.File(path)
    @test o isa DefaultDemoFile
    @test K.file_object(path) isa DefaultDemoFile
    @test K.file_object(dir) === nothing
    @test K.file_object(joinpath(dir, "missing.demoext_default")) === nothing
    @test K.has_file_view(o) == false
    @test K.file_view_label(o) == ""
    crumb = K.Breadcrumb()
    @test K.file_preview(crumb, o, _ -> nothing) === nothing
    @test K.look(path).view == :text
    @test K.file_views(K.Buffer(path=path, view=:text)) == K.FILE_VIEWS[1:3]
  finally
    rm(dir, recursive=true, force=true)
  end
end

@testset "custom FS.File view, label, preview, and level round-trip hooks" begin
  events = Symbol[]
  disk_on_reload = Ref("")

  K.has_file_view(::DemoFile) = true
  K.file_view_label(::DemoFile) = "the demo view"
  K.file_preview(l, ::DemoFile, note) = (note("demo preview"); K.label("ok", 12px))
  K.leave_file_view!(e, o::DemoFile) = begin
    push!(events, :leave)
    # Simulate flushing unsaved visual edits before stepping down to :text
    write(string(o.path), read(string(o.path), String) * "wall north\n")
    nothing
  end
  K.reload_file_view!(e, o::DemoFile) = begin
    push!(events, :reload)
    disk_on_reload[] = read(string(o.path), String)
    nothing
  end

  dir = mktempdir()
  try
    path = joinpath(dir, "plan.demoext")
    write(path, "room living\n")

    # look(path) opens at :file and exposes all 4 FILE_VIEWS levels; tree=false opens :text
    b = K.look(path)
    @test b.view == :file
    @test K.file_views(b) == K.FILE_VIEWS
    @test K.look(path; tree=false).view == :text

    # A binary file with has_file_view has its bits and its bytes under the view, and no text
    binpath = joinpath(dir, "binary.demoext")
    write(binpath, UInt8[0x00, 0x01, 0x02, 0xff, 0xfe, 0x00])
    @test K.file_views(K.Buffer(path=binpath, view=:file)) == (:bits, :hex, :file)

    # The highest of the levels uses file_view_label
    e = K.build_editor(path)
    @test e.buf.view == :file
    doc = K.node!(K.Document, e, :document)
    @test K.levels(doc) == (K.FILE_LEVELS..., "the demo view")
    @test K.levels(doc)[end] == "the demo view"

    # peek returns custom preview node and invokes note callback
    notes = String[]
    crumb = K.Breadcrumb()
    node = K.peek(crumb, path, ".demoext", w -> push!(notes, w))
    @test node isa K.Text
    @test node.content == "ok"
    @test notes == ["demo preview"]

    # Calling file_level!(e, :file) while already at :file does not trigger leave/reload
    K.file_level!(e, :file)
    @test isempty(events)

    # Step down :file -> :text calls leave_file_view! and opens editable text
    K.file_level!(e, :text)
    @test events == [:leave]
    @test e.buf.view == :text
    @test !K.readonly(e.buf)
    @test K.text_source(e.buf)
    @test e.buf.lines == ["room living", "wall north", ""]

    # Edit text buffer and step back up :text -> :file: saves edits & calls reload_file_view!
    e.buf.lines[end] = "wall south"
    e.buf.version += 1
    K.file_level!(e, :file)
    @test events == [:leave, :reload]
    @test e.buf.view == :file
    @test occursin("wall south", read(path, String))
    @test occursin("wall south", disk_on_reload[])
  finally
    rm(dir, recursive=true, force=true)
  end
end

@testset "the steps that ⌘Z takes go between a file's view and its text" begin
  StepFile = FS.File{:demosteps}
  kept = Ref{Any}(nothing)
  K.has_file_view(::StepFile) = true
  K.file_view_history(e, ::StepFile) = kept[]
  K.file_view_history!(e, ::StepFile, text, undo, redo) = (kept[] = (text, undo, redo); nothing)
  dir = mktempdir()
  try
    path = joinpath(dir, "plan.demosteps")
    write(path, "room living\nwall east\n")
    e = K.build_editor(path)
    @test e.buf.view == :file
    # A view that keeps no steps gives the text none
    K.file_level!(e, :text)
    @test isempty(e.buf.undo) && isempty(e.buf.redo)
    K.file_level!(e, :file)
    @test kept[] === nothing

    # The view's steps are the text's: ⌘Z puts the caret where a step's text differs from the text after it
    kept[] = ("room living\nwall east\n", ["room\n", "room living\nwall north\n"], ["room dining\nwall east\n"])
    K.file_level!(e, :text)
    b = e.buf
    @test length(b.undo) == 2 && length(b.redo) == 1
    K.undo!(b)
    @test b.lines == ["room living", "wall north", ""] && b.caret == (2, 5) && b.saved != b.version
    K.undo!(b)
    @test b.lines == ["room", ""] && b.caret == (1, 4)
    K.redo!(b); K.redo!(b); K.redo!(b)
    @test b.lines == ["room dining", "wall east", ""] && b.caret == (1, 5) && isempty(b.redo)

    # The text's steps are the view's, with the text that the page has
    K.edit!(b, (1, 5), (1, 11), "kitchen")
    K.undo!(b)
    K.file_level!(e, :file)
    @test kept[] == ("room dining\nwall east\n", ["room\n", "room living\nwall north\n", "room living\nwall east\n"], ["room kitchen\nwall east\n"])
    @test read(path, String) == "room dining\nwall east\n"

    # A change that the view didn't make is one more step, and there's none to make again
    write(path, "room hall\n")
    K.file_level!(e, :text)
    b = e.buf
    @test length(b.undo) == 4 && isempty(b.redo) && b.undo[end][1] == ["room dining", "wall east", ""]
  finally
    rm(dir, recursive=true, force=true)
  end
end

@def mutable struct DemoEmbed <: SemanticUI
  path::String = ""
  scale::String = ""
end
describe(d::DemoEmbed) = K.Box(K.label("the plan of $(basename(d.path))", 12px))

@testset "a file shows itself in a view block, and gives the page its names" begin
  K.file_embed(v, o::DemoFile) = DemoEmbed(path=string(o.path), scale=something(K.view_option(v, "scale"), ""))
  K.embed_names(d::DemoEmbed, stem) = [(stem, "(rooms = 2, walls = 8)"), ("$stem rooms", "2")]
  K.embed_names_version(d::DemoEmbed) = UInt(7)
  K.embed_tables(d::DemoEmbed) = [("rooms", [["Room", "Area"], ["living", "20"], ["kitchen", "12"]])]
  K.embed_html(d::DemoEmbed) = "<figure>a plan at $(d.scale)</figure>"
  dir = mktempdir()
  try
    write(joinpath(dir, "house-plan.demoext"), "room living\nroom kitchen\n")
    page = joinpath(dir, "page.md")
    write(page, "# Plans\n\n```view\nhouse-plan.demoext\nscale: 1:100\n```\n\nThe end.\n")
    e = K.build_editor(page)
    w = Window(e, size=(800px, 600px))
    (; frames) = drive(w, frames=3, latest=true)
    frames()
    v = e.nodes[(:block, "view", page, 1)]
    d = K.embedded(v)
    @test d isa DemoEmbed && d.path == joinpath(dir, "house-plan.demoext") && d.parent === v
    # The block keeps it while it names the file
    frames()
    @test K.embedded(v) === d
    # Its names are the page's, after the name of its file
    vals, _ = K.page_values(e)
    @test vals["house_plan_rooms"] == 2 && vals["house_plan"].rooms == 2
    # The lines under the file's name are the extension's
    @test K.view_option(v, "scale") == "1:100" && K.view_option(v, "spec") === nothing && d.scale == "1:100"
    # Its tables are the page's, after the heading over the block
    out = []
    K.block_tables!(K.ViewBlock, e, 3, 6, "Plans", out)
    @test length(out) == 1 && out[1].under == "Plans rooms" && out[1].rows[2] == ["living", "20"]
    @test K.view_block_at(e, 3) === v && K.view_block_at(e, 1) === nothing
    # In the page's HTML it's what the extension writes
    @test K.block_html(e, v) == "<figure>a plan at 1:100</figure>"
    # Nothing of it fills the window, until its kind says what does: a part with a height that the window sets
    f = K.fills(e)[objectid(v)]
    @test f.what == (:go, joinpath(dir, "house-plan.demoext")) && f.also === nothing
    K.embed_fills(d::DemoEmbed) = (:node, d)
    frames()
    @test K.fills(e)[objectid(v)].also == (:node, d)
    Base.delete_method(which(K.embed_fills, Tuple{DemoEmbed}))
    # A change to its lines makes it again
    K.edit!(e.buf, (5, 7), (5, 12), "1:50")
    e.buf.caret = e.buf.anchor = (8, 0)
    frames(); frames()
    @test K.embedded(v) !== d && K.embedded(v).scale == "1:50"
    close(w)

    # A file that isn't there: the block says so, and shows the file once it's there
    late = joinpath(dir, "late.md")
    write(late, "# Late\n\n```view\nnot-yet.demoext\n```\n")
    e = K.build_editor(late)
    w = Window(e, size=(800px, 600px))
    (; frames) = drive(w, frames=3, latest=true)
    frames()
    v = e.nodes[(:block, "view", late, 1)]
    @test K.embedded(v) === nothing && K.unmade_object(joinpath(dir, "not-yet.demoext")) === nothing
    write(joinpath(dir, "not-yet.demoext"), "room hall\n")
    K.touch!(e)
    frames()
    @test K.embedded(v) isa DemoEmbed
    close(w)
    # A kind that says so shows itself while its file isn't there yet, as when the block's lines say how to make it
    K.embeds_unmade(::DemoFile) = true
    made = joinpath(dir, "made.md")
    write(made, "# Made\n\n```view\nto-make.demoext\nscale: 1:20\n```\n")
    e = K.build_editor(made)
    w = Window(e, size=(800px, 600px))
    (; frames) = drive(w, frames=3, latest=true)
    frames()
    v = e.nodes[(:block, "view", made, 1)]
    d = K.embedded(v)
    @test d isa DemoEmbed && d.path == joinpath(dir, "to-make.demoext") && d.scale == "1:20" && !isfile(d.path)
    @test K.unmade_object(joinpath(dir, "no-kind")) === nothing && K.unmade_object(page) === nothing
    # It's the same node when the file has come
    write(d.path, "room hall\n")
    K.touch!(e)
    frames()
    @test K.embedded(v) === d
    close(w)
  finally
    rm(dir, recursive=true, force=true)
  end
end

@testset "a file of bytes with a view: its bits and bytes, and the bytes that the view has selected" begin
  BinFile = FS.File{:demobin}
  picked = Ref{Any}(nothing)
  told = Int[]
  K.has_file_view(::BinFile) = true
  K.file_view_label(::BinFile) = "the packets"
  K.page_view(e, ::BinFile) = K.Box(K.Text("packets", size=14px))
  K.file_view_bytes(e, ::BinFile) = picked[]
  K.file_view_at!(e, ::BinFile, at::Int) = push!(told, at)
  dir = mktempdir()
  try
    path = joinpath(dir, "capture.demobin")
    write(path, UInt8.(0:99))
    e = K.build_editor(path)
    @test e.buf.view == :file && K.file_views(e.buf) == (:bits, :hex, :file)
    doc = K.node!(K.Document, e, :document)
    # Its bytes are one level, which shows in hexadecimal or as bits
    @test K.levels(doc) == ("the file's bytes", "the packets") && K.ways(doc, 1) == K.BYTE_WAYS && K.ways(doc, 2) == ()
    @test K.level(doc) == 2 && K.other_level(doc) == 1

    # Bytes 20 to 25 selected in the view are selected in the hexadecimal: line 2, bytes 4 to 9 of it
    picked[] = 20:25
    K.file_level!(e, :hex)
    b = e.buf
    @test b.view == :hex
    @test b.lines[2][b.anchor[2]+1:b.anchor[2]+2] == "14" && b.anchor[1] == 2
    @test b.lines[2][b.caret[2]-1:b.caret[2]] == "19" && b.caret[1] == 2
    @test K.byte_at(b, b.anchor) == 20 && K.byte_at(b, (2, b.caret[2] - 1)) == 25
    # Byte 9 is after the second space in the middle of its line
    @test K.byte_at(b, K.byte_place(b, 9)) == 9 && b.lines[1][K.byte_place(b, 9)[2]+1:K.byte_place(b, 9)[2]+2] == "09"

    # Back up, the view hears which byte the caret was on
    b.caret = b.anchor = K.byte_place(b, 42)
    K.file_level!(e, :file)
    @test told == [42]

    # And in the bits
    picked[] = 13:13
    K.file_level!(e, :bits)
    b = e.buf
    @test b.view == :bits && b.lines[b.anchor[1]][b.anchor[2]+1:b.anchor[2]+8] == string(13, base=2, pad=8)
    @test K.byte_at(b, b.anchor) == 13
  finally
    rm(dir, recursive=true, force=true)
  end
end

@testset "register_language! highlights custom languages and invalidates STATEFUL" begin
  lang = K.Language("room wall", "true", comment="#")
  registered = ("demoext", "demolang", "singleext", "symext", "dotext")
  try
    # Seed mixed-case STATEFUL cache entries to verify register_language! invalidates them
    Highlight.STATEFUL["demoext"] = true
    Highlight.STATEFUL["DemoExt"] = true

    @test K.register_language!(("demoext", "demolang"), lang) === lang
    @test !haskey(Highlight.STATEFUL, "demoext")
    @test !haskey(Highlight.STATEFUL, "DemoExt")

    # Single string, symbol, and leading-dot forms all work
    @test K.register_language!("singleext", lang) === lang
    @test K.register_language!(:symext, lang) === lang
    @test K.register_language!(".DotExt", lang) === lang

    parts(line, name) = [t.text => t.kind for t in K.tokens(line, name) if !(t.kind == :plain && all(isspace, t.text))]
    @test parts("room a # hi", "demoext") == ["room" => :keyword, " a " => :plain, "# hi" => :comment]
    @test parts("wall true # ok", "demolang") == ["wall" => :keyword, "true" => :number, "# ok" => :comment]
    @test parts("room # one", "singleext") == ["room" => :keyword, "# one" => :comment]
    @test parts("wall # two", "symext") == ["wall" => :keyword, "# two" => :comment]
    @test parts("room true", "dotext") == ["room" => :keyword, "true" => :number]
  finally
    for name in registered
      delete!(Highlight.LANGUAGES, name)
      filter!(p -> lowercase(p.first) != name, Highlight.STATEFUL)
    end
  end
end

@testset "ArchLang.lad is registered in KNOWN_EXTENSIONS" begin
  idx = findfirst(c -> c.name == "ArchLang.lad", K.KNOWN_EXTENSIONS)
  @test idx !== nothing
  c = K.KNOWN_EXTENSIONS[idx]
  @test c.spec == "github.com/jkroso/ArchLang.lad"
  @test c.about == "floor plans as code"
end

@testset "page_tables normalizes extension block_tables! NamedTuples and supports filter blocks" begin
  struct DemoTableBlock end
  K.BLOCKS["demotbl"] = DemoTableBlock
  @eval K begin
    block_tables!(::Type{$DemoTableBlock}, e, i::Int, t::Int, under::AbstractString, out) = begin
      # Reordered 4-field NamedTuple omitting headed/ranged (e.g. GCode.lad)
      push!(out, (under=isempty(under) ? "layers" : "$under layers",
                  rows=[["Layer", "Z"], ["1", "0.2"], ["2", "0.4"]], first=i, last=t))
      # SubString under + explicit headed/ranged
      push!(out, (rows=[["a", "1"]], under=SubString("Part notes", 1:10), headed=false, ranged=true))
      nothing
    end
  end
  dir = mktempdir()
  try
    page = joinpath(dir, "part.md")
    write(page, """
# Part

```demotbl
G0 X0 Y0
```

```filter
from: Part layers
```
""")
    e = K.build_editor(page)
    ts = K.page_tables(e)
    @test length(ts) == 3
    @test ts[1] == (first=3, last=5, under="Part layers", rows=[["Layer", "Z"], ["1", "0.2"], ["2", "0.4"]], headed=true, ranged=false)
    @test ts[2] == (first=3, last=5, under="Part notes", rows=[["a", "1"]], headed=false, ranged=true)
    @test ts[3].under == "Part" && ts[3].rows == [["Layer", "Z"], ["1", "0.2"], ["2", "0.4"]]
  finally
    delete!(K.BLOCKS, "demotbl")
    rm(dir, recursive=true, force=true)
  end
end

@testset "PAGE_NAMES hooks run across world ages via invokelatest" begin
  run_with_new_hook(ed) = begin
    fn = @eval (m, e) -> Core.eval(m, :(const demo_world_age_hook = 42))
    K.PAGE_NAMES[:demo_world_age_hook] = fn
    K.sandbox(ed)
  end
  dir = mktempdir()
  try
    page = joinpath(dir, "hook.md")
    write(page, "# Test\n")
    e = K.build_editor(page)
    m = run_with_new_hook(e)
    @test Base.invokelatest(getglobal, m, :demo_world_age_hook) == 42
  finally
    delete!(K.PAGE_NAMES, :demo_world_age_hook)
    rm(dir, recursive=true, force=true)
  end
end

@testset "extension block protocol works across world ages (reread!, prepare_block!, layout!, outline, names)" begin
  # Reproduce the exact crash from crash.log: an extension defines a new block view type and
  # registers `BLOCKS[lang] = T` + `reread!(::T, lines)` in a newer world age while the caller
  # (e.g. a running frame) is still in an older world age.
  run_in_older_world(ed) = begin
    T = @eval K begin
      @def mutable struct WorldAgeDemoBlock <: SemanticUI
        n::Int = 1
        first::Int = 0
        last::Int = 0
        lines::Vector{String} = String[]
        parts::Dict{Any,Any} = Dict{Any,Any}()
        prepared::Bool = false
      end
      describe(v::WorldAgeDemoBlock) = Box(label(isempty(v.lines) ? "empty" : v.lines[1], 12px))
      block_name(::Type{WorldAgeDemoBlock}) = "World Age Demo"
      block_icon(::Type{WorldAgeDemoBlock}) = "bounding-box"
      block_outline(::Type{WorldAgeDemoBlock}, lines::Vector{String}, i::Int, close::Int) =
        Entry(i, 7, "Demo Outline", "bounding-box", min(close + 1, length(lines)))
      block_names(::Type{WorldAgeDemoBlock}, e, lines, n::Int) = [("demo_val", "123")]
      block_names_version(::Type{WorldAgeDemoBlock}, e, n::Int) = UInt(1)
      prepare_block!(e, v::WorldAgeDemoBlock) = (v.prepared = true; v)
      reread!(v::WorldAgeDemoBlock, lines) = (v.lines = copy(lines); v)
      BLOCKS["wademo"] = WorldAgeDemoBlock
      WorldAgeDemoBlock
    end
    # Still inside `run_in_older_world`: TLS world age is older than `T`'s methods!
    K.layout!(ed)
    out = K.outline(ed.buf)
    names_got = K.block_names("wademo", ["hello"])
    v = ed.nodes[(:block, "wademo", ed.buf.path, 1)]
    (T, v, out, names_got)
  end
  dir = mktempdir()
  try
    page = joinpath(dir, "wademo.md")
    write(page, "# Study\n\n```wademo\nhello world\n```\n")
    e = K.build_editor(page)
    T, v, out, names_got = run_in_older_world(e)
    @test v isa T
    @test v.lines == ["hello world"]
    @test v.prepared
    @test any(it -> it.title == "Demo Outline", out)
    @test K.block_name(T) == "World Age Demo"
  finally
    delete!(K.BLOCKS, "wademo")
    rm(dir, recursive=true, force=true)
  end
end

const PaperFile = FS.File{:demoext_paper}

@testset "a file view that prints" begin
  dir = mktempdir()
  try
    path = joinpath(dir, "sheet.demoext_paper")
    write(path, "room living\n")
    o = FS.File(path)
    @test !K.file_prints(o) && K.file_pdf(nothing, o, K.A4) === nothing
    K.has_file_view(::PaperFile) = true
    e = K.build_editor(path)
    # A view that has no way to print isn't offered Print
    @test e.buf.view == :file && !K.works_here(e, Val(:print))
    asked = Any[]
    K.file_prints(::PaperFile) = true
    K.file_pdf(e, ::PaperFile, room) = (push!(asked, room); K.pdf_of((canvas, n) -> nothing, "sheet", [room, reverse(room)]))
    @test K.works_here(e, Val(:print))
    shown = Any[]
    K.print_panel!(e::K.Editor, w, bytes, title; exact=false) = (push!(shown, (bytes, title, exact)); nothing)
    K.print!(e, nothing)
    @test asked == [K.print_room()] && length(shown) == 1 && shown[1][2] == "sheet"
    # The panel must not change the size of a drawing. What the printer can't print on is a small part of the paper.
    @test shown[1][3] && all(K.paper_size() .- 150 .< K.print_room() .<= K.paper_size() .- 28)
    # Each page has its own size
    pdf = String(copy(shown[1][1]))
    @test startswith(pdf, "%PDF-") && length(collect(eachmatch(r"/MediaBox", pdf))) == 2
    # The file's text isn't its view
    K.file_level!(e, :text)
    @test !K.works_here(e, Val(:print))
    K.print!(e, nothing)
    @test length(shown) == 1
  finally
    rm(dir, recursive=true, force=true)
  end
end
