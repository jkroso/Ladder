# Words in a picture, which Windows and the program tesseract on Linux find.
# The Mac has its own way, which pictures_folder_test.jl and
# image_view_test.jl test. Run it with
# `julia -O0 --project=. test/words_in_test.jl`. It skips where the computer
# can't find words.

@use Test: @test, @testset
@use "../system/words_in" => W
@use "../system/words_in" words_in can_read finder
@use "../image/io" decode_image_file read_rgba_bytes
@use "../image/vision" detect_text_boxes
@use "../files/picture_words" => PictureWords
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" save_png
@use Colors: @colorant_str
@use "github.com/jkroso/UI.jl"...

@testset "the pixels that it looks at" begin
  # Red and blue count the same, whichever comes first, and what's clear is white paper
  @test W.shades(UInt8[255, 0, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0, 0, 0, 0, 255], 2, 2) == [0x3f, 0x3f, 0xff, 0x00]
  @test W.shrunk(UInt8[0, 100, 9, 100, 200, 9, 9, 9, 9], 3, 3, 2) == ([0x64], 1, 1)
  big, w, h = W.doubled(UInt8[10, 10, 90, 90], 2, 2)
  @test (w, h) == (4, 4) && big[1] == 10 && big[end] == 90 && issorted(big[1:4:end])
  @test W.fitted(zeros(UInt8, 12), 4, 3, 100)[2:3] == (8, 6)
  @test W.fitted(zeros(UInt8, 12), 4, 3, 3)[2:3] == (2, 1)
end

"A picture of some lines of words at `path`, each as big as `size`, with the ink and the paper of a theme"
picture(path; size=14px, ink=colorant"#222", paper=colorant"#fff") = begin
  w = Window(Column(width(600px), height(220px), background(paper), padding(20px), child_gap=12px, (Text(t, family=Sys.iswindows() ? "Segoe UI" : "DejaVu Sans", size=size, color=ink) for t in ("Ladder found seven words", "Invoice total 482.50", "Thank you for your order"))...),
             size=(600px, 220px))
  save_png(path, w)
  close(w)
  path
end

const dir = mktempdir()

if Sys.isapple() || !can_read()
  println("Skipped: ", Sys.isapple() ? "the Mac finds words by itself" : "this computer can't find words in pictures")
  @test Sys.isapple() ? isempty(words_in(zeros(UInt32, 400), 20, 20)) : finder() === nothing
else
  @testset "each line of words, and where it is" begin
    for (name, look) in ("small" => (;), "dark" => (ink=colorant"#ddd", paper=colorant"#1e1e22"), "big" => (size=30px,))
      file = picture(joinpath(dir, name * ".png"); look...)
      image = decode_image_file(file)
      pixels, wide, tall = read_rgba_bytes(image)
      took = @elapsed found = finder()(pixels, wide, tall)
      println(name, ": ", round(took * 1000), " ms  ", [l.text for l in found])
      @test [lowercase(l.text) for l in found] == ["ladder found seven words", "invoice total 482.50", "thank you for your order"]
      k = wide / 600
      @test all(l -> 10k < l.x < 30k && 15k < l.y < 200k, found) && issorted([l.y for l in found])
      @test [w.text for w in found[1].words][3] == "seven" && found[1].words[1].x < found[1].words[4].x < found[1].x + found[1].w
      # The same pixels as 32-bit numbers, as a page of a PDF is drawn
      @test [l.text for l in words_in(collect(reinterpret(UInt32, pixels)), wide, tall)] == [l.text for l in found]
      # What the picture editor and the search of a folder of pictures get
      @test occursin("seven words", PictureWords.read_words(file))
      boxes = detect_text_boxes(file, 600, 220)
      @test length(boxes) == 3 && occursin("482", boxes[2].text) && boxes[1].x < 30 && boxes[1].w < 560
    end
  end

  @testset "a picture with no words, and one that can't be read" begin
    @test isempty(words_in(fill(0xffffffff, 300 * 200), 300, 200))
    @test isempty(words_in(UInt8[], 0, 0))
    write(joinpath(dir, "broken.png"), "no picture")
    @test PictureWords.read_words(joinpath(dir, "broken.png")) == "" && isempty(detect_text_boxes(joinpath(dir, "broken.png"), 10, 10))
  end
end
exit(0)
