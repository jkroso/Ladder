# The spelling of words on Windows and on Linux, for spelling.jl. Each system's
# own dictionaries are in windows_spelling.jl and linux_spelling.jl. This loads
# them on a thread of its own, since that can take half a second, and picks the
# one that a line is in the language of.
#
#     ready()                     # true once the dictionaries are loaded. The first call starts that.
#     wrong_words("A sentance.")  # [(2, 10)]: the columns where each wrong word starts and ends
#     guesses("sentance")         # ["sentence", ...]
#     learn!("Ladder")            # the dictionaries have the word from now on, in every program
#
# With no dictionary for any language, no word is wrong.

@use "./spell_words" Dictionary suggestions teach! unteach! fewest plain_apostrophes
@use "./linux_spelling" => Linux
@use "./windows_spelling" => Windows

const guard = ReentrantLock()
"The person's dictionaries, the likeliest language first. They're only right once `looked` is true."
const loaded = Dictionary[]
const looked = Threads.Atomic{Bool}(false)
const asked = Threads.Atomic{Bool}(false)
"The dictionary that each wrong word was wrong in, which has the guesses for it"
const judge = Dict{String,Dictionary}()

# The app is a saved image of a running Ladder, and a library's pointers are no good in the next one
__init__() = (empty!(loaded); empty!(judge); looked[] = asked[] = false; nothing)

"The dictionaries, loaded the first time that something asks"
dictionaries() = lock(guard) do
  looked[] && return loaded
  try
    append!(loaded, Sys.iswindows() ? Windows.dictionaries() : Sys.islinux() ? Linux.dictionaries() : Dictionary[])
  catch e
    @warn "Ladder can't check spelling" exception=(e, catch_backtrace())
  end
  looked[] = true
  loaded
end

"True once the dictionaries are loaded, or there are none. The first call starts to load them, on a thread of its own."
ready() = begin
  looked[] || Threads.atomic_cas!(asked, false, true) || Threads.@spawn dictionaries()
  looked[]
end

"Where each word of `text` that no dictionary of its language has starts and ends, as columns of `text`"
wrong_words(text::AbstractString) = lock(guard) do
  isempty(text) && return Tuple{Int,Int}[]
  found, from = fewest(text, dictionaries())
  if !isempty(found)
    length(judge) > 5_000 && empty!(judge)
    cs = collect(text)
    foreach(((lo, hi),) -> judge[String(cs[lo+1:hi])] = from, found)
  end
  found
end

"The words that `word` may have been meant to be, the likeliest first"
guesses(word::AbstractString) = lock(guard) do
  ds = dictionaries()
  isempty(ds) || isempty(word) ? String[] : suggestions(get(judge, String(word), first(ds)), plain_apostrophes(word))
end

"Teach the dictionaries `word`, in the person's own list of words"
learn!(word::AbstractString) = lock(() -> (foreach(d -> teach!(d, plain_apostrophes(word)), dictionaries()); nothing), guard)
"Take `word` out of the person's own list of words. Tests use it."
forget!(word::AbstractString) = lock(() -> (foreach(d -> unteach!(d, plain_apostrophes(word)), dictionaries()); nothing), guard)
