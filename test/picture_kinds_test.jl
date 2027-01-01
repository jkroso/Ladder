# Tests of reading and writing pictures of every kind that a page shows and the
# picture editor saves: a photo that was taken sideways, a phone's HEIC photo and
# its colours, and TIFF and BMP files. Run them with
# `julia -O0 --project=. test/picture_kinds_test.jl`.

@use Test: @test, @testset, @test_throws
@use Base64: base64decode
@use Skia
@use "../files/pictures" => Pictures
@use "../image/io" => ImageIO
@use "../image/write" tiff_file bmp_file
@use "../image/tiff" tiff_pixels tiff_pages held=>way_held
@use "../image/holds_more" holds_more
@use "../image/view" => View
@use "../image/render" => Render
@use "../image/commands" => Cmds
@use "../pdf/render" => PDFRender
@use "../pdf/engine" => Engine
@use "../pdf/objects" => Objects

const dir = mktempdir()

# The left half is blue and the right half is red, and the camera was held so that the left is the top: 64 × 48 pixels that show as 48 × 64
const JPEG = base64decode(replace("""
/9j/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAA
ABAAAAQKADAAQAAAABAAAAMAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAMABAAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEB
AAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWV
pjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAAB
AgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaW
pzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYG
CAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQABP
/aAAwDAQACEQMRAD8A/HOiiiv9/D8rCiiigD68ooor/lXP+lAKKKKAP//Q/HOiiiv9/D8rCiiigD68ooor/lXP+lAKKKKAP//R/HOiiiv9/D8rCiiigD68ooor/lXP+lAKKKKAP//Z
""", "\n" => ""))
const HEIC = base64decode(replace("""
AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAABw21ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBpY3QAAAAAAAAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybC
AAAAABAAAADnBpdG0AAAAAAAEAAAA4aWluZgAAAAAAAgAAABVpbmZlAgAAAAABAABodmMxAAAAABVpbmZlAgAAAQACAABFeGlmAAAAABppcmVmAAAAAAAAAA5jZHNjAAIAAQABAAAA5mlwcnAAAADF
aXBjbwAAABNjb2xybmNseAACAAIABoAAAAAMY2xsaQDLAEAAAAAUaXNwZQAAAAAAAABAAAAAMAAAAAlpcm90AwAAABBwaXhpAAAAAAMICAgAAABxaHZjQwEDcAAAALAAAAAAAB7wAPz9+PgAAAsDoA
ABABdAAQwB//8DcAAAAwCwAAADAAADAB5wJKEAAQAjQgEBA3AAAAMAsAAAAwAAAwAeoBQgQcGMTiHuRZVNwICBgCCiAAEACUQBwGFyyERTZAAAABlpcG1hAAAAAAAAAAEAAQaBAgMFhoQAAAAsaWxv
YwAAAABEAAACAAEAAAABAAACGwAAADwAAgAAAAEAAAH3AAAAJAAAAAFtZGF0AAAAAAAAAHAAAAAGRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAAAAAA4KAGvo1NGgXz//tnr6/847//t97
1X/6jn//5uu5/7jRMhWPnQ1Y8J5b/p4/BQL/RCfRDj/PqRZ8A=
""", "\n" => ""))

"The colour of a pixel of `pixels`, as red, green and blue. They're in the order that a window draws them: blue first."
seen((pixels, w), x, y) = Int.(pixels[4*(y*w+x).+(3:-1:1)])
near(a, b) = all(abs.(a .- b) .< 12)
const BLUE, RED = (0, 0, 254), (254, 0, 0)

@testset "a photo that was taken sideways shows the right way up" begin
  for (name, bytes) in ("held.jpg" => JPEG, "held.heic" => HEIC)
    path = joinpath(dir, name)
    write(path, bytes)
    # What draws a page in a window, where a picture comes from another thread, as big as it is or made smaller, and what reads it off a Mac
    for made in (Pictures.decode_imageio_bgra(path), Pictures.decode_imageio_bgra(path, 1600; is_mac=true), Pictures.decode_skia_bgra(path))
      @test made !== nothing && made[2:3] == (48, 64)
      @test near(seen(made, 24, 8), BLUE) && near(seen(made, 24, 56), RED)
    end
    small = Pictures.decode_imageio_bgra(path, 32; is_mac=true)
    @test small[2:3] == (24, 32) && small[4] == (48.0, 64.0) && near(seen(small, 12, 4), BLUE)
    # The picture editor shows it so too
    @test ImageIO.probe_image(path)[1:2] == (48, 64)
  end
  # A page leaves room for it before it's read
  @test Pictures.image_header_size(joinpath(dir, "held.jpg")) == (48, 64)
  @test way_held(UInt8[]) == 1 && way_held(b"Exif\0\0 and no more") == 1
end

"Pixels of every colour, and with `clear` some that are clear"
pixels(w, h; clear=false) = UInt8[c == 4 ? (clear && x > y ? 90 : 255) : (37x + 11y * c + 60c) % 256 for y in 0:h-1 for x in 0:w-1 for c in 1:4]

@testset "a picture goes into a TIFF and a BMP file, and comes back as it was" begin
  for (w, h) in ((1, 1), (5, 3), (130, 70), (64, 129)), clear in (false, true)
    was = pixels(w, h; clear)
    @test tiff_pixels(tiff_file(was, w, h)) == (was, w, h)
    image = ImageIO.decode_skia_bytes(bmp_file(was, w, h))
    @test image != C_NULL
    now, a, b = ImageIO.read_rgba_bytes(image)
    Skia.sk_image_unref(image)
    @test (a, b) == (w, h) && maximum(abs.(Int.(now) .- was)) <= (clear ? 2 : 0)   # a colour loses a little where the pixel is nearly clear
  end
  # macOS reads them too
  Sys.isapple() && for clear in (false, true), (name, bytes) in ("a.tiff" => tiff_file(pixels(130, 70; clear), 130, 70), "a.bmp" => bmp_file(pixels(130, 70; clear), 130, 70))
    path = joinpath(dir, name)
    write(path, bytes)
    made = Pictures.decode_imageio_bgra(path)
    @test made !== nothing && made[2:3] == (130, 70) && near(seen(made, 2, 60), pixels(130, 70)[4*(60*130+2).+(1:3)])
  end
end

@testset "the picture editor saves each kind of file, and never an empty one" begin
  blank = joinpath(dir, "blank.png")
  write(blank, read(joinpath(@__DIR__, "..", "app", "icon.png")))
  doc = Cmds.open_raster_document(blank, 1024, 1024)
  Cmds.crop!(doc, 100, 100, 300, 200)
  for kind in ImageIO.EXPORT_FORMATS
    out = joinpath(dir, "out.$kind")
    Render.export_art(doc.art, out; base_dir=dir)
    @test filesize(out) > 100 && ImageIO.probe_image(out) == (300, 200, kind)
  end
  @test ("heic" in ImageIO.EXPORT_FORMATS) == Sys.isapple()
  # What can't be written leaves the file as it was
  kept = joinpath(dir, "kept.xyz")
  write(kept, "a picture")
  @test_throws ErrorException Render.export_art(doc.art, kept; base_dir=dir)
  @test read(kept, String) == "a picture"
end

# A file of two TIFF pictures: the second one's numbers say where they are in the whole file, so its bytes don't move
two_pages(a, b) = begin
  list(x) = Int(reinterpret(UInt32, x[5:8])[1])
  count(x) = Int(reinterpret(UInt16, x[list(x)+1:list(x)+2])[1])
  # Both start with 8 bytes that say where the list of numbers is. The second goes after the first, with each place in it moved.
  by, out = length(a), copy(b)
  for k in 0:count(b)-1
    e = list(b) + 2 + 12k
    tag, kind, n = reinterpret(UInt16, b[e+1:e+2])[1], reinterpret(UInt16, b[e+3:e+4])[1], reinterpret(UInt32, b[e+5:e+8])[1]
    size = n * (kind == 3 ? 2 : 4)
    at = Int(reinterpret(UInt32, b[e+9:e+12])[1])
    size > 4 && (out[e+9:e+12] = reinterpret(UInt8, [UInt32(at + by)]))
    tag == 273 || continue   # where the strips are
    for i in 0:Int(n)-1
      p = size > 4 ? at + 4i : e + 8
      out[p+1:p+4] = reinterpret(UInt8, [reinterpret(UInt32, b[p+1:p+4])[1] + UInt32(by)])
    end
  end
  whole = [a; out]
  next = list(a) + 2 + 12 * count(a)
  whole[next+1:next+4] = reinterpret(UInt8, [UInt32(by + list(b))])
  whole
end

@testset "a file with more than one picture isn't written over with one" begin
  page(shade) = tiff_file(repeat(UInt8[shade, 200, 30, 255], 40 * 100), 40, 100)
  scan = joinpath(dir, "scan.tiff")
  write(scan, two_pages(page(10), page(90)))
  @test tiff_pages(page(10)) == 1 && tiff_pages(read(scan)) == 2
  gif(n) = [b"GIF89a"; [1, 0, 1, 0, 0x80, 0, 0]; [0, 0, 0, 255, 255, 255]; repeat([[0x21, 0xf9, 4, 0, 5, 0, 0, 0]; [0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0]; [2, 2, 0x44, 1, 0]], n); 0x3b]
  for (name, bytes, said) in (("one.gif", gif(1), ""), ("moves.gif", gif(3), "3 frames"), ("one.tiff", page(10), ""), ("cut.tiff", read(scan)[1:end-20], "2 pages"),
                              ("drawing.psd", b"8BPS", "layers"), ("photo.jpg", JPEG, ""), ("moves.webp", [b"RIFF1234WEBPVP8X"; [10, 0, 0, 0]; 0x02; zeros(UInt8, 9)], "frames"),
                              ("still.webp", [b"RIFF1234WEBPVP8X"; [10, 0, 0, 0]; 0x10; zeros(UInt8, 9)], ""))
    write(joinpath(dir, name), UInt8.(bytes))
    @test holds_more(joinpath(dir, name)) == said
  end
  before = read(scan)
  v = View.ImageView(path=scan)
  @test View.ensure_loaded!(v) !== nothing
  @test !View.save_flattened!(v) && v.export_open && v.export_format == "tiff" && endswith(v.export_path, "scan-export.tiff")
  @test occursin("2 pages", v.status_msg) && read(scan) == before
end

@testset "a broken TIFF file doesn't take all the memory" begin
  # It says that it's 30,000 pixels wide and tall, and holds nothing
  long(n) = collect(reinterpret(UInt8, [UInt32(n)]))
  entry(tag, n) = [collect(reinterpret(UInt8, [UInt16(tag), UInt16(4)])); long(1); long(n)]
  for tags in ([256 => 64, 257 => 64, 258 => 8, 259 => 8, 262 => 1, 322 => 30_000, 323 => 30_000, 324 => 8, 325 => 4],
               [256 => 20_000, 257 => 20_000, 258 => 8, 259 => 8, 262 => 1, 273 => 8, 277 => 1, 278 => 1, 279 => 4], [256 => 64, 257 => 64, 258 => 8, 262 => 1, 273 => 8, 278 => 0])
    bytes = [b"II*\0"; long(8); collect(reinterpret(UInt8, [UInt16(length(tags))])); reduce(vcat, entry(t...) for t in tags); long(0)]
    @test tiff_pixels(bytes) === nothing
    @test @allocated(tiff_pixels(bytes)) < 1_000_000
  end
end

@testset "a PDF file takes a picture of each kind, and a sideways photo stands upright in it" begin
  tiff = joinpath(dir, "in-pdf.tiff")
  write(tiff, tiff_file(repeat(UInt8[10, 200, 30, 255], 20 * 10), 20, 10))
  for (path, size) in (tiff => (20, 10), joinpath(dir, "held.jpg") => (48, 64), joinpath(dir, "held.heic") => (48, 64))
    image, ours = PDFRender._load_annotation_image!(nothing, path)
    @test image != C_NULL && ours
    @test (Skia.sk_image_get_width(image), Skia.sk_image_get_height(image)) == size
    Skia.sk_image_unref(image)
    file = Objects.File()
    found = Engine.picture_file!(file, path)
    @test found !== nothing && found[2:3] == size
  end
end

Sys.isapple() || @testset "an edited HEIC photo asks for a file of another kind" begin
  path = joinpath(dir, "phone.heic")
  write(path, HEIC)
  v = View.ImageView(path=path)
  @test View.ensure_loaded!(v) !== nothing && isempty(v.problem)
  @test !View.save_flattened!(v) && v.export_open && v.export_format == "jpg" && endswith(v.export_path, "phone-export.jpg")
  @test read(path) == HEIC
end
