# Passwords in the keyring of a Linux desktop
#
# Programs ask for it over D-Bus by the name org.freedesktop.secrets. GNOME
# Keyring, KWallet and KeePassXC answer. The keyring has collections, and one of
# them is the default. Each password in a collection has a label, which the
# person sees, and attributes, which programs find it by. Ladder's has the
# attribute `service` with the password's name, as libsecret's own tool writes
# it: `secret-tool store --label=orders-api service orders-api`.
#
# A locked keyring asks the person to unlock it, in a window of its own.

@use "./dbus" Path Variant call open_bus close_bus listen! next_signal has_owner

const KEYRING, ROOT = "org.freedesktop.secrets", "/org/freedesktop/secrets"
"How many seconds the person has to answer the keyring's question"
const PATIENCE = Ref(300.0)

service(bus, name, args...; wait=25) = call(bus, KEYRING, ROOT, "org.freedesktop.Secret.Service", name, args...; wait)

"Do `f` with the person's bus, or give `none` when this desktop has no keyring"
with_keyring(f, none) = begin
  bus = open_bus()
  bus === nothing && return none
  try
    has_owner(bus, KEYRING) ? f(bus) : none
  finally
    close_bus(bus)
  end
end
"True when this desktop has a keyring"
available() = with_keyring(bus -> true, false)

"Have the keyring ask the person what `prompt` is about. It gives what came of it, or nothing when they said no."
answer(bus, prompt::Path) = begin
  listen!(bus, "type='signal',sender='$KEYRING',interface='org.freedesktop.Secret.Prompt',path='$(prompt.text)'")
  call(bus, KEYRING, prompt, "org.freedesktop.Secret.Prompt", "Prompt", "")
  until = time() + PATIENCE[]
  while (left = until - time()) > 0
    s = next_signal(bus; wait=left)
    s isa Symbol && return nothing   # the keyring's bus has gone
    s !== nothing && s.name == "Completed" && s.path == prompt.text && return s.values[1] ? nothing : s.values[2].value
  end
  nothing
end

"True when `path` is that of an object, as the keyring gives \"/\" for none"
there(path::Path) = path.text != "/"

"Those of `paths` that are unlocked, once the person was asked to unlock them"
unlocked(bus, paths) = begin
  free, prompt = service(bus, "Unlock", paths)
  there(prompt) || return free
  more = answer(bus, prompt)
  more === nothing ? free : Path[free; more]
end

"The passwords with the attributes `those`. When all of them are locked, the keyring asks the person to unlock them."
items(bus, those) = begin
  free, locked = service(bus, "SearchItems", those)
  isempty(free) && !isempty(locked) ? unlocked(bus, locked) : free
end

attributes(name, account) = isempty(account) ? Dict("service" => String(name)) : Dict("service" => String(name), "account" => String(account))

"A session in which passwords go over the bus as they are. Only the person's own programs are on that bus."
session(bus) = service(bus, "OpenSession", "plain", Variant(""))[2]

find(name, account="") = with_keyring("") do bus
  found = items(bus, attributes(name, account))
  isempty(found) && return ""
  secret = call(bus, KEYRING, first(found), "org.freedesktop.Secret.Item", "GetSecret", session(bus))[1]
  String(copy(secret[3]))
end

"The collection that new passwords go in. A new desktop can have none, and the keyring then asks the person for a password for it."
collection(bus) = begin
  at = service(bus, "ReadAlias", "default")[1]
  there(at) && return at
  at, prompt = service(bus, "CreateCollection", Dict("org.freedesktop.Secret.Collection.Label" => Variant("Default keyring")), "default")
  there(at) ? at : there(prompt) ? answer(bus, prompt) : nothing
end

keep!(name, secret, account="") = with_keyring(false) do bus
  at = collection(bus)
  (at === nothing || isempty(unlocked(bus, Path[at]))) && return false
  label = isempty(account) ? String(name) : "$name: $account"
  about = Dict("org.freedesktop.Secret.Item.Label" => Variant(label),
               "org.freedesktop.Secret.Item.Attributes" => Variant(merge(attributes(name, account), Dict("xdg:schema" => "org.freedesktop.Secret.Generic"))))
  item, prompt = call(bus, KEYRING, at, "org.freedesktop.Secret.Collection", "CreateItem", about,
                      (session(bus), UInt8[], Vector{UInt8}(secret), "text/plain"), true; wait=25)
  there(item) || there(prompt) && answer(bus, prompt) !== nothing
end

forget!(name, account="") = with_keyring(false) do bus
  found = items(bus, attributes(name, account))
  for item in found
    prompt = call(bus, KEYRING, item, "org.freedesktop.Secret.Item", "Delete")[1]
    there(prompt) && answer(bus, prompt)
  end
  !isempty(found)
end
