# What a change to a PDF file must leave as it was, and what it must take out.
# These are files as other programs make them, read and written by PDFium's
# engine, so a Mac skips this unless LADDER_PDF=pdfium and it has the library.
@use Test: @test, @testset, @test_throws
@use "../pdf/document" => PDFDoc
@use "../pdf/bridge" => Bridge
@use "../pdf/engine" => Engine
@use "../pdf/pdfium" => P
@use "../pdf/objects" => O
@use "../pdf/objects" look follow number
@use Zlib_jll

P.used() && P.available() || (println("skipped: PDFium doesn't read the PDF files here"); exit(0))

const dir = mktempdir()

"A PDF file with the objects `objs`, where number 1 is its catalogue. It gives the file's path."
pdf(name, objs...) = begin
  io, places, most = IOBuffer(), Dict{Int,Int}(), maximum(first, objs)
  print(io, "%PDF-1.7\n")
  for (n, words) in objs
    places[n] = position(io)
    print(io, n, " 0 obj\n", words, "\nendobj\n")
  end
  table = position(io)
  print(io, "xref\n0 ", most + 1, "\n0000000000 65535 f \n")
  foreach(n -> print(io, haskey(places, n) ? lpad(places[n], 10, '0') * " 00000 n \n" : "0000000000 00000 f \n"), 1:most)
  print(io, "trailer\n<</Size ", most + 1, "/Root 1 0 R>>\nstartxref\n", table, "\n%%EOF\n")
  path = joinpath(dir, name)
  write(path, take!(io))
  path
end
stream(s, more="") = "<<$more/Length $(ncodeunits(s))>>\nstream\n$s\nendstream"
says(x, y, s, size=12) = "BT /F1 $size Tf $x $y Td ($s) Tj ET\n"
const font = 5 => "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>"
page(contents, more=""; box="0 0 612 792") = "<</Type/Page/Parent 2 0 R/MediaBox[$box]/Resources<</Font<</F1 5 0 R>>>>/Contents $contents 0 R$more>>"
plain(name, words) = pdf(name, 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R]/Count 1>>", 3 => page(6), font, 6 => stream(says(72, 700, words)))

"The objects of the file at `path`, for a look at what's in it"
inside(path; password="") = (bytes = read(path); d = P.load(bytes, password); file = Engine.objects(d); P.close!(d); file)
"What a stream holds, unpacked"
unpacked(s::O.Stream) = begin
  haskey(s.about, "Filter") || return Vector{UInt8}(s.bytes)
  out, n, small = Vector{UInt8}(undef, 1_000_000), Ref(Culong(1_000_000)), Vector{UInt8}(s.bytes)
  @test ccall((:uncompress, Zlib_jll.libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong), out, n, small, length(small)) == 0
  resize!(out, n[])
end
box(page, x, y, w, h) = PDFDoc.Redaction(id="r", page=page, rect=PDFDoc.Rect(x, y, w, h), color="#ff0000", label="")
out(name) = joinpath(dir, "out-" * name)

@testset "a redaction takes out all that says the words" begin
  path = pdf("leak.pdf",
    1 => "<</Type/Catalog/Pages 2 0 R/AcroForm 20 0 R/Outlines 30 0 R/StructTreeRoot 40 0 R/MarkInfo<</Marked true>>>>",
    2 => "<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>",
    3 => page(6, "/StructParents 0/Annots[10 0 R 11 0 R 12 0 R 13 0 R 15 0 R 21 0 R]"), 4 => page(7, "/Annots[24 0 R]"), font,
    6 => stream("/Span <</MCID 0>> BDC\n" * says(72, 700, "Patient name BODYSECRET") * "EMC\n" * says(72, 300, "Open words")),
    7 => stream(says(72, 700, "Second page")),
    # A note under the box, with the little window in the margin that Acrobat makes for it
    10 => "<</Type/Annot/Subtype/Text/Rect[200 695 220 715]/Contents(NOTESECRET)/Popup 11 0 R/NM(n1)/P 3 0 R>>",
    11 => "<</Type/Annot/Subtype/Popup/Rect[420 600 600 680]/Parent 10 0 R/P 3 0 R>>",
    # A mark under the box, and an answer to it that isn't
    12 => "<</Type/Annot/Subtype/Highlight/Rect[72 695 220 712]/QuadPoints[72 712 220 712 72 695 220 695]/C[1 1 0]/Contents(MARKSECRET)/NM(h1)/P 3 0 R>>",
    13 => "<</Type/Annot/Subtype/Text/Rect[500 500 520 520]/Contents(an answer)/IRT 12 0 R/NM(r1)/P 3 0 R>>",
    15 => "<</Type/Annot/Subtype/Square/Rect[72 290 200 320]/C[1 0 0]/NM(s1)/P 3 0 R>>",
    20 => "<</Fields[21 0 R 24 0 R]/CO[21 0 R]/DA(/Helv 12 Tf 0 g)/DR<</Font<</Helv 5 0 R>>>>>>",
    21 => "<</Type/Annot/Subtype/Widget/FT/Tx/T(ssn)/V(FIELDSECRET)/DA(/Helv 12 Tf 0 g)/Rect[240 690 400 715]/F 4/P 3 0 R>>",
    24 => "<</Type/Annot/Subtype/Widget/FT/Btn/Ff 65536/T(clear)/Rect[72 500 150 520]/F 4/P 4 0 R/A<</S/ResetForm/Fields[21 0 R]>>>>",
    30 => "<</Type/Outlines/First 31 0 R/Last 31 0 R/Count 1>>",
    31 => "<</Title(Part one)/Parent 30 0 R/Dest[3 0 R/Fit]/SE 42 0 R>>",
    40 => "<</Type/StructTreeRoot/K 41 0 R/ParentTree<</Nums[0[42 0 R]]>>>>",
    41 => "<</Type/StructElem/S/Document/P 40 0 R/K[42 0 R]>>",
    42 => "<</Type/StructElem/S/Span/P 41 0 R/Pg 3 0 R/K 0/ActualText(TREESECRET)>>")
  Bridge.redact_fallback(path, out("leak.pdf"), [box(1, 60, 680, 400, 50)])
  made = read(out("leak.pdf"), String)
  for words in ("BODYSECRET", "NOTESECRET", "MARKSECRET", "FIELDSECRET", "TREESECRET")
    @test !occursin(words, made)
  end
  d = Bridge.inspect(out("leak.pdf"))
  @test sort([a.text for a in d.annotations]) == ["", "an answer"]
  @test [f.name for f in d.fields] == ["clear"] && d.outline[1].title == "Part one"
  @test strip(d.page_texts[2]) == "Second page"
end

@testset "a redaction covers what it was drawn over, on paper of any size" begin
  # Sizes that aren't whole points, as A4 is
  sizes = ("595.32 841.92", "595.9 842.9", "612 792", "841.89 595.28")
  kids = join(("$(100i) 0 R" for i in eachindex(sizes)), ' ')
  path = pdf("sizes.pdf", 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[$kids]/Count $(length(sizes))>>", font,
    6 => stream("0 g 500 40 40 10 re f\n"), (100i => page(6; box="0 0 $s") for (i, s) in enumerate(sizes))...)
  for n in eachindex(sizes)
    pw, ph = P.size(path, n)
    pixels, w, h = P.draw(path, n, 4000)
    k = w / pw
    dark(x, y) = (pixels[(y-1)*w+x] & 0xff) < 128
    rows = [y for y in round(Int, h - 70k):h if dark(round(Int, 520k), y)]
    across = [x for x in round(Int, 480k):w if dark(x, round(Int, h - 45k))]
    @test abs((first(across) - 1) / k - 500) < 0.3 && abs(last(across) / k - 540) < 0.3
    @test abs(ph - last(rows) / k - 40) < 0.3 && abs(ph - (first(rows) - 1) / k - 50) < 0.3
  end
  Bridge.redact_fallback(path, out("sizes.pdf"), [box(n, 500, 40, 40, 10) for n in eachindex(sizes)])
  for n in eachindex(sizes)
    pixels, _, _ = P.draw(out("sizes.pdf"), n, 1200)
    @test !any(c -> c & 0x00ffffff == 0, pixels)      # all of the black bar is red now
  end
end

@testset "a save keeps the form's values that Ladder can't show whole" begin
  path = pdf("form.pdf", 1 => "<</Type/Catalog/Pages 2 0 R/AcroForm 20 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R]/Count 1>>",
    3 => page(6, "/Annots[21 0 R 23 0 R 25 0 R 27 0 R 28 0 R]"), font, 6 => stream(says(72, 700, "A form")),
    20 => "<</Fields[21 0 R 23 0 R 25 0 R 27 0 R 29 0 R]/NeedAppearances true/DA(/Helv 12 Tf 0 g)/DR<</Font<</Helv 5 0 R>>>>>>",
    21 => "<</Type/Annot/Subtype/Widget/FT/Ch/Ff 2097152/T(langs)/Opt[(English)(French)(German)(Dutch)]/V[(French)(Dutch)]/I[1 3]/Rect[72 600 200 660]/P 3 0 R>>",
    23 => "<</Type/Annot/Subtype/Widget/FT/Tx/Ff 4096/T(story)/V 24 0 R/Rect[72 500 300 560]/P 3 0 R>>", 24 => stream("A long story kept as a stream"),
    25 => "<</Type/Annot/Subtype/Widget/FT/Tx/T(name)/V(Jane Filled)/Rect[72 440 300 460]/P 3 0 R/AP<</N 26 0 R>>>>",
    26 => stream("/Tx BMC EMC", "/Type/XObject/Subtype/Form/BBox[0 0 228 20]"),
    # One field that shows in two places
    27 => "<</FT/Tx/T(city)/V(Perth)/Kids[28 0 R 32 0 R]>>",
    28 => "<</Type/Annot/Subtype/Widget/Parent 27 0 R/Rect[72 400 200 420]/P 3 0 R>>",
    32 => "<</Type/Annot/Subtype/Widget/Parent 27 0 R/Rect[300 400 430 420]/P 3 0 R>>",
    29 => "<</FT/Tx/T(hidden_total)/V(kept without a box)>>")
  fields(file) = Dict(O.words(look(file, f, "T")) => follow(file, f) for f in look(file, O.root(file), "AcroForm", "Fields"))
  drawn(file, w) = (n = look(file, w, "AP", "N"); n isa O.Stream ? String(copy(unpacked(n))) : "")
  d = Bridge.inspect(path)
  Bridge.save_pdf(path, out("form.pdf"), d)
  file = inside(out("form.pdf"))
  f = fields(file)
  @test O.words.(look(file, f["langs"], "V")) == ["French", "Dutch"] && look(file, f["langs"], "I") == [1, 3]
  @test String(copy(look(file, f["story"], "V").bytes)) != "" && look(file, f["story"], "V") isa O.Stream
  @test O.words(look(file, f["hidden_total"], "V")) == "kept without a box"
  # The form left it to the reader to draw the fields, and now they're drawn
  @test look(file, O.root(file), "AcroForm", "NeedAppearances") === nothing
  @test occursin(bytes2hex(b"Jane Filled"), drawn(file, f["name"]))
  # A value that the person changes shows in each place that has the field
  for g in d.fields; g.name == "city" && (g.value = "Hobart"); end
  Bridge.save_pdf(path, out("form2.pdf"), d)
  file = inside(out("form2.pdf"))
  f = fields(file)
  @test O.words(look(file, f["city"], "V")) == "Hobart" && O.words.(look(file, f["langs"], "V")) == ["French", "Dutch"]
  @test occursin(bytes2hex(b"Hobart"), drawn(file, look(file, f["city"], "Kids")[1]))
end

@testset "a save leaves the marks of other programs as they are" begin
  path = pdf("stamp.pdf", 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R]/Count 1>>",
    3 => page(6, "/Annots[9 0 R 10 0 R 12 0 R 13 0 R]"), font, 6 => stream(says(72, 700, "A contract")),
    9 => "<</Type/Annot/Subtype/Stamp/Name/Draft/Rect[300 500 400 550]/F 4/P 3 0 R/AP<</N 14 0 R>>>>",
    # A signature as Acrobat and Preview make one, with no name of its own
    10 => "<</Type/Annot/Subtype/Stamp/Name/#23sig/Rect[100 100 300 200]/F 4/P 3 0 R/AP<</N 11 0 R>>/Mine(kept)>>",
    11 => stream("0 0 1 RG 4 w 10 10 m 60 90 120 10 190 90 c S", "/Type/XObject/Subtype/Form/BBox[0 0 200 100]"),
    12 => "<</Type/Annot/Subtype/Link/Rect[72 690 200 712]/A<</S/URI/URI(https://julialang.org)>>>>",
    13 => "<</Type/Annot/Subtype/Text/Rect[500 500 520 520]/Contents(About the signature)/IRT 10 0 R/NM(r1)/P 3 0 R>>",
    14 => stream("1 0 0 rg 0 0 100 50 re f", "/Type/XObject/Subtype/Form/BBox[0 0 100 50]"))
  at(file) = [follow(file, a) for a in Engine.notes(file, follow(file, Engine.page_list(file)[1]))]
  curve(file, d) = occursin("60 90 120 10 190 90 c", String(copy(unpacked(look(file, d, "AP", "N")))))
  d = Bridge.inspect(path)
  Bridge.save_pdf(path, out("stamp.pdf"), d)
  file = inside(out("stamp.pdf"))
  marks = at(file)
  @test [Engine.kind_of(file, m) for m in marks] == ["Stamp", "Stamp", "Link", "Text"]
  @test curve(file, marks[2]) && O.words(marks[2]["Mine"]) == "kept" && !haskey(marks[2], "LadderMeta")
  # The first stamp goes and the signature moves, in a window that read the file before the first save
  mine = d.annotations[2]
  deleteat!(d.annotations, 1)
  mine.rect = PDFDoc.Rect(150, 300, 100, 50)
  Bridge.save_pdf(out("stamp.pdf"), out("stamp2.pdf"), d)
  file = inside(out("stamp2.pdf"))
  marks = at(file)
  @test [Engine.kind_of(file, m) for m in marks] == ["Stamp", "Link", "Text"]
  @test curve(file, marks[1]) && marks[1]["Rect"] == [150, 300, 250, 350] && follow(file, marks[3]["IRT"]) === marks[1]
  # A colour can only change on a mark that Ladder draws, so this one is drawn again, and the answer to it goes on with it
  mine.color = "#00ff00"
  Bridge.save_pdf(out("stamp2.pdf"), out("stamp3.pdf"), d)
  file = inside(out("stamp3.pdf"))
  marks = at(file)
  @test haskey(marks[1], "LadderMeta") && follow(file, marks[3]["IRT"]) === marks[1]
  # A mark that the person takes off is gone from the file, though the answer to it stays
  deleteat!(d.annotations, 1)
  Bridge.save_pdf(path, out("stamp4.pdf"), d)
  file = inside(out("stamp4.pdf"))
  @test [Engine.kind_of(file, m) for m in at(file)] == ["Link", "Text"] && !occursin("(kept)", read(out("stamp4.pdf"), String))
end

@testset "a page that's listed twice is two pages" begin
  path = pdf("twice.pdf", 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R 3 0 R 4 0 R]/Count 3>>",
    3 => page(6), 4 => page(7), font, 6 => stream(says(72, 700, "Page AAA")), 7 => stream(says(72, 700, "Page BBB")))
  d = Bridge.inspect(path)
  @test P.pages(path) == 3 && strip.(d.page_texts) == ["Page AAA", "Page AAA", "Page BBB"]
  Bridge.save_pdf(path, out("twice.pdf"), d)
  @test P.pages(out("twice.pdf")) == 3
  Bridge.redact_fallback(path, out("twice2.pdf"), [box(2, 60, 690, 200, 30)])
  @test strip.(Bridge.inspect(out("twice2.pdf")).page_texts) == ["Page AAA", "", "Page BBB"]
  # A file that says it has more pages than there are is a file like any other
  path = pdf("more.pdf", 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R]/Count 7>>", 3 => page(6), font, 6 => stream(says(72, 700, "Page AAA")))
  Bridge.redact_fallback(path, out("more.pdf"), [box(1, 60, 690, 200, 30)])
  @test strip.(Bridge.inspect(out("more.pdf")).page_texts) == [""]
end

@testset "an outline, names and a form that go round and round end" begin
  path = pdf("round.pdf", 1 => "<</Type/Catalog/Pages 2 0 R/Outlines 30 0 R/Names<</Dests 33 0 R>>/AcroForm 20 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R 4 0 R 2 0 R]/Count 2>>",
    3 => page(6), 4 => page(6, "/Annots[22 0 R]"), font, 6 => stream(says(72, 700, "Round and round")),
    20 => "<</Fields[21 0 R 21 0 R]>>", 21 => "<</T(a)/Kids[21 0 R 21 0 R 23 0 R]>>", 23 => "<</T(c)/Kids[21 0 R 22 0 R 23 0 R]>>",
    22 => "<</Type/Annot/Subtype/Widget/FT/Tx/T(b)/V(here)/Parent 23 0 R/Rect[72 400 200 420]/P 4 0 R>>",
    30 => "<</Type/Outlines/First 31 0 R/Last 32 0 R/Count 2>>",
    31 => "<</Title(A)/Parent 30 0 R/Next 32 0 R/First 31 0 R/Last 32 0 R/Dest[3 0 R/Fit]>>",
    32 => "<</Title(B)/Parent 30 0 R/Prev 31 0 R/First 31 0 R/Last 32 0 R/Dest(nowhere)>>",
    33 => "<</Kids[33 0 R 33 0 R 34 0 R]>>", 34 => "<</Kids[33 0 R 34 0 R]>>")
  job = Threads.@spawn begin
    d = Bridge.inspect(path)
    found = [o.title for o in d.outline]
    deleteat!(d.pages, 1)
    Bridge.save_pdf(path, out("round.pdf"), d)
    found, P.pages(out("round.pdf")), [f.value for f in Bridge.inspect(out("round.pdf")).fields]
  end
  @test timedwait(() -> istaskdone(job), 60) == :ok
  @test fetch(job) == (["A", "B"], 1, ["here"])
end

@testset "small numbers keep what they say" begin
  @test number(1 / 2048) == "0.000488281" && number(0.000012345) == "0.000012345" && number(1e-14) == "0"
  @test number(0.25) == "0.25" && number(-0.05) == "-0.05" && number(595.276) == "595.276" && number(3) == "3" && number(0.0) == "0"
end

@testset "a locked file stays locked, and its pages still show" begin
  path = plain("lock.pdf", "Locked words")
  locked(path) = occursin("/Encrypt", String(read(path)))
  @test P.size(path, 1) == (612, 792)
  Bridge.save_pdf(path, path, Bridge.inspect(path); user_password="secret", owner_password="secret")
  # The window draws the pages without asking for the password again. A question about the file still needs it.
  @test P.size(path, 1) == (612, 792) && locked(path)
  @test Bridge.inspect(path).locked && Bridge.inspect(path; password="wrong").locked
  d = Bridge.inspect(path; password="secret")
  @test !d.locked && d.encrypted && strip(d.page_texts[1]) == "Locked words"
  Bridge.save_pdf(path, path, d; password="secret")
  @test locked(path) && Bridge.inspect(path).locked
  # So many files are joined to it that the library closes it on the way
  for k in 1:20
    other = deepcopy(Bridge.inspect(plain("join$k.pdf", "Joined $k")).pages[1])
    other.source_path, other.index = joinpath(dir, "join$k.pdf"), k + 1
    push!(d.pages, other)
  end
  Bridge.save_pdf(path, out("joined.pdf"), d; password="secret")
  @test locked(out("joined.pdf")) && length(Bridge.inspect(out("joined.pdf"); password="secret").pages) == 21
  Bridge.save_pdf(path, path, Bridge.inspect(path; password="secret"); password="secret", remove_password=true)
  @test !locked(path) && !Bridge.inspect(path).locked && P.size(path, 1) == (612, 792)
end

@testset "a file that isn't a PDF never asks for a password" begin
  path = joinpath(dir, "broken.pdf")
  write(path, "%PDF-1.4\nnot a PDF at all\n")
  for _ in 1:2
    err = try Bridge.inspect(path); "" catch e; sprint(showerror, e) end
    @test occursin("Could not load", err)
  end
end

@testset "a file can be written while another thread still reads it" begin
  path = pdf("busy.pdf", 1 => "<</Type/Catalog/Pages 2 0 R>>", 2 => "<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>", 3 => page(6), 4 => page(7), font,
    6 => stream(says(72, 700, "One")), 7 => stream(says(72, 700, "Two")))
  times = Ref(0)
  Engine.FIND_WORDS[] = (pixels, w, h) -> begin
    (times[] += 1) == 1 || return []
    wait(Threads.@spawn begin
      Bridge.save_pdf(path, path, Bridge.inspect(path))
      foreach(k -> P.draw(joinpath(dir, "join$k.pdf"), 1, 200), 1:20)
    end)
    []
  end
  try
    Bridge.ocr_pdf(path, out("busy.pdf"))
  finally
    Engine.FIND_WORDS[] = nothing
  end
  @test times[] == 2 && P.pages(out("busy.pdf")) == 2
  @test all(d -> d === nothing || d.users == 0, values(P.DOCS))
end
