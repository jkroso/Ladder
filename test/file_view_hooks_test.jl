# Tests for general FS.File view and syntax highlighting extension hooks.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/file_view_hooks_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../code/highlight" => Highlight
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px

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

    # Binary file with has_file_view does not advertise :text levels
    binpath = joinpath(dir, "binary.demoext")
    write(binpath, UInt8[0x00, 0x01, 0x02, 0xff, 0xfe, 0x00])
    @test K.file_views(K.Buffer(path=binpath, view=:file)) == ()

    # levels(doc)[4] uses file_view_label
    e = K.build_editor(path)
    @test e.buf.view == :file
    doc = K.node!(K.Document, e, :document)
    @test K.levels(doc) == (K.FILE_LEVELS..., "the demo view")
    @test K.levels(doc)[4] == "the demo view"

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
