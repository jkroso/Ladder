# Literal case-insensitive search shared by page Find and Markdown lists.
# On ASCII lines columns are byte offsets. Compare short queries in place,
# leaving long ones to Julia's substring search so repeated prefixes don't
# cost a scan of the whole query at every character.
const SHORT_QUERY = 32
ascii_lower(b::UInt8) = UInt8('A') <= b <= UInt8('Z') ? b | 0x20 : b

@inline ascii_match(line, col, q, start) = begin
  @inbounds for k in start:sizeof(q)
    ascii_lower(codeunit(line, col + k)) == codeunit(q, k) || return false
  end
  true
end

"True when the ASCII line contains the lowercased word."
ascii_contains(line, word) = begin
  isempty(word) && return true
  a = codeunit(word, 1)
  for col in 0:sizeof(line)-sizeof(word)
    ascii_lower(codeunit(line, col + 1)) == a && ascii_match(line, col, word, 2) && return true
  end
  false
end

"True when the line contains every word. The caller lowercases the words once per query."
has_words(line, words) = begin
  isempty(words) && return true
  if isascii(line) && all(w -> sizeof(w) <= SHORT_QUERY, words)
    return all(w -> ascii_contains(line, w), words)
  end
  low = lowercase(line)
  all(w -> occursin(w, low), words)
end
