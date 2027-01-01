# Tests for the spelling of Windows and Linux: which words a dictionary is
# asked about, which language's dictionary is asked, and the system's own
# dictionaries. Run them with `julia -O0 --project=. test/dictionary_test.jl`.
# They teach the dictionary a made-up word, and they take it out again.

@use Test: @test, @testset
@use "../system/spell_words" => Words
@use "../system/dictionary" => Dictionary

"The words of `text` at the columns `found`"
pick(text, found) = (cs = collect(text); [String(cs[lo+1:hi]) for (lo, hi) in found])
asked(text) = pick(text, Words.words(text))

@testset "the words that a dictionary is asked about are the ones that a Mac asks about" begin
  @test asked("A sentance.") == ["sentance"]
  @test asked("don't ‘helo’ it’s dogs' rock'n'roll") == ["don't", "helo", "it’s", "dogs", "rock'n'roll"]
  # Names: a capital inside a word, a word of capitals, and a word with a digit, a dot or a _ in it
  @test isempty(asked("iPhone McDonald O'Brien NASA PDFs CPU's 4GB x86 2nd snake_case notes.md U.S.A."))
  @test asked("see http://exmaple.com/sentance or foo@exmaple.com and www.exmaple.com/a") == ["see", "or", "and"]
  @test asked("notes/sentance.txt ~/sentance/foo C:\\sentance\\foo /usr/locl/bin and/or \$sentance") == ["and", "or"]
  @test asked("well-knwon Mother-in-law X-Ray") == ["well-knwon", "Mother-in-law", "X-Ray"]
  # A column is a character, so an emoji is one
  @test Words.words("😀 sentance 😀é wrold") == [(2, 10), (14, 19)]
  @test Words.words("") == []
  # A word of another alphabet isn't wrong in a dictionary
  @test Words.same_script("en_AU", "café") && !Words.same_script("en-US", "привет") && !Words.same_script("en", "日本語")
  @test Words.same_script("ru_RU", "привет") && !Words.same_script("ru", "hello") && !Words.same_script("ja", "日本語")
end

@testset "the languages of the dictionaries that are asked" begin
  @test Words.languages(["en_AU"], ["de_DE", "en_AU", "en_US"]) == ["en_AU"]
  @test Words.languages(["en_NZ"], ["en_GB", "en_US"]) == ["en_GB"]
  @test Words.languages(["en-AU"], ["en-CA", "en-US"]) == ["en-US"]
  @test Words.languages(["de_AT"], ["de_DE", "en_US"]) == ["de_DE", "en_US"]   # English too, as a line of it isn't German
  @test Words.languages(["fr-FR", "de-DE"], ["de-DE", "en-US", "fr-FR"]) == ["fr-FR", "de-DE", "en-US"]
  @test Words.languages(String[], ["en_US", "fr"]) == ["en_US"]
  @test Words.languages(["fr_FR"], ["de_DE"]) == ["de_DE"]
  @test Words.languages(["fr_FR"], String[]) == []
end

struct Fake <: Words.Dictionary; tag::String; has::Vector{String} end
Words.marks(d::Fake, text) = filter(((lo, hi),) -> !(lowercase(collect(text)[lo+1:hi] |> String) in d.has), Words.words(text))

@testset "a line is checked in the language that it's in" begin
  de, en = Fake("de", ["ein", "guter", "satz"]), Fake("en", ["the", "good", "line"])
  @test Words.fewest("Ein guter Satz", [de, en]) == ([], de)
  @test Words.fewest("The good linne", [de, en]) == ([(9, 14)], en)
  @test Words.fewest("Xyz", [de, en]) == ([(0, 3)], de)
  @test Words.fewest("Xyz", []) == ([], nothing)
end

if Sys.isapple() || isempty(Dictionary.wrong_words("A sentance."))
  @info "This computer has no English dictionary of Windows or Linux, so the rest isn't tested."
else
  @testset "the system's dictionary" begin
    while !Dictionary.ready() sleep(0.01) end
    wrong(text) = pick(text, Dictionary.wrong_words(text))
    @test wrong("A sentance, and it’s a good sentence etc. to recieve.") == ["sentance", "recieve"]
    @test wrong("😀 the sentance 😀") == ["sentance"]
    @test isempty(wrong("привет 日本語 iPhnoe the the"))
    @test length(wrong("A well-knwon thing")) == 1
    @test "sentence" in Dictionary.guesses("sentance") && "receive" in Dictionary.guesses("recieve")
    word = "Zorblatixen"
    @test wrong("A $word.") == [word]
    try
      Dictionary.learn!(word)
      @test isempty(wrong("A $word."))
      # It's in the system's own list of words, so the next Ladder has it too. Windows takes a moment to write it down.
      @test timedwait(() -> (Dictionary.__init__(); isempty(wrong("A $word."))), 5) == :ok
    finally
      Dictionary.forget!(word)
    end
    @test timedwait(() -> (Dictionary.__init__(); wrong("A $word.") == [word]), 5) == :ok
    # A line that it hasn't seen takes less than a frame
    line = "The quick brown foxes jumped over the lazy dogs with a sentance. "^4
    Dictionary.wrong_words(line)
    @test minimum(@elapsed(Dictionary.wrong_words(line * string(i))) for i in 1:5) < 0.01
  end
end

# Without Enchant, Ladder reads Hunspell's dictionaries itself
const hunspell = Sys.islinux() ? withenv(() -> Dictionary.Linux.hunspell(), "LC_ALL" => "de_DE.UTF-8") : []
if isempty(hunspell)
  @info "This computer has no dictionary of Hunspell's that Ladder would read itself."
else
  @testset "a dictionary of Hunspell's, in its own encoding" begin
    d = last(hunspell)
    wrong(d, text) = pick(text, Words.marks(d, text))
    @test wrong(d, "A sentance, and it’s a good sentence to recieve.") == ["sentance", "recieve"]
    @test "sentence" in Words.suggestions(d, "sentance")
    home = mktempdir()
    mine = Dictionary.Linux.Hunspell(d.tag, d.lib, d.handle, d.encoding, joinpath(home, "words"), Dict())
    Words.teach!(mine, "Zorblatixen")
    @test isempty(wrong(mine, "A Zorblatixen")) && readlines(mine.own) == ["Zorblatixen"]
    Words.unteach!(mine, "Zorblatixen")
    @test wrong(mine, "A Zorblatixen") == ["Zorblatixen"] && isempty(readlines(mine.own))
    for de in filter(d -> startswith(d.tag, "de"), hunspell)
      @test wrong(de, "Die Straße hat eine gute Entwiklung, und die Größe ist schön.") == ["Entwiklung"]
      @test "Größe" in Words.suggestions(de, "Gröse")
    end
    @test String(Dictionary.Linux.recode("Größe", "UTF-8", "ISO8859-1")) == "Gr\xf6\xdfe" && Dictionary.Linux.recode("日", "UTF-8", "ISO8859-1") === nothing
  end
end
