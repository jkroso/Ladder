# Checks what the Windows and Linux apps ask of the system they run on:
# spelling, saved keys, words in pictures and a desktop's own messages. A Mac
# has other code for these.
#
# The build runs this while it makes the app's image, so that Julia has
# compiled the code, and the finished app runs it in its self-test. A Linux
# computer can lack a dictionary, a place for keys and the program that reads
# pictures, so there it only checks that asking for them breaks nothing. It
# shows no notification, and it makes no sound.

@use "../system/dictionary" => Dictionary
@use "../system/passwords" => Passwords
@use "../system/words_in" => WordsIn
@use "../system/dbus" => DBus
@use "../image/tiff" tiff_pixels
@use Dates

"An error says what didn't work"
check_system() = begin
  Sys.isapple() && return
  timedwait(Dictionary.ready, 30; pollint=0.01) == :ok || error("The dictionaries didn't load")
  text = "This sentance is fine"
  wrong = Dictionary.wrong_words(text)
  isempty(wrong) && Sys.iswindows() && error("Windows found no wrong word in “$(text)”")
  isempty(wrong) || (wrong == [(5, 13)] && "sentence" in Dictionary.guesses("sentance")) ||
    error("The spelling check found these words wrong in “$(text)”: $wrong")
  WordsIn.can_read()
  if Sys.iswindows()
    name = "Ladder self-test $(getpid())"
    Passwords.keep_password!(name, "sécret") && Passwords.password(name) == "sécret" && Passwords.forget_password!(name) ||
      error("Windows didn't keep a key")
    isempty(Passwords.password(name)) || error("Windows still has a key that Ladder took away")
  else
    bus = DBus.open_bus()
    bus === nothing || DBus.close_bus(bus)
  end
  check_tiff()
  check_clock()
end

"Check that `time()` tells two moments apart that are close together. Each frame needs that: see start.jl."
check_clock() = begin
  step = minimum(1:5) do _
    at = time()
    while time() == at end
    time() - at
  end
  step < 0.001 || error("The clock goes in steps of $(1000 * step) ms")
  abs(time() - Dates.datetime2unix(Dates.now(Dates.UTC))) < 2 || error("The clock has the wrong time")
end

"Read a picture of 2 × 1 pixels, red then blue, from a TIFF file"
check_tiff() = begin
  entry(tag, kind, n, value) = vcat(reinterpret(UInt8, UInt16[tag, kind]), reinterpret(UInt8, UInt32[n, value]))
  # The head, a list of 9 facts, the 3 sizes of a colour's parts, and the pixels
  parts = 8 + 2 + 9 * 12 + 4
  file = vcat(b"II*\0", reinterpret(UInt8, UInt32[8]), reinterpret(UInt8, UInt16[9]),
              entry(256, 3, 1, 2), entry(257, 3, 1, 1), entry(258, 3, 3, parts), entry(259, 3, 1, 1), entry(262, 3, 1, 2),
              entry(273, 4, 1, parts + 6), entry(277, 3, 1, 3), entry(278, 3, 1, 1), entry(279, 4, 1, 6),
              zeros(UInt8, 4), reinterpret(UInt8, UInt16[8, 8, 8]), UInt8[255, 0, 0, 0, 0, 255])
  tiff_pixels(file) == (UInt8[255, 0, 0, 255, 0, 0, 255, 255], 2, 1) || error("The app read the wrong picture from a TIFF file")
  nothing
end

export check_system
