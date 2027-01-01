# The key of a load block or a save block on Windows and Linux
#
# A `key` line names a password that the system keeps. On a Mac, a shell script
# reads it from the Keychain and gives it to curl, and a panel of the Mac asks
# for one that isn't there: see save_view.jl and load_view.jl. Windows and
# Linux have no such script, and no such panel. So Ladder reads the key on
# another thread, and gives it to curl on curl's input, where no other program
# sees it. Add Key… turns the line under the top of the block into a field for
# the key, which shows dots. Return, or Keep, keeps the key.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border radius px Box Row width height Alignment focus handled window_of redraw_in! TextInput Icon
@use "../system/passwords" PLACE password has_place
@use "../base" exports...

export PLACE, IN_ITS_PLACE, curl_with_key, key_button, key_row, key_action!, keep_typed!, close_key_field!, keeping_tick!, key_trouble

"`PLACE` at the start of a sentence"
const IN_ITS_PLACE = uppercasefirst(PLACE)

"""
Run curl with `args`, and give it the password called `key` on its input, as
`Authorization: Bearer`. It runs in a process of its own, and gives a function
that's nothing until that has ended. Then it gives `nokey`, which is true when
the system has no such password, what curl wrote, and what it said was wrong.
"""
curl_with_key(args, key) = begin
  said, err = tempname(), tempname()
  job = Threads.@spawn begin
    secret = isempty(key) ? "" : replace(password(key), r"[\r\n]+" => "")
    !isempty(key) && isempty(secret) && return nothing
    p = open(pipeline(Cmd(`curl -H @- $args`, windows_hide=true), stdout=said, stderr=err), "w")
    isempty(secret) || write(p, "Authorization: Bearer ", secret, "\n")
    close(p)
    p
  end
  () -> begin
    istaskdone(job) || return nothing
    p = istaskfailed(job) ? nothing : fetch(job)
    p === nothing || process_exited(p) || return nothing
    heard = (nokey=p === nothing && !istaskfailed(job), said=isfile(said) ? read(said, String) : "",
             error=istaskfailed(job) ? "this computer has no curl" : isfile(err) ? read(err, String) : "")
    rm.((said, err), force=true)
    heard
  end
end

"Why the system didn't take a key, when Ladder knows"
key_trouble() = has_place() ? "" : " This desktop has no keyring. Install GNOME Keyring or KWallet, and try again."

"The button that asks for the key that `v` lacks"
key_button(v) = block_button!(v, :key, :key, icon="key", words="Add Key…", tip="Type the key, and Ladder keeps it in $PLACE")

"The field for the key that `v` lacks. Return keeps the key, and esc closes the field."
key_field(v) = block_part!(v, :secret) do
  TextInput(placeholder="Type or paste the key", hidden=true, font_family=SANS, font_size=12px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text),
            pressed=(input, key, w) -> key_field_key!(v, key, w))
end
key_field_key!(v, key, w) = begin
  (key in (Keys.enter, Keys.escape) && unmodified(w)) || return nothing
  key == Keys.enter ? keep_typed!(v) : close_key_field!(v)
  handled
end

"The line under the top of `v` while it asks for the key called `name`: the field, and the button that keeps the key"
key_row(v, name) = begin
  field, w = key_field(v), window_of(v)
  typing = w !== nothing && w.focus === field
  Row(width(grow=grow), padding(6px, 6px, 6px, 12px), Alignment.Center, child_gap=8px, name="Said",
    Icon("key", size=13px, color=colours.dim), Box(label("The key “$(name)”", 12px, color=colours.dim)),
    Row(width(grow=grow), height(26px), padding(8px, 0px), radius(6px), Alignment.Center, background(colours.bg),
        border(1px, :solid, typing ? colours.accent : colours.line), Box(width(grow=grow), height(grow=grow), field)),
    block_button!(v, :key, :key, icon="key", words="Keep", tip="Keep the key in $PLACE", off=isempty(field.text), bold=true))
end

"What a click on Add Key…, or then on Keep, does"
key_action!(v) = v.keying ? keep_typed!(v) : (v.keying = true; focus(key_field(v)); v)

"Close the field for a key, and forget what was typed in it"
close_key_field!(v) = begin
  v.keying = false
  delete!(v.parts, :secret)
  focus(editor(v))
  v
end

"""
Keep the key that was typed for `v`. A keyring can ask the person first, so
another thread does it, and `keeping_tick!` says how it went.
"""
keep_typed!(v) = begin
  key = String(strip(key_field(v).text))
  isempty(key) && return v
  name, keep = String(strip(key_name(v))), KEY_KEEPER[]
  close_key_field!(v)
  v.keeping = Threads.@spawn Base.invokelatest(keep, name, key)
  v.said, v.failed, v.nokey = "Ladder puts the key “$(name)” in $PLACE…", false, false
  redraw_in!(v, 0.05)
  v
end

"The name of the key of a load block or a save block"
function key_name end
"Say how it went to keep the key of `v`"
function key_kept! end
export key_name, key_kept!

"In each frame while a key is on its way to the system, look to see if it's there"
keeping_tick!(v) = begin
  v.keeping === nothing && return v
  istaskdone(v.keeping) || return (redraw_in!(v, 0.1); v)
  kept = !istaskfailed(v.keeping) && fetch(v.keeping) === true
  v.keeping = nothing
  key_kept!(v, kept)
end
