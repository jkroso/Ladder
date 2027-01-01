# Says whether Ladder's developer signed a file, on Windows and on Linux too.
#
# A Mac asks that of its own program codesign. The other systems have no such
# program, so a release is signed on the Mac that makes it, and this file reads
# the signature anywhere:
#
#     words = sign("latest.txt", signer)              # on a Mac
#     signed(read("latest.txt"), words, TEAM)         # anywhere
#
# The signature is one that codesign makes, with the certificate that signs the
# Mac app. So there's no other key to keep. It has two parts. The first is a list
# of the sums of the file's parts, which Apple calls a code directory. The second
# is a signature of that list (CMS, RFC 5652), with the certificate of who signed
# it and the one that Apple signed that with. `signed` is true when:
#
# - the file has the sums that are in the list
# - the signature is one of that list
# - Apple gave out the certificate: it leads to `APPLE_ROOT`
# - it's a certificate for apps (Developer ID Application) of the team `TEAM`
#
# Certificates end, and a Mac still opens an app that was signed before that. So
# the day doesn't count here either.

@use Base64: base64encode, base64decode
@use SHA: sha256
@use OpenSSL_jll

const libcrypto = OpenSSL_jll.libcrypto

"The number that Apple gave Ladder's developer. It's in each certificate of theirs, so it stays when they get a new one."
const TEAM = "K9T23T4738"
"What codesign writes as the name of the signed file"
const NAME = "com.jkroso.ladder.release"

"Apple Root CA, the certificate that each of Apple's others leads to. It's the one at https://www.apple.com/certificateauthority/"
const APPLE_ROOT = base64decode(filter(!isspace, """
MIIEuzCCA6OgAwIBAgIBAjANBgkqhkiG9w0BAQUFADBiMQswCQYDVQQGEwJVUzET
MBEGA1UEChMKQXBwbGUgSW5jLjEmMCQGA1UECxMdQXBwbGUgQ2VydGlmaWNhdGlv
biBBdXRob3JpdHkxFjAUBgNVBAMTDUFwcGxlIFJvb3QgQ0EwHhcNMDYwNDI1MjE0
MDM2WhcNMzUwMjA5MjE0MDM2WjBiMQswCQYDVQQGEwJVUzETMBEGA1UEChMKQXBw
bGUgSW5jLjEmMCQGA1UECxMdQXBwbGUgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkx
FjAUBgNVBAMTDUFwcGxlIFJvb3QgQ0EwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAw
ggEKAoIBAQDkkakJH5HbHkdQ6wXtXnmELes2oldMVeyLGYne+Uts9QerIjAC6Bg+
+FAJ039BqJj50cpmnCRrEdCju+QbKsMflZ56DKRHi1vUFjczy8QPTc4UadHJGXL1
XQ7Vf1+b8iUDulWPTV0N8WQ1IxVLFVkds5T39pyez1C6wVhQZ48ItCD3y6wsIG9w
tj8BMIy3Q88PnT3zK0koGsj+zrW5DtleHNbLPbU6rfQPDgCSC7EhFi501TwN22IW
q6NxkkdTVcGvL0Gz+PvjcM3mo0xFfh9Ma1CWQYnEdGILEINBhzOKgbEwWOxaBDKM
aLOPHd5lc/9nXmW8Sdh2nzMUZaF3lMktAgMBAAGjggF6MIIBdjAOBgNVHQ8BAf8E
BAMCAQYwDwYDVR0TAQH/BAUwAwEB/zAdBgNVHQ4EFgQUK9BpR5R2Cf70a40uQKb3
R01/CF4wHwYDVR0jBBgwFoAUK9BpR5R2Cf70a40uQKb3R01/CF4wggERBgNVHSAE
ggEIMIIBBDCCAQAGCSqGSIb3Y2QFATCB8jAqBggrBgEFBQcCARYeaHR0cHM6Ly93
d3cuYXBwbGUuY29tL2FwcGxlY2EvMIHDBggrBgEFBQcCAjCBthqBs1JlbGlhbmNl
IG9uIHRoaXMgY2VydGlmaWNhdGUgYnkgYW55IHBhcnR5IGFzc3VtZXMgYWNjZXB0
YW5jZSBvZiB0aGUgdGhlbiBhcHBsaWNhYmxlIHN0YW5kYXJkIHRlcm1zIGFuZCBj
b25kaXRpb25zIG9mIHVzZSwgY2VydGlmaWNhdGUgcG9saWN5IGFuZCBjZXJ0aWZp
Y2F0aW9uIHByYWN0aWNlIHN0YXRlbWVudHMuMA0GCSqGSIb3DQEBBQUAA4IBAQBc
NplMLXi37Yyb3PN3m/J20ncwT8EfhYOFG5k9RzfyqZtAjizUsZAS2L70c5vu0mQP
y3lPNNiiPvl4/2vIB+x9OYOLUyDTOMSxv5pPCmv/K/xZpwUJfBdAVhEedNO3iyM7
R6PVbyTi69G3cN8PReEnyvFteO3ntRcXqNx+IjXKJdXZD9Zr1KIkIxH3oayPc4Fg
xhtbCS+SsvhESPBgOJ4V9T0mZyCKM2r3DYLP3uujL/lTaltkwGMzd/c6ByxW69oP
IQ7aunMZT7XZNn/Bh1XZp5m5MkL72NVxnn6hUrcbvZNCJBIqxw8dtk2cXmPIS4AX
UKqK1drk/NAJBzewdXUh
"""))

# --- on a Mac: make a signature --------------------------------------------------------

"Sign the file at `path` with the certificate that `signer` names, and give the signature as text. The file itself stays as it is."
sign(path, signer) = begin
  copy = joinpath(mktempdir(), "signed")
  cp(path, copy)
  # A signature of a file that isn't a program is kept beside the file's bytes, in its attributes
  run(pipeline(`codesign --force --sign $signer --identifier $NAME --digest-algorithm=sha256 $copy`; stderr=devnull))
  part(name) = hex2bytes(filter(!isspace, read(`xattr -px com.apple.cs.$name $copy`, String)))
  "directory=$(base64encode(part("CodeDirectory")))\nsignature=$(base64encode(part("CodeSignature")))\n"
end

# --- anywhere: read one -------------------------------------------------------------------

u32(b, at) = UInt32(b[at+1]) << 24 | UInt32(b[at+2]) << 16 | UInt32(b[at+3]) << 8 | b[at+4]

"Does the code directory `d` have the sums of `bytes`, and the name `name`?"
covers(d::Vector{UInt8}, bytes::Vector{UInt8}, name) = begin
  length(d) >= 44 && u32(d, 0) == 0xfade0c02 && u32(d, 4) == length(d) || return false
  sums, words, count, size = Int(u32(d, 16)), Int(u32(d, 20)), Int(u32(d, 28)), Int(u32(d, 32))
  long, kind, page = Int(d[37]), d[38], d[40]
  (kind == 2 && long == 32 && size == length(bytes)) || return false      # SHA-256, of all of the file
  step = page == 0 ? max(size, 1) : 1 << min(Int(page), 30)
  (count == cld(size, step) && sums + 32count <= length(d) && words + ncodeunits(name) < length(d)) || return false
  d[words+1:words+ncodeunits(name)] == codeunits(name) && d[words+ncodeunits(name)+1] == 0 || return false
  all(1:count) do i
    sha256(bytes[(i-1)*step+1:min(i * step, size)]) == d[sums+32(i-1)+1:sums+32i]
  end
end

"""
Is `text`, from `sign`, a signature of `bytes` by the developer whose number is `team`?
A test gives another `root` in the place of Apple's certificate.
"""
signed(bytes::Vector{UInt8}, text::AbstractString, team=TEAM; name=NAME, root=APPLE_ROOT) = begin
  given = Dict(String(m[1]) => String(m[2]) for m in eachmatch(r"^(\w+)=([A-Za-z0-9+/=]+)\s*$"m, text))
  haskey(given, "directory") && haskey(given, "signature") || return false
  try
    directory, signature = base64decode(given["directory"]), base64decode(given["signature"])
    covers(directory, bytes, name) && signed_by(directory, signature, team, root)
  catch
    false
  end
end

const Object = Ptr{Cvoid}
memory(bytes) = ccall((:BIO_new_mem_buf, libcrypto), Object, (Ptr{UInt8}, Cint), bytes, length(bytes))

"Is `signature` one of `bytes`, made with a certificate for apps that Apple gave the team `team`?"
signed_by(bytes::Vector{UInt8}, signature::Vector{UInt8}, team, root::Vector{UInt8}) = GC.@preserve bytes signature root begin
  # codesign puts 8 bytes before the signature: what it is and how long
  length(signature) > 8 && u32(signature, 0) == 0xfade0b01 && (signature = signature[9:end])
  source, content = memory(signature), memory(bytes)
  cms = ccall((:d2i_CMS_bio, libcrypto), Object, (Object, Ptr{Object}), source, C_NULL)
  ccall((:BIO_free, libcrypto), Cint, (Object,), source)
  cms == C_NULL && (ccall((:BIO_free, libcrypto), Cint, (Object,), content); return false)
  try
    # 0x80: the bytes as they are. 0x20: this only checks the signature. `from_apple` checks the certificate, as OpenSSL wants one for email.
    ccall((:CMS_verify, libcrypto), Cint, (Object, Object, Object, Object, Object, Cuint), cms, C_NULL, C_NULL, content, C_NULL, 0x80 | 0x20) == 1 || return false
    signers = ccall((:CMS_get0_signers, libcrypto), Object, (Object,), cms)
    signers == C_NULL && return false
    others = ccall((:CMS_get1_certs, libcrypto), Object, (Object,), cms)
    try
      count = ccall((:OPENSSL_sk_num, libcrypto), Cint, (Object,), signers)
      count == 1 && from_apple(ccall((:OPENSSL_sk_value, libcrypto), Object, (Object, Cint), signers, 0), others, team, root)
    finally
      ccall((:OPENSSL_sk_free, libcrypto), Cvoid, (Object,), signers)
      free_certificates(others)
    end
  finally
    ccall((:CMS_ContentInfo_free, libcrypto), Cvoid, (Object,), cms)
    ccall((:BIO_free, libcrypto), Cint, (Object,), content)
    ccall((:ERR_clear_error, libcrypto), Cvoid, ())
  end
end

free_certificates(stack) = begin
  stack == C_NULL && return
  while (c = ccall((:OPENSSL_sk_pop, libcrypto), Object, (Object,), stack)) != C_NULL
    ccall((:X509_free, libcrypto), Cvoid, (Object,), c)
  end
  ccall((:OPENSSL_sk_free, libcrypto), Cvoid, (Object,), stack)
end

"Does the certificate `c` lead to `root`, by way of `others`, and is it one for apps of the team `team`?"
from_apple(c::Object, others::Object, team, root::Vector{UInt8}) = begin
  team_of(c) == team && has_mark(c, "1.2.840.113635.100.6.1.13") || return false
  place = Ref(pointer(root))
  anchor = ccall((:d2i_X509, libcrypto), Object, (Ptr{Object}, Ref{Ptr{UInt8}}, Clong), C_NULL, place, length(root))
  anchor == C_NULL && return false
  store = ccall((:X509_STORE_new, libcrypto), Object, ())
  ctx = ccall((:X509_STORE_CTX_new, libcrypto), Object, ())
  try
    ccall((:X509_STORE_add_cert, libcrypto), Cint, (Object, Object), store, anchor) == 1 || return false
    ccall((:X509_STORE_CTX_init, libcrypto), Cint, (Object, Object, Object, Object), ctx, store, c, others) == 1 || return false
    settings = ccall((:X509_STORE_CTX_get0_param, libcrypto), Object, (Object,), ctx)
    # 0x200000: the day doesn't count. 0x10: OpenSSL doesn't know Apple's own marks, and `has_mark` read the one that matters.
    ccall((:X509_VERIFY_PARAM_set_flags, libcrypto), Cint, (Object, Culong), settings, 0x200000 | 0x10)
    ccall((:X509_VERIFY_PARAM_set_purpose, libcrypto), Cint, (Object, Cint), settings, 7)   # any use
    ccall((:X509_verify_cert, libcrypto), Cint, (Object,), ctx) == 1
  finally
    ccall((:X509_STORE_CTX_free, libcrypto), Cvoid, (Object,), ctx)
    ccall((:X509_STORE_free, libcrypto), Cvoid, (Object,), store)
    ccall((:X509_free, libcrypto), Cvoid, (Object,), anchor)
  end
end

"Can this computer read a certificate? The self-test of the app asks, as the library that does it is the app's own."
works() = begin
  place = Ref(pointer(APPLE_ROOT))
  c = ccall((:d2i_X509, libcrypto), Object, (Ptr{Object}, Ref{Ptr{UInt8}}, Clong), C_NULL, place, length(APPLE_ROOT))
  c == C_NULL && return false
  mark = has_mark(c, "2.5.29.19")     # that it can give out others
  ccall((:X509_free, libcrypto), Cvoid, (Object,), c)
  mark
end

"The team that a certificate says its owner is: the unit of its organisation"
team_of(c::Object) = begin
  name = ccall((:X509_get_subject_name, libcrypto), Object, (Object,), c)
  words = Vector{UInt8}(undef, 256)
  n = ccall((:X509_NAME_get_text_by_NID, libcrypto), Cint, (Object, Cint, Ptr{UInt8}, Cint), name, 18, words, length(words))
  n < 0 ? "" : String(words[1:n])
end

"Does a certificate have the mark called `id`?"
has_mark(c::Object, id) = begin
  object = ccall((:OBJ_txt2obj, libcrypto), Object, (Cstring, Cint), id, 1)
  object == C_NULL && return false
  at = ccall((:X509_get_ext_by_OBJ, libcrypto), Cint, (Object, Object, Cint), c, object, -1)
  ccall((:ASN1_OBJECT_free, libcrypto), Cvoid, (Object,), object)
  at >= 0
end
