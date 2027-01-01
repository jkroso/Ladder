# The passwords that Windows and Linux keep for the person
#
# A Mac keeps passwords in the Keychain, and Ladder's code for that is where it
# uses it: blocks/save_view.jl and window/store.jl. Windows keeps them in
# Credential Manager, and a Linux desktop in its keyring. This file asks either
# one. Each password has a name, as a save block's `key` line gives it, and can
# have an account.
#
#     keep_password!("orders-api", "s3cret")
#     password("orders-api")          # "s3cret", or "" when there's none
#     forget_password!("orders-api")
#
# The keyring can ask the person to unlock it, and they may take a minute to
# answer. So never call these on the window's thread.

@use "./windows_passwords" => Windows
@use "./linux_passwords" => Linux

"What the system calls the place that it keeps passwords in, as a sentence about the person's own says it"
const PLACE = Sys.isapple() ? "your Keychain" : Sys.iswindows() ? "Credential Manager" : "your keyring"

"The password called `name`, or \"\" when there's none or the person doesn't let Ladder have it. With `account`, only the one of that account."
password(name, account="") = isempty(name) ? "" : ask("", () -> Sys.iswindows() ? Windows.find(name, account) : Linux.find(name, account))

"Keep `secret` as the password called `name`, in place of one that's there. True when the system has it after that."
keep_password!(name, secret, account="") = !isempty(name) && ask(false, () -> Sys.iswindows() ? Windows.keep!(name, secret, account) : Linux.keep!(name, secret, account))

"Take the password called `name` away. True when there was one."
forget_password!(name, account="") = !isempty(name) && ask(false, () -> Sys.iswindows() ? Windows.forget!(name, account) : Linux.forget!(name, account))

"True when the system has a place for passwords. Some Linux desktops have none."
has_place() = Sys.isapple() || Sys.iswindows() || ask(false, Linux.available)

"What `f` gives, or `none` when the system has no place for passwords or it fails"
ask(none, f) = begin
  Sys.iswindows() || Sys.islinux() || return none
  try
    f()
  catch e
    @warn "Ladder can't ask for a password" exception=e   # the error has no password in it
    none
  end
end

export PLACE, password, keep_password!, forget_password!, has_place
