# Passwords in Credential Manager, which is the Keychain of Windows
#
# Each one is a generic credential, which the person sees in Credential Manager
# under Windows Credentials. Its address there is the password's name, so one
# that they add there by hand works too.

@use "./com" wide wide_at

"A password as Windows gives it and takes it: a CREDENTIALW"
struct Credential
  flags::UInt32
  kind::UInt32
  name::Ptr{UInt16}
  comment::Ptr{UInt16}
  written::NTuple{2,UInt32}
  size::UInt32
  bytes::Ptr{UInt8}
  persist::UInt32
  attribute_count::UInt32
  attributes::Ptr{Cvoid}
  alias::Ptr{UInt16}
  user::Ptr{UInt16}
end
const GENERIC, ON_THIS_COMPUTER = UInt32(1), UInt32(2)
const MOST_BYTES = 2560   # that Windows keeps for one password

"The address that Credential Manager has for the password called `name` of `account`"
address(name, account) = isempty(account) ? String(name) : "$name: $account"

"""
The bytes of `secret` for Windows, and back. Credential Manager itself writes
UTF-16, so Ladder does too. A long one is written as UTF-8, which is half as
big. Another program can have written either.
"""
bytes_of(secret) = (b = collect(reinterpret(UInt8, transcode(UInt16, String(secret)))); length(b) <= MOST_BYTES ? b : Vector{UInt8}(secret))
text_of(bytes) = iseven(length(bytes)) && (0x00 in bytes || !isvalid(String, bytes)) ? transcode(String, collect(reinterpret(UInt16, bytes))) : String(copy(bytes))

find(name, account="") = begin
  found = Ref{Ptr{Credential}}(C_NULL)
  (@ccall gc_safe=true "advapi32".CredReadW(wide(address(name, account))::Ptr{UInt16}, GENERIC::UInt32, 0::UInt32, found::Ref{Ptr{Credential}})::Cint) == 0 && return ""
  try
    c = unsafe_load(found[])
    c.size == 0 ? "" : text_of(copy(unsafe_wrap(Array, c.bytes, c.size)))
  finally
    @ccall "advapi32".CredFree(found[]::Ptr{Credential})::Cvoid
  end
end

keep!(name, secret, account="") = begin
  at, user, bytes = wide(address(name, account)), wide(isempty(account) ? "ladder" : account), bytes_of(secret)
  length(bytes) <= MOST_BYTES || return false
  GC.@preserve at user bytes begin
    c = Credential(0, GENERIC, pointer(at), C_NULL, (0, 0), length(bytes), pointer(bytes), ON_THIS_COMPUTER, 0, C_NULL, C_NULL, pointer(user))
    done = @ccall gc_safe=true "advapi32".CredWriteW(c::Ref{Credential}, 0::UInt32)::Cint
    fill!(bytes, 0)
    done != 0
  end
end

forget!(name, account="") = (@ccall gc_safe=true "advapi32".CredDeleteW(wide(address(name, account))::Ptr{UInt16}, GENERIC::UInt32, 0::UInt32)::Cint) != 0
