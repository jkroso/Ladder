# Form intelligence, autofill profile (`pdf-profile.md`), saved signatures,
# and flat-form blank/checkbox detection for Ladder's PDF editor.
#
# This module is pure Julia (no UI.jl / Skia / window dependencies) so it loads
# and unit-tests instantaneously. Flat-form detection operates directly on
# top-left displayed view lines (`detect_flat_fields_from_lines`), and
# `detect_flat_fields` accepts an optional `lines_fn` (or uses `files/pictures.jl`'s
# `pdf_lines` when already loaded).

@use "github.com/jkroso/Prospects.jl" @def
@use Dates: Dates, Date
@use "../blocks/signature" => Signatures
@use "./document" => PDFDoc
@use "./commands" => PDFCmd

export SavedSignature, PDFProfile, PROFILE_PATH, LINES_FN,
       default_profile_path, parse_profile, format_profile,
       load_profile, save_profile,
       add_signature!, delete_signature!, signature_stroke_bounds, signature_natural_size, signature_strokes_in_rect,
       match_profile, fill_from_profile!,
       detect_flat_fields_from_lines, detect_flat_fields

# ---------------------------------------------------------------------------
# Profile & Saved Signatures Data Model
# ---------------------------------------------------------------------------

const DEFAULT_SIG_COLOR = "#1a237e"

"A reusable signature stored in `pdf-profile.md`: drawn (vector strokes), typed, or image."
@def mutable struct SavedSignature
  label::String = "Default"
  kind::Symbol = :drawn                                     # :drawn, :typed, :image
  signature::Signatures.Signature = Signatures.Signature()  # for :drawn (blocks/signature.jl)
  text::String = ""                                         # for :typed
  font::String = "Snell Roundhand"                          # for :typed
  color::String = DEFAULT_SIG_COLOR                         # for :drawn / :typed
  image_path::String = ""                                   # for :image
end

"User's autofill profile and saved signatures backed by `pdf-profile.md`."
@def mutable struct PDFProfile
  fields::Dict{String,String} = Dict{String,String}()
  field_order::Vector{String} = String[]
  signatures::Vector{SavedSignature} = SavedSignature[]
  extra::Vector{String} = String[]
end

"Optional override path for `pdf-profile.md` (used by tests or the packaged app)."
const PROFILE_PATH = Ref("")

"Optional line-extractor hook `(path, page) -> (lines, ends)` for `detect_flat_fields`."
const LINES_FN = Ref{Any}(nothing)

"""
Resolve the default path to `pdf-profile.md` inside Ladder's settings folder
(matching `window/settings.jl`'s `pages/settings/` layout unless overridden via
`dir` or `PROFILE_PATH[]`).
"""
function default_profile_path(; dir::Union{Nothing,AbstractString}=nothing)::String
  if dir !== nothing
    return joinpath(String(dir), "pdf-profile.md")
  end
  if !isempty(PROFILE_PATH[])
    return PROFILE_PATH[]
  end
  # If window/settings.jl is loaded in this process, follow its live `settings_dir()`.
  settings_mod_path = normpath(joinpath(@__DIR__, "..", "window", "settings.jl"))
  if isdefined(@__MODULE__, :Kip) && isdefined(Kip, :modules)
    rp = ispath(settings_mod_path) ? realpath(settings_mod_path) : settings_mod_path
    if haskey(Kip.modules, rp)
      m = Kip.modules[rp]
      if isdefined(m, :settings_dir)
        return joinpath(m.settings_dir(), "pdf-profile.md")
      end
    end
  end
  joinpath(normpath(joinpath(@__DIR__, "..", "pages", "settings")), "pdf-profile.md")
end

# ---------------------------------------------------------------------------
# `pdf-profile.md` Parsing, Formatting & Persistence
# ---------------------------------------------------------------------------

function _trim_blank_edges(lines::Vector{String})::Vector{String}
  i = 1
  j = length(lines)
  while i <= j && isempty(strip(lines[i]))
    i += 1
  end
  while j >= i && isempty(strip(lines[j]))
    j -= 1
  end
  i > j ? String[] : lines[i:j]
end

function _parse_kv(line::AbstractString)
  s = strip(line)
  if startswith(s, "- ") || startswith(s, "* ")
    s = strip(s[3:end])
  end
  idx = findfirst(':', s)
  idx === nothing && return nothing
  k_raw = strip(s[1:prevind(s, idx)])
  v_raw = strip(s[nextind(s, idx):end])
  # Support optional Markdown bold around the key: `**Full Name:** Jane` or `**Full Name**: Jane`
  if startswith(k_raw, "**")
    k_raw = strip(k_raw[3:end])
  end
  if endswith(k_raw, "**")
    k_raw = strip(k_raw[1:prevind(k_raw, end, 2)])
  end
  if startswith(v_raw, "**")
    v_raw = strip(v_raw[3:end])
  end
  k = String(k_raw)
  isempty(k) && return nothing
  v = String(v_raw)
  (k, v)
end

function _parse_drawn_signature_block(label::String, block_lines::Vector{String})::SavedSignature
  sig = Signatures.signature(block_lines)
  color = DEFAULT_SIG_COLOR
  kept_other = String[]
  for line in sig.other
    c = Signatures.said("color", line)
    if c !== nothing
      isempty(c) || (color = c)
    else
      push!(kept_other, line)
    end
  end
  sig.other = kept_other
  SavedSignature(
    label=isempty(label) ? "Default" : label,
    kind=:drawn,
    signature=sig,
    color=color
  )
end

function _parse_pdf_signature_block(label::String, block_lines::Vector{String})::SavedSignature
  kv = Dict{String,String}()
  for line in block_lines
    parsed = _parse_kv(line)
    parsed === nothing && continue
    kv[lowercase(parsed[1])] = parsed[2]
  end
  kind_raw = lowercase(get(kv, "kind", ""))
  kind = if kind_raw == "image"
    :image
  elseif kind_raw == "typed"
    :typed
  elseif kind_raw == "drawn"
    :drawn
  elseif haskey(kv, "path") || haskey(kv, "image_path")
    :image
  else
    :typed
  end
  SavedSignature(
    label=isempty(label) ? "Signature" : label,
    kind=kind,
    text=get(kv, "text", ""),
    font=get(kv, "font", "Snell Roundhand"),
    color=get(kv, "color", "#1a237e"),
    image_path=get(kv, "path", get(kv, "image_path", ""))
  )
end

"""
Parse a Markdown `pdf-profile.md` string into a `PDFProfile`, preserving
autofill field order, drawn/typed/image signatures, and any unknown sections
or lines for lossless round-tripping.
"""
function parse_profile(text::AbstractString)::PDFProfile
  profile = PDFProfile()
  norm = replace(String(text), "\r\n" => "\n", "\r" => "\n")
  lines = split(norm, '\n')

  section = :preamble
  in_fence = false
  fence_lang = ""
  fence_header = ""
  fence_lines = String[]
  current_sig_label = ""
  in_extra_fence = false

  for line in lines
    raw = String(line)
    trimmed = strip(raw)

    # Inside a fenced block under `## Signatures`
    if in_fence
      if startswith(trimmed, "```")
        in_fence = false
        lang = lowercase(strip(fence_lang))
        if lang == "signature"
          lbl = isempty(current_sig_label) ? "Default" : current_sig_label
          push!(profile.signatures, _parse_drawn_signature_block(lbl, fence_lines))
        elseif lang == "pdf-signature"
          lbl = isempty(current_sig_label) ? "Signature" : current_sig_label
          push!(profile.signatures, _parse_pdf_signature_block(lbl, fence_lines))
        else
          # Preserve unknown fenced block inside extra
          isempty(current_sig_label) || push!(profile.extra, "### " * current_sig_label)
          push!(profile.extra, fence_header)
          append!(profile.extra, fence_lines)
          push!(profile.extra, raw)
        end
        current_sig_label = ""
        fence_lang = ""
        fence_header = ""
        empty!(fence_lines)
      else
        push!(fence_lines, raw)
      end
      continue
    end

    # Track fenced blocks inside `:extra` so `##` inside code doesn't end the section
    if section == :extra
      if startswith(trimmed, "```")
        in_extra_fence = !in_extra_fence
        push!(profile.extra, raw)
        continue
      end
      if in_extra_fence
        push!(profile.extra, raw)
        continue
      end
    end

    # Top-level section headers (`## ...`)
    if startswith(raw, "## ")
      heading = lowercase(strip(raw[4:end]))
      if heading == "autofill"
        section = :autofill
        continue
      elseif heading == "signatures"
        section = :signatures
        current_sig_label = ""
        continue
      else
        section = :extra
        push!(profile.extra, raw)
        continue
      end
    end

    if section == :preamble
      isempty(trimmed) && continue
      lowercase(trimmed) == "# pdf profile" && continue
      push!(profile.extra, raw)
    elseif section == :autofill
      isempty(trimmed) && continue
      startswith(trimmed, ">") && continue
      if startswith(trimmed, "#")
        push!(profile.extra, raw)
        continue
      end
      parsed = _parse_kv(raw)
      if parsed !== nothing
        k, v = parsed
        profile.fields[k] = v
        k in profile.field_order || push!(profile.field_order, k)
      else
        push!(profile.extra, raw)
      end
    elseif section == :signatures
      if startswith(raw, "### ")
        current_sig_label = String(strip(raw[5:end]))
      elseif startswith(trimmed, "```")
        in_fence = true
        fence_header = raw
        fence_lang = String(match(r"^\s*(\S*)", trimmed[4:end])[1])
        empty!(fence_lines)
      elseif !isempty(trimmed)
        push!(profile.extra, raw)
      end
    else # :extra
      push!(profile.extra, raw)
    end
  end

  # Flush unclosed fence if file ended mid-block
  if in_fence
    lang = lowercase(strip(fence_lang))
    if lang == "signature"
      lbl = isempty(current_sig_label) ? "Default" : current_sig_label
      push!(profile.signatures, _parse_drawn_signature_block(lbl, fence_lines))
    elseif lang == "pdf-signature"
      lbl = isempty(current_sig_label) ? "Signature" : current_sig_label
      push!(profile.signatures, _parse_pdf_signature_block(lbl, fence_lines))
    else
      isempty(current_sig_label) || push!(profile.extra, "### " * current_sig_label)
      push!(profile.extra, fence_header)
      append!(profile.extra, fence_lines)
    end
  end

  profile.extra = _trim_blank_edges(profile.extra)
  profile
end

"""
Format `profile` as a clean human-editable Markdown `pdf-profile.md` document.
"""
function format_profile(profile::PDFProfile)::String
  io = IOBuffer()
  println(io, "# PDF Profile")

  # Emit ordered autofill fields plus any extra keys added directly to `profile.fields`
  ordered_keys = String[]
  seen = Set{String}()
  for k in profile.field_order
    if haskey(profile.fields, k) && !(k in seen)
      push!(ordered_keys, k)
      push!(seen, k)
    end
  end
  for k in sort!(collect(keys(profile.fields)))
    if !(k in seen)
      push!(ordered_keys, k)
      push!(seen, k)
    end
  end

  println(io)
  println(io, "## Autofill")
  println(io)
  println(io, "> Type your details after each colon. **Fill with Profile** uses these values to autofill matching PDF form fields (leave any line blank to skip it).")
  println(io)
  for k in ordered_keys
    v = profile.fields[k]
    if isempty(v)
      println(io, "- ", k, ":")
    else
      println(io, "- ", k, ": ", v)
    end
  end

  if !isempty(profile.signatures)
    println(io)
    println(io, "## Signatures")
    for s in profile.signatures
      lbl = isempty(strip(s.label)) ? "Default" : String(strip(s.label))
      println(io)
      println(io, "### ", lbl)
      if s.kind == :drawn
        println(io, "```signature")
        written_lines = Signatures.written(s.signature)
        for line in written_lines
          println(io, line)
        end
        col = String(strip(s.color))
        if !isempty(col) && lowercase(col) != lowercase(DEFAULT_SIG_COLOR) &&
           !any(l -> Signatures.said("color", l) !== nothing, written_lines)
          println(io, "color: ", col)
        end
        println(io, "```")
      elseif s.kind == :image
        println(io, "```pdf-signature")
        println(io, "kind: image")
        println(io, "path: ", s.image_path)
        println(io, "```")
      else # :typed (or fallback)
        println(io, "```pdf-signature")
        println(io, "kind: typed")
        println(io, "text: ", s.text)
        isempty(strip(s.font)) || println(io, "font: ", s.font)
        isempty(strip(s.color)) || println(io, "color: ", s.color)
        println(io, "```")
      end
    end
  end

  extra = _trim_blank_edges(profile.extra)
  if !isempty(extra)
    println(io)
    for line in extra
      println(io, line)
    end
  end

  String(take!(io))
end

"Load `PDFProfile` from `path`, returning an empty `PDFProfile()` if the file does not exist."
function load_profile(path::AbstractString=default_profile_path())::PDFProfile
  isfile(path) || return PDFProfile()
  parse_profile(read(path, String))
end

"Save `profile` atomically to `path`, creating parent directories as needed. Returns `path`."
function save_profile(path::AbstractString, profile::PDFProfile)::String
  abs_path = abspath(String(path))
  dir = dirname(abs_path)
  isempty(dir) || mkpath(dir)
  tmp = joinpath(dir, ".pdf-profile.$(getpid()).$(time_ns()).tmp")
  try
    write(tmp, format_profile(profile))
    mv(tmp, abs_path; force=true)
  catch
    isfile(tmp) && rm(tmp; force=true)
    rethrow()
  end
  String(path)
end

save_profile(profile::PDFProfile)::String = save_profile(default_profile_path(), profile)

"""
Add or replace a saved signature in `profile` (matching existing signatures by
case-insensitive trimmed `label`). Returns the stored copy.
"""
function add_signature!(profile::PDFProfile, sig::SavedSignature)::SavedSignature
  copy_sig = deepcopy(sig)
  if isempty(strip(copy_sig.label))
    if isempty(profile.signatures)
      copy_sig.label = "Default"
    else
      used = Set(lowercase(strip(s.label)) for s in profile.signatures)
      n = 1
      while "signature $(n)" in used
        n += 1
      end
      copy_sig.label = "Signature $(n)"
    end
  else
    copy_sig.label = String(strip(copy_sig.label))
  end
  target = lowercase(copy_sig.label)
  idx = findfirst(s -> lowercase(strip(s.label)) == target, profile.signatures)
  if idx !== nothing
    profile.signatures[idx] = copy_sig
  else
    push!(profile.signatures, copy_sig)
  end
  copy_sig
end

"""
Delete the signature matching `label` (exact match first, then case-insensitive).
Returns `true` if removed, `false` otherwise.
"""
function delete_signature!(profile::PDFProfile, label::AbstractString)::Bool
  raw = String(label)
  idx = findfirst(s -> s.label == raw, profile.signatures)
  if idx === nothing
    low = lowercase(strip(raw))
    idx = findfirst(s -> lowercase(strip(s.label)) == low, profile.signatures)
  end
  idx === nothing && return false
  deleteat!(profile.signatures, idx)
  true
end

"""
Compute the tight bounding box `(xmin, ymin, xmax, ymax)` of all drawn stroke
points in signature-pad coordinates, or `nothing` if no points exist.
"""
function signature_stroke_bounds(sig::SavedSignature)::Union{Nothing,NTuple{4,Float64}}
  sig.kind == :drawn || return nothing
  xmin = Inf; ymin = Inf; xmax = -Inf; ymax = -Inf
  found = false
  for stroke in sig.signature.strokes
    for (px, py) in stroke
      fx, fy = Float64(px), Float64(py)
      (isfinite(fx) && isfinite(fy)) || continue
      found = true
      fx < xmin && (xmin = fx)
      fy < ymin && (ymin = fy)
      fx > xmax && (xmax = fx)
      fy > ymax && (ymax = fy)
    end
  end
  found ? (xmin, ymin, xmax, ymax) : nothing
end

"""
Natural PDF bounding box size `(width_pt, height_pt)` tightly fitted to `sig`'s
actual stroke aspect ratio (rather than the full 420×130 drawing pad).
"""
function signature_natural_size(sig::SavedSignature;
                                base_height::Float64=56.0,
                                pad_pt::Float64=4.0)::Tuple{Float64,Float64}
  if sig.kind == :drawn
    b = signature_stroke_bounds(sig)
    if b !== nothing
      xmin, ymin, xmax, ymax = b
      bw = max(xmax - xmin, 6.0)
      bh = max(ymax - ymin, 6.0)
      scale = base_height / Float64(Signatures.TALL)
      # Keep very small initials legible while capping wide full-name signatures
      max_dim = max(bw * scale, bh * scale)
      if max_dim < 28.0
        scale = 28.0 / max(bw, bh)
      end
      if bw * scale > 220.0
        scale = 220.0 / bw
      end
      if bh * scale > 72.0
        scale = min(scale, 72.0 / bh)
      end
      return (bw * scale + 2.0 * pad_pt, bh * scale + 2.0 * pad_pt)
    end
    return (120.0, 44.0)
  elseif sig.kind == :typed
    w = clamp(length(strip(sig.text)) * 11.5 + 18.0, 56.0, 220.0)
    return (w, 34.0)
  else
    return (140.0, 48.0)
  end
end

"""
Transform a drawn `SavedSignature` into PDF page coordinates fitting cleanly
inside `rect` while preserving aspect ratio (cropped tightly to the signature's
actual strokes rather than the full 420×130 input pad).
"""
function signature_strokes_in_rect(sig::SavedSignature, rect::PDFDoc.Rect)::Vector{Vector{NTuple{2,Float64}}}
  sig.kind == :drawn || return Vector{NTuple{2,Float64}}[]
  isempty(sig.signature.strokes) && return Vector{NTuple{2,Float64}}[]
  r = PDFDoc.normalize_rect(rect)
  isempty(r) && return Vector{NTuple{2,Float64}}[]

  b = signature_stroke_bounds(sig)
  b === nothing && return Vector{NTuple{2,Float64}}[]
  xmin, ymin, xmax, ymax = b
  box_w = max(xmax - xmin, 1.0)
  box_h = max(ymax - ymin, 1.0)
  scale = min(r.w / box_w, r.h / box_h)
  sw = box_w * scale
  sh = box_h * scale
  ox = r.x + (r.w - sw) / 2.0
  oy = r.y + (r.h - sh) / 2.0

  out = Vector{NTuple{2,Float64}}[]
  sizehint!(out, length(sig.signature.strokes))
  for stroke in sig.signature.strokes
    isempty(stroke) && continue
    pts = NTuple{2,Float64}[]
    sizehint!(pts, length(stroke))
    for (px, py) in stroke
      push!(pts, (ox + (Float64(px) - xmin) * scale, oy + (ymax - Float64(py)) * scale))
    end
    push!(out, pts)
  end
  out
end

# ---------------------------------------------------------------------------
# Smart Autofill Matching (`match_profile`, `fill_from_profile!`)
# ---------------------------------------------------------------------------

const _XFA_BOILERPLATE = Set{String}([
  "topmostsubform", "subform", "form", "page", "section", "body", "header", "footer",
  "fieldset", "group", "row", "col", "column", "panel", "container", "wrapper",
])

const _FIELD_PREFIX_NOISE = Set{String}([
  "txt", "fld", "field", "tb", "tf", "input", "inp", "edt", "edit", "box", "val",
])

const _OWNER_PREFIXES = Set{String}([
  "your", "applicant", "contact", "customer", "client", "signer", "member",
  "user", "person", "personal", "primary", "home", "work", "daytime", "residential",
  "mailing", "postal", "current", "my",
])

const _THIRD_PARTY_TOKENS = Set{String}([
  "witness", "emergency", "spouse", "partner", "parent", "guardian",
  "referee", "reference", "landlord", "doctor", "physician", "beneficiary",
  "guarantor", "coapplicant", "joint", "secondary", "next", "kin",
])

const _NON_TODAY_DATE_TOKENS = Set{String}([
  "birth", "dob", "born", "birthday", "birthdate",
  "expiry", "expire", "expires", "expiration", "exp",
  "start", "begin", "commence", "commencement",
  "end", "finish", "termination", "due", "deadline",
  "issue", "issued", "effective", "hire", "hired",
  "graduation", "invoice", "purchase", "delivery",
  "arrival", "departure", "appointment", "from", "to", "until",
])

const _DATE_SUBJECT_TOKENS = Set{String}([
  "date", "dated", "today", "todays", "dob", "birth", "birthday", "birthdate",
  "expiry", "expire", "expires", "expiration", "exp", "day", "month", "year",
])

const _SYNONYMS = Dict{String,Symbol}(
  # first_name
  "first_name" => :first_name, "firstname" => :first_name,
  "given_name" => :first_name, "givenname" => :first_name,
  "forename" => :first_name, "first" => :first_name,
  # last_name
  "last_name" => :last_name, "lastname" => :last_name,
  "surname" => :last_name, "family_name" => :last_name,
  "familyname" => :last_name, "last" => :last_name,
  # initials
  "initials" => :initials, "initial" => :initials,
  # name
  "name" => :name, "full_name" => :name, "fullname" => :name,
  "your_name" => :name, "applicant_name" => :name, "applicant" => :name,
  "printed_name" => :name, "print_name" => :name, "signer_name" => :name,
  "contact_name" => :name, "customer_name" => :name, "client_name" => :name,
  "member_name" => :name, "employee_name" => :name, "cardholder_name" => :name,
  "name_in_full" => :name,
  # email
  "email" => :email, "e_mail" => :email, "email_address" => :email,
  "e_mail_address" => :email, "emailaddress" => :email, "mail" => :email,
  "contact_email" => :email, "work_email" => :email, "personal_email" => :email,
  # phone
  "phone" => :phone, "phone_number" => :phone, "phonenumber" => :phone,
  "phone_no" => :phone, "telephone" => :phone, "telephone_number" => :phone,
  "tel" => :phone, "mobile" => :phone, "mobile_number" => :phone,
  "mobile_phone" => :phone, "cell" => :phone, "cell_phone" => :phone,
  "contact_number" => :phone, "contact_phone" => :phone, "daytime_phone" => :phone,
  # address
  "address" => :address, "street" => :address, "street_address" => :address,
  "streetaddress" => :address, "residential_address" => :address,
  "mailing_address" => :address, "postal_address" => :address,
  "home_address" => :address, "address_line_1" => :address,
  "address_1" => :address, "addr1" => :address, "addr_1" => :address,
  "street_line_1" => :address,
  # city
  "city" => :city, "suburb" => :city, "town" => :city,
  "city_suburb" => :city, "city_town" => :city, "locality" => :city,
  # state
  "state" => :state, "province" => :state, "territory" => :state,
  "region" => :state, "state_province" => :state, "state_territory" => :state,
  # postcode
  "postcode" => :postcode, "post_code" => :postcode, "zip" => :postcode,
  "zip_code" => :postcode, "zipcode" => :postcode, "postal_code" => :postcode,
  "postalcode" => :postcode, "post" => :postcode,
  # country
  "country" => :country, "nation" => :country, "country_region" => :country,
  # company
  "company" => :company, "company_name" => :company,
  "organization" => :company, "organisation" => :company,
  "organization_name" => :company, "organisation_name" => :company,
  "business" => :company, "business_name" => :company,
  "employer" => :company, "employer_name" => :company,
  "firm" => :company, "firm_name" => :company,
  # dob (never filled with today; only from explicit profile entry)
  "dob" => :dob, "date_of_birth" => :dob, "birth_date" => :dob,
  "birthdate" => :dob, "birthday" => :dob,
  # today's date
  "date" => :today, "today" => :today, "todays_date" => :today,
  "date_signed" => :today, "sig_date" => :today, "signature_date" => :today,
  "signed_date" => :today, "current_date" => :today,
  "signing_date" => :today, "application_date" => :today, "dated" => :today,
)

function _is_boilerplate_segment(seg::AbstractString)::Bool
  s = lowercase(replace(String(seg), r"^#" => "", r"\[\d+\]$" => ""))
  s = replace(s, r"\d+$" => "")
  isempty(s) || s in _XFA_BOILERPLATE || s == "p"
end

function _tokenize_segment(raw::AbstractString)::Vector{String}
  s = strip(String(raw))
  isempty(s) && return String[]
  # Strip trailing bracket indices and parenthetical format hints like `(YYYY-MM-DD)`
  s = replace(s, r"\[\d+\]" => "")
  s = replace(s, r"\([^)]*\)" => " ")
  # Normalize possessives like `Applicant's` -> `Applicant`, `Today's` -> `Todays`
  s = replace(s, r"(?i)\btoday['’]s\b" => "todays")
  s = replace(s, r"['’]s\b" => "")
  # Split camelCase / PascalCase / acronym boundaries: `firstName` -> `first Name`, `taxID` -> `tax ID`, `PDFName` -> `PDF Name`
  s = replace(s, r"([a-z0-9])([A-Z])" => s"\1 \2")
  s = replace(s, r"([A-Z]+)([A-Z][a-z])" => s"\1 \2")
  # Replace punctuation / separators with spaces
  s = replace(s, r"[^A-Za-z0-9]+" => " ")
  tokens = String[lowercase(String(t)) for t in split(s) if !isempty(t)]
  while length(tokens) > 1 && tokens[1] in _FIELD_PREFIX_NOISE
    popfirst!(tokens)
  end
  tokens
end

"""
Return `(leaf_tokens, context_tokens)` for a field identifier or human label.
For hierarchical dot-separated AcroForm/XFA names (e.g. `topmostSubform[0].Witness[0].Name[0]`),
`leaf_tokens` are the tokens of the final non-boilerplate segment, while `context_tokens`
include tokens across ALL non-boilerplate segments so negative guards (`witness`, `spouse`,
`expiry`, etc.) are preserved across the hierarchy.
"""
function _extract_field_tokens(raw::AbstractString)::Tuple{Vector{String},Vector{String}}
  s = strip(String(raw))
  isempty(s) && return (String[], String[])

  if occursin('.', s) && !occursin(' ', s)
    parts = split(s, '.')
    cleaned_parts = String[]
    for part in parts
      p = replace(String(part), r"\[\d+\]$" => "", r"^#" => "")
      _is_boilerplate_segment(p) || push!(cleaned_parts, p)
    end
    if !isempty(cleaned_parts)
      leaf = _tokenize_segment(cleaned_parts[end])
      ctx = String[]
      for cp in cleaned_parts
        append!(ctx, _tokenize_segment(cp))
      end
      return (leaf, ctx)
    else
      fallback = _tokenize_segment(replace(String(parts[end]), r"\[\d+\]$" => "", r"^#" => ""))
      return (fallback, fallback)
    end
  end

  toks = _tokenize_segment(s)
  (toks, toks)
end

"Split an identifier or human label into normalized lowercase tokens."
_tokenize_field_text(raw::AbstractString)::Vector{String} = _extract_field_tokens(raw)[1]

function _norm_key(raw::AbstractString)::String
  join(_tokenize_field_text(raw), "_")
end

function _build_profile_lookup(profile::PDFProfile)::Dict{String,String}
  lookup = Dict{String,String}()
  ordered_raw = Pair{String,String}[]
  seen = Set{String}()

  # Process in deterministic `field_order` first, then sorted remaining keys
  for k in profile.field_order
    haskey(profile.fields, k) || continue
    k in seen && continue
    push!(seen, k)
    val = String(strip(profile.fields[k]))
    isempty(val) && continue
    nk = _norm_key(k)
    isempty(nk) && continue
    lookup[nk] = val
    push!(ordered_raw, nk => val)
  end
  for k in sort!(collect(keys(profile.fields)))
    k in seen && continue
    val = String(strip(profile.fields[k]))
    isempty(val) && continue
    nk = _norm_key(k)
    isempty(nk) && continue
    lookup[nk] = val
    push!(ordered_raw, nk => val)
  end

  # Canonicalize synonymous profile keys (e.g. `full_name` -> `name`, `zip` -> `postcode`)
  # without overwriting explicit canonical keys.
  for (nk, val) in ordered_raw
    compact = replace(nk, "_" => "")
    canon = get(_SYNONYMS, nk, get(_SYNONYMS, compact, nothing))
    if canon !== nothing && canon !== :today
      ckey = String(canon)
      haskey(lookup, ckey) || (lookup[ckey] = val)
    end
  end

  # Derive `first_name`, `last_name`, `initials` from `name` when absent
  full = get(lookup, "name", "")
  if !isempty(full)
    words = [String(w) for w in split(full) if !isempty(w)]
    if !isempty(words)
      haskey(lookup, "first_name") || (lookup["first_name"] = words[1])
      if length(words) >= 2 && !haskey(lookup, "last_name")
        lookup["last_name"] = words[end]
      end
      if !haskey(lookup, "initials")
        lookup["initials"] = join(uppercase(string(first(w))) for w in words)
      end
    end
  end
  lookup
end

function _format_today(today::Date, lookup::Dict{String,String})::String
  fmt = get(lookup, "date_format", "yyyy-mm-dd")
  isempty(strip(fmt)) && (fmt = "yyyy-mm-dd")
  try
    Dates.format(today, fmt)
  catch
    Dates.format(today, "yyyy-mm-dd")
  end
end

_has_third_party_guard(tokens::Vector{String})::Bool =
  any(t -> t in _THIRD_PARTY_TOKENS, tokens)

_has_non_today_date_guard(tokens::Vector{String})::Bool =
  any(t -> t in _NON_TODAY_DATE_TOKENS, tokens) &&
  any(t -> t in _DATE_SUBJECT_TOKENS, tokens)

function _resolve_tokens(leaf_tokens::Vector{String},
                         context_tokens::Vector{String},
                         lookup::Dict{String,String},
                         today::Date)::Union{Nothing,Symbol,String}
  isempty(leaf_tokens) && isempty(context_tokens) && return nothing

  ctx_key = join(context_tokens, "_")
  ctx_compact = join(context_tokens, "")
  leaf_key = join(leaf_tokens, "_")
  leaf_compact = join(leaf_tokens, "")

  # 1. Exact normalized match on full context key against user profile keys
  #    (supports `abn`, `tax_id`, `dob`, and explicit custom keys like `witness_name`)
  if !isempty(ctx_key) && ctx_key != "date_format" && haskey(lookup, ctx_key)
    return lookup[ctx_key]
  end
  if !isempty(ctx_compact) && ctx_compact != "dateformat" && haskey(lookup, ctx_compact)
    return lookup[ctx_compact]
  end

  # 2. Third-party negative guard across full hierarchy/context (witness, spouse, emergency, etc.)
  if _has_third_party_guard(context_tokens)
    return :blocked
  end

  # 3. Handle DOB explicitly before general non-today date guard: fill from profile if present,
  #    otherwise return `:blocked` so a DOB field never falls back to a generic `"Date"` label.
  ctx_syn = get(_SYNONYMS, ctx_key, get(_SYNONYMS, ctx_compact, nothing))
  leaf_syn = get(_SYNONYMS, leaf_key, get(_SYNONYMS, leaf_compact, nothing))
  if ctx_syn === :dob || leaf_syn === :dob
    for dk in ("dob", "date_of_birth", "birth_date", "birthdate")
      haskey(lookup, dk) && return lookup[dk]
    end
    return :blocked
  end

  # 4. Non-today date guard across full hierarchy/context (`expiry.date`, `start_date`, `Expiry / Date`, etc.)
  if _has_non_today_date_guard(context_tokens)
    return :blocked
  end

  # 5. Exact normalized match on leaf key against user profile keys (safe now that guards passed)
  if !isempty(leaf_key) && leaf_key != "date_format" && haskey(lookup, leaf_key)
    return lookup[leaf_key]
  end
  if !isempty(leaf_compact) && leaf_compact != "dateformat" && haskey(lookup, leaf_compact)
    return lookup[leaf_compact]
  end

  # 6. Synonym lookup (full context first, then leaf, then stripping a single leading owner qualifier)
  target = ctx_syn !== nothing ? ctx_syn : leaf_syn

  if target === nothing && length(leaf_tokens) >= 2 && leaf_tokens[1] in _OWNER_PREFIXES
    sub = leaf_tokens[2:end]
    sub_key = join(sub, "_")
    if sub_key != "date_format" && haskey(lookup, sub_key)
      return lookup[sub_key]
    end
    target = get(_SYNONYMS, sub_key, get(_SYNONYMS, join(sub, ""), nothing))
  end

  if target === nothing && length(context_tokens) >= 2 && context_tokens[1] in _OWNER_PREFIXES
    sub = context_tokens[2:end]
    sub_key = join(sub, "_")
    if sub_key != "date_format" && haskey(lookup, sub_key)
      return lookup[sub_key]
    end
    target = get(_SYNONYMS, sub_key, get(_SYNONYMS, join(sub, ""), nothing))
  end

  target === nothing && return nothing

  if target === :today
    return _format_today(today, lookup)
  elseif target === :dob
    for dk in ("dob", "date_of_birth", "birth_date", "birthdate")
      haskey(lookup, dk) && return lookup[dk]
    end
    return :blocked
  else
    tkey = String(target)
    return get(lookup, tkey, nothing)
  end
end

function _match_choice_option(val::String, options::Vector{String})::Union{Nothing,String}
  isempty(options) && return val
  lv = lowercase(strip(val))
  for opt in options
    lowercase(strip(opt)) == lv && return opt
  end
  nothing
end

function _resolve_raw_text(raw::AbstractString, lookup::Dict{String,String}, today::Date)::Union{Nothing,Symbol,String}
  isempty(strip(raw)) && return nothing
  leaf, ctx = _extract_field_tokens(raw)
  res = _resolve_tokens(leaf, ctx, lookup, today)
  res === :blocked && return :blocked
  res !== nothing && return res

  # Handle slash-separated human labels like `Post Code / ZIP` or `City / Suburb`
  # after stripping parenthetical format hints like `(DD/MM/YYYY)`.
  # Note: negative guards on the full label already returned `:blocked` above,
  # so `Emergency Contact / Phone` and `Witness / Date` never split to match `Phone`/`Date`.
  cleaned = replace(String(raw), r"\([^)]*\)" => " ")
  if occursin('/', cleaned)
    for part in split(cleaned, '/')
      pt = strip(part)
      isempty(pt) && continue
      p_leaf, p_ctx = _extract_field_tokens(pt)
      res = _resolve_tokens(p_leaf, p_ctx, lookup, today)
      res === :blocked && return :blocked
      res !== nothing && return res
    end
  end
  nothing
end

"""
Match fillable form fields in `fields` against `profile` (and `today` for signing
date fields). Returns a list of `field_id => value` pairs (falling back to
`field.name` when `field.id` is empty).

Skips read-only fields, non-text/choice fields (`:checkbox`, `:radio`, `:signature`,
`:button`), and already-populated fields unless `overwrite=true`.
"""
function match_profile(fields::AbstractVector{PDFDoc.FormField},
                       profile::PDFProfile;
                       today::Date=Dates.today(),
                       overwrite::Bool=false)::Vector{Pair{String,String}}
  lookup = _build_profile_lookup(profile)
  out = Pair{String,String}[]

  for f in fields
    f.read_only && continue
    (f.kind == :text || f.kind == :choice) || continue
    (!overwrite && !isempty(strip(f.value))) && continue

    fid = isempty(f.id) ? f.name : f.id
    isempty(fid) && continue

    # Match against `name` first, then `label` (helpful for opaque XFA names like `f1_01`),
    # while honoring negative guards (`:blocked`) from `name` without falling back to `label`.
    matched::Union{Nothing,Symbol,String} = nothing
    if !isempty(f.name)
      matched = _resolve_raw_text(f.name, lookup, today)
    end
    matched === :blocked && continue
    if matched === nothing && !isempty(f.label)
      matched = _resolve_raw_text(f.label, lookup, today)
    end
    (matched === nothing || matched === :blocked) && continue

    val = matched::String
    if f.kind == :choice
      cval = _match_choice_option(val, f.options)
      cval === nothing && continue
      val = cval
    end

    push!(out, fid => val)
  end

  out
end

"""
Autofill matching fields on `state` from `profile` inside a single undoable
`PDFCmd.batch!(state, "Fill from Profile")`. Returns the vector of filled field IDs.
"""
function fill_from_profile!(state::PDFCmd.EditState,
                            profile::PDFProfile;
                            today::Date=Dates.today(),
                            overwrite::Bool=false)::Vector{String}
  pairs = match_profile(state.doc.fields, profile; today=today, overwrite=overwrite)
  isempty(pairs) && return String[]
  filled = String[]
  PDFCmd.batch!(state, "Fill from Profile") do
    for (fid, val) in pairs
      if PDFCmd.set_field!(state, fid, val)
        push!(filled, fid)
      end
    end
  end
  filled
end

# ---------------------------------------------------------------------------
# Flat-Form Blank & Checkbox Detection
# ---------------------------------------------------------------------------

struct _HSeg
  x1::Float64
  x2::Float64
  y::Float64
end

struct _VSeg
  x::Float64
  y1::Float64
  y2::Float64
end

struct _ViewSpan
  rect::PDFDoc.Rect
  text::String
end

function _overlap_area(a::PDFDoc.Rect, b::PDFDoc.Rect)::Float64
  x1 = max(a.x, b.x)
  y1 = max(a.y, b.y)
  x2 = min(a.x + a.w, b.x + b.w)
  y2 = min(a.y + a.h, b.y + b.h)
  (x2 > x1 && y2 > y1) ? (x2 - x1) * (y2 - y1) : 0.0
end

function _horiz_overlap(ax1::Float64, ax2::Float64, bx1::Float64, bx2::Float64)::Float64
  max(0.0, min(ax2, bx2) - max(ax1, bx1))
end

function _clean_label(s::AbstractString)::String
  t = strip(String(s))
  t = replace(t, r"[\s:_•·*]+$" => "")
  String(strip(t))
end

function _slugify_label(label::AbstractString)::String
  tokens = _tokenize_field_text(label)
  join(tokens, "_")
end

function _dedup_hsegs(segs::Vector{_HSeg}, tol::Float64=0.75)::Vector{_HSeg}
  isempty(segs) && return segs
  sorted = sort(segs, by = s -> (s.y, s.x1, s.x2))
  out = _HSeg[]
  for s in sorted
    dup = false
    for idx in length(out):-1:1
      o = out[idx]
      (s.y - o.y) > tol && break
      if abs(o.x1 - s.x1) <= tol && abs(o.x2 - s.x2) <= tol
        dup = true
        break
      end
    end
    dup || push!(out, s)
  end
  out
end

function _dedup_vsegs(segs::Vector{_VSeg}, tol::Float64=0.75)::Vector{_VSeg}
  isempty(segs) && return segs
  sorted = sort(segs, by = s -> (s.x, s.y1, s.y2))
  out = _VSeg[]
  for s in sorted
    dup = false
    for idx in length(out):-1:1
      o = out[idx]
      (s.x - o.x) > tol && break
      if abs(o.y1 - s.y1) <= tol && abs(o.y2 - s.y2) <= tol
        dup = true
        break
      end
    end
    dup || push!(out, s)
  end
  out
end

function _merge_collinear_hsegs(segs::Vector{_HSeg}; y_tol::Float64=1.5, gap_tol::Float64=3.0)::Vector{_HSeg}
  isempty(segs) && return _HSeg[]
  sorted = sort(segs, by = s -> (s.y, s.x1))
  merged = _HSeg[]

  # Cluster segments within `y_tol`, then sweep-merge along x within `gap_tol`
  i = 1
  n = length(sorted)
  while i <= n
    base_y = sorted[i].y
    j = i + 1
    while j <= n && (sorted[j].y - base_y) <= y_tol
      j += 1
    end
    band = sort(sorted[i:j-1], by = s -> (s.x1, s.x2))
    cur_x1 = band[1].x1
    cur_x2 = band[1].x2
    cur_ysum = band[1].y * max(1.0, band[1].x2 - band[1].x1)
    cur_wsum = max(1.0, band[1].x2 - band[1].x1)
    for k in 2:length(band)
      s = band[k]
      if s.x1 <= cur_x2 + gap_tol
        cur_x2 = max(cur_x2, s.x2)
        w = max(1.0, s.x2 - s.x1)
        cur_ysum += s.y * w
        cur_wsum += w
      else
        push!(merged, _HSeg(cur_x1, cur_x2, cur_ysum / cur_wsum))
        cur_x1 = s.x1
        cur_x2 = s.x2
        w = max(1.0, s.x2 - s.x1)
        cur_ysum = s.y * w
        cur_wsum = w
      end
    end
    push!(merged, _HSeg(cur_x1, cur_x2, cur_ysum / cur_wsum))
    i = j
  end
  merged
end

function _detect_checkbox_rects(hsegs::Vector{_HSeg},
                                vsegs::Vector{_VSeg},
                                view_spans::Vector{_ViewSpan})::Vector{PDFDoc.Rect}
  tol = 2.0
  # Only short horizontal & vertical segments can form standalone checkbox squares
  short_h = _dedup_hsegs([s for s in hsegs if 6.5 <= (s.x2 - s.x1) <= 23.0])
  short_v = _dedup_vsegs([s for s in vsegs if 6.5 <= (s.y2 - s.y1) <= 23.0])

  candidates = PDFDoc.Rect[]
  nh = length(short_h)
  for i in 1:nh
    top = short_h[i]
    for j in (i + 1):nh
      bot = short_h[j]
      h = bot.y - top.y
      h < 7.0 && continue
      h > 22.0 && break  # sorted by y
      (abs(top.x1 - bot.x1) <= tol && abs(top.x2 - bot.x2) <= tol) || continue
      x1 = 0.5 * (top.x1 + bot.x1)
      x2 = 0.5 * (top.x2 + bot.x2)
      w = x2 - x1
      (7.0 <= w <= 22.0) || continue
      aspect = w / h
      (0.75 <= aspect <= 1.33) || continue

      has_left = any(v -> abs(v.x - x1) <= tol && abs(v.y1 - top.y) <= tol && abs(v.y2 - bot.y) <= tol, short_v)
      has_left || continue
      has_right = any(v -> abs(v.x - x2) <= tol && abs(v.y1 - top.y) <= tol && abs(v.y2 - bot.y) <= tol, short_v)
      has_right || continue

      sq = PDFDoc.Rect(x1, top.y, w, h)

      # Skip squares containing text inside them
      sq_area = w * h
      has_text = any(sp -> !isempty(strip(sp.text)) && (_overlap_area(sq, sp.rect) / sq_area > 0.25), view_spans)
      has_text && continue

      # Deduplicate overlapping squares
      dup = any(prev -> _overlap_area(prev, sq) / min(prev.w * prev.h, sq_area) > 0.5, candidates)
      dup || push!(candidates, sq)
    end
  end
  candidates
end

function _infer_checkbox_label(sq::PDFDoc.Rect, view_spans::Vector{_ViewSpan})::String
  sq_cy = sq.y + sq.h / 2.0
  best_right_gap = Inf
  best_right = ""
  best_left_gap = Inf
  best_left = ""

  for sp in view_spans
    txt = _clean_label(sp.text)
    isempty(txt) && continue
    r = sp.rect
    sp_cy = r.y + r.h / 2.0
    # Must be on the same visual row
    same_row = abs(sp_cy - sq_cy) <= max(sq.h, r.h) * 0.8 + 4.0
    same_row || continue

    right_gap = r.x - (sq.x + sq.w)
    if -2.0 <= right_gap <= 120.0 && right_gap < best_right_gap
      best_right_gap = right_gap
      best_right = txt
    end

    left_gap = sq.x - (r.x + r.w)
    if -2.0 <= left_gap <= 120.0 && left_gap < best_left_gap
      best_left_gap = left_gap
      best_left = txt
    end
  end

  if !isempty(best_right) && (best_right_gap <= 40.0 || best_right_gap <= best_left_gap)
    return best_right
  elseif !isempty(best_left)
    return best_left
  elseif !isempty(best_right)
    return best_right
  end
  ""
end

function _infer_baseline_label(rect::PDFDoc.Rect,
                               baseline_y::Float64,
                               view_spans::Vector{_ViewSpan})::String
  # 1. Nearest text span immediately to the left on the same visual row (within ~120pt)
  left_candidates = Tuple{Float64,_ViewSpan}[]
  for sp in view_spans
    isempty(strip(sp.text)) && continue
    r = sp.rect
    sp_bot = r.y + r.h
    sp_cy = r.y + r.h / 2.0
    rect_cy = rect.y + rect.h / 2.0
    same_row = (r.y <= baseline_y + 4.0 && sp_bot >= rect.y - 4.0) &&
               (abs(sp_bot - baseline_y) <= 12.0 || abs(sp_cy - rect_cy) <= max(rect.h, r.h) * 0.8 + 4.0)
    same_row || continue
    gap = rect.x - (r.x + r.w)
    if -4.0 <= gap <= 120.0
      push!(left_candidates, (gap, sp))
    end
  end

  if !isempty(left_candidates)
    sort!(left_candidates, by = first)
    anchor = left_candidates[1][2]
    # Join adjacent word spans on the same row directly to the left of `anchor`
    chain = _ViewSpan[anchor]
    cur = anchor
    while true
      best_prev = nothing
      best_gap = 10.0
      for (_, sp) in left_candidates
        sp === cur && continue
        any(c -> c === sp, chain) && continue
        gap = cur.rect.x - (sp.rect.x + sp.rect.w)
        if -2.0 <= gap <= best_gap && abs((sp.rect.y + sp.rect.h) - (cur.rect.y + cur.rect.h)) <= 5.0
          best_gap = gap
          best_prev = sp
        end
      end
      best_prev === nothing && break
      pushfirst!(chain, best_prev)
      cur = best_prev
    end
    joined = join((strip(sp.text) for sp in chain), " ")
    lbl = _clean_label(joined)
    isempty(lbl) || return lbl
  end

  # 2. Nearest text span immediately above (within ~22pt of field top)
  best_score = Inf
  best_above = ""
  for sp in view_spans
    txt = _clean_label(sp.text)
    isempty(txt) && continue
    r = sp.rect
    sp_bot = r.y + r.h
    v_gap = rect.y - sp_bot
    (-4.0 <= v_gap <= 22.0) || continue
    # Horizontally aligned with the field baseline
    ov = _horiz_overlap(r.x, r.x + r.w, rect.x - 10.0, rect.x + rect.w)
    (ov > 0.0 || abs(r.x - rect.x) <= 14.0) || continue
    score = abs(v_gap) + 0.15 * abs(r.x - rect.x)
    if score < best_score
      best_score = score
      best_above = txt
    end
  end
  best_above
end

"""
Detect blank text baselines and checkbox squares on a flat (non-AcroForm) PDF page
from extracted vector `lines` (in top-left displayed view points, matching
`files/pictures.jl`'s `pdf_lines` output) and `text_spans` (in unrotated PDF
bottom-left coordinates).

Returns reading-order sorted `PDFDoc.FormField`s with `synthetic=true` and `rect`
converted back to unrotated PDF points via `PDFDoc.view_rect_to_pdf`.
"""
function detect_flat_fields_from_lines(
  lines::AbstractVector{NTuple{4,Float64}},
  page_info::PDFDoc.PageInfo,
  text_spans::AbstractVector{PDFDoc.TextSpan};
  existing_fields::AbstractVector{PDFDoc.FormField}=PDFDoc.FormField[]
)::Vector{PDFDoc.FormField}
  isempty(lines) && return PDFDoc.FormField[]

  view_w, view_h = PDFDoc.display_size(page_info)
  (view_w > 0.0 && view_h > 0.0) || return PDFDoc.FormField[]

  # Project spans and native fields into top-left displayed view space
  view_spans = _ViewSpan[]
  sizehint!(view_spans, length(text_spans))
  for sp in text_spans
    vr = PDFDoc.pdf_rect_to_view(page_info, sp.rect)
    isempty(vr) && continue
    push!(view_spans, _ViewSpan(vr, sp.text))
  end

  native_view_rects = PDFDoc.Rect[]
  existing_ids = Set{String}()
  for f in existing_fields
    if !isempty(f.id) && !(f.synthetic && f.page == page_info.index)
      push!(existing_ids, f.id)
    end
    if f.page == page_info.index && !f.synthetic
      vr = PDFDoc.pdf_rect_to_view(page_info, f.rect)
      isempty(vr) || push!(native_view_rects, vr)
    end
  end

  overlaps_native(vr::PDFDoc.Rect) = any(nr -> PDFDoc.intersects(vr, nr), native_view_rects)

  # Separate horizontal and vertical segments in view coordinates
  raw_h = _HSeg[]
  raw_v = _VSeg[]
  for (x1, y1, x2, y2) in lines
    (isfinite(x1) && isfinite(y1) && isfinite(x2) && isfinite(y2)) || continue
    dx = abs(x2 - x1)
    dy = abs(y2 - y1)
    if dy <= 1.5 && dx >= 2.0
      push!(raw_h, _HSeg(min(x1, x2), max(x1, x2), 0.5 * (y1 + y2)))
    elseif dx <= 1.5 && dy >= 2.0
      push!(raw_v, _VSeg(0.5 * (x1 + x2), min(y1, y2), max(y1, y2)))
    end
  end

  detected_view = Tuple{Symbol,PDFDoc.Rect,String}[] # (kind, view_rect, label)

  # 1. Checkbox squares
  checkbox_rects = _detect_checkbox_rects(raw_h, raw_v, view_spans)
  for sq in checkbox_rects
    overlaps_native(sq) && continue
    lbl = _infer_checkbox_label(sq, view_spans)
    push!(detected_view, (:checkbox, sq, lbl))
  end

  # 2. Horizontal fill baselines
  merged_h = _merge_collinear_hsegs(raw_h; y_tol=1.5, gap_tol=3.0)
  vsegs_long = _dedup_vsegs([v for v in raw_v if (v.y2 - v.y1) >= 8.0])
  sort!(merged_h; by=s -> s.y)
  sort!(vsegs_long; by=v -> v.x)
  # Pre-filter non-empty text spans and sort by bottom y for O(log S) vertical band queries
  nonempty_spans = [sp for sp in view_spans if !isempty(strip(sp.text))]
  sort!(nonempty_spans; by=sp -> sp.rect.y + sp.rect.h)
  span_bots = Float64[sp.rect.y + sp.rect.h for sp in nonempty_spans]
  h_ys = Float64[s.y for s in merged_h]
  v_xs = Float64[v.x for v in vsegs_long]

  for (hi, seg) in enumerate(merged_h)
    len = seg.x2 - seg.x1
    len >= 40.0 || continue
    len <= 0.92 * view_w || continue
    (seg.y >= 12.0 && seg.y <= view_h - 2.0) || continue

    # Skip dense multi-column table dividers (>= 3 interior vertical grid lines touching/crossing)
    vi_lo = searchsortedfirst(v_xs, seg.x1 + 4.0)
    vi_hi = searchsortedlast(v_xs, seg.x2 - 4.0)
    interior_v = 0
    for vi in vi_lo:vi_hi
      v = vsegs_long[vi]
      if (seg.x1 + 4.0 < v.x < seg.x2 - 4.0) && (v.y1 <= seg.y + 2.5 && v.y2 >= seg.y - 2.5)
        interior_v += 1
        interior_v >= 3 && break
      end
    end
    interior_v >= 3 && continue

    # Skip the top border of a closed rectangular box (the bottom border represents the box interior)
    is_box_top = false
    bi_lo = searchsortedfirst(h_ys, seg.y + 10.0)
    bi_hi = searchsortedlast(h_ys, seg.y + 40.0)
    if bi_lo <= bi_hi
      vl_lo = searchsortedfirst(v_xs, seg.x1 - 2.0)
      vl_hi = searchsortedlast(v_xs, seg.x1 + 2.0)
      vr_lo = searchsortedfirst(v_xs, seg.x2 - 2.0)
      vr_hi = searchsortedlast(v_xs, seg.x2 + 2.0)
      for bi in bi_lo:bi_hi
        bot = merged_h[bi]
        (abs(bot.x1 - seg.x1) <= 2.0 && abs(bot.x2 - seg.x2) <= 2.0) || continue
        has_l = false
        for vi in vl_lo:vl_hi
          v = vsegs_long[vi]
          if v.y1 <= seg.y + 2.0 && v.y2 >= bot.y - 2.0
            has_l = true
            break
          end
        end
        has_l || continue
        for vi in vr_lo:vr_hi
          v = vsegs_long[vi]
          if v.y1 <= seg.y + 2.0 && v.y2 >= bot.y - 2.0
            is_box_top = true
            break
          end
        end
        is_box_top && break
      end
    end
    is_box_top && continue

    # Compute available vertical room above this baseline (clamped by any overlapping horizontal line above)
    avail_h = seg.y
    for oi in (hi - 1):-1:1
      other = merged_h[oi]
      other.y < seg.y - 1.5 || continue
      dy_o = seg.y - other.y
      dy_o >= avail_h && break
      if _horiz_overlap(seg.x1, seg.x2, other.x1, other.x2) > 0.5 * len
        avail_h = dy_o
      end
    end
    avail_h >= 10.0 || continue

    # Reject baselines that underline existing text directly on the line
    underlines_text = false
    si_on = searchsortedfirst(span_bots, seg.y - 9.0)
    ov_thresh = min(12.0, 0.25 * len)
    for si in si_on:length(nonempty_spans)
      sp = nonempty_spans[si]
      r = sp.rect
      r.y >= seg.y + 2.0 && continue
      if span_bots[si] > seg.y - 9.0 && _horiz_overlap(r.x, r.x + r.w, seg.x1, seg.x2) > ov_thresh
        underlines_text = true
        break
      end
    end
    underlines_text && continue

    # Clamp height above baseline so we don't overlap a label sitting just above the line
    field_h = min(18.0, avail_h)
    si_lo = searchsortedfirst(span_bots, seg.y - 22.0)
    si_hi = searchsortedlast(span_bots, seg.y - 9.0)
    for si in si_lo:si_hi
      r = nonempty_spans[si].rect
      if _horiz_overlap(r.x, r.x + r.w, seg.x1, seg.x2) > 4.0
        field_h = min(field_h, seg.y - span_bots[si])
      end
    end
    field_h >= 10.0 || continue

    vr = PDFDoc.Rect(seg.x1, seg.y - field_h, len, field_h)
    overlaps_native(vr) && continue
    any(d -> PDFDoc.intersects(d[2], vr), detected_view) && continue

    lbl = _infer_baseline_label(vr, seg.y, view_spans)
    push!(detected_view, (:text, vr, lbl))
  end

  isempty(detected_view) && return PDFDoc.FormField[]

  # Convert view rects back to unrotated PDF points
  raw_fields = PDFDoc.FormField[]
  sizehint!(raw_fields, length(detected_view))
  for (kind, vr, lbl) in detected_view
    pdf_rect = PDFDoc.view_rect_to_pdf(page_info, vr)
    slug = _slugify_label(lbl)
    push!(raw_fields, PDFDoc.FormField(
      id="",
      name=slug,
      label=lbl,
      kind=kind,
      page=page_info.index,
      rect=pdf_rect,
      on_state=kind == :checkbox ? "Yes" : "",
      synthetic=true
    ))
  end

  # Sort in visual reading order using the exact `page_info` at `page_info.index`
  pages_for_sort = [i == page_info.index ? page_info : PDFDoc.PageInfo(index=i) for i in 1:max(1, page_info.index)]
  ordered = PDFDoc.sorted_fields(raw_fields, pages_for_sort)

  # Assign deterministic unique synthetic IDs in reading order
  seq = 1
  for f in ordered
    id = "flat_p$(page_info.index)_$(seq)"
    while id in existing_ids
      seq += 1
      id = "flat_p$(page_info.index)_$(seq)"
    end
    push!(existing_ids, id)
    f.id = id
    if isempty(f.name)
      f.name = id
    end
    seq += 1
  end

  ordered
end

function _default_lines_fn()
  LINES_FN[] !== nothing && return LINES_FN[]
  pic_path = normpath(joinpath(@__DIR__, "..", "files", "pictures.jl"))
  if isdefined(@__MODULE__, :Kip) && isdefined(Kip, :modules)
    rp = ispath(pic_path) ? realpath(pic_path) : pic_path
    if haskey(Kip.modules, rp) && isdefined(Kip.modules[rp], :pdf_lines)
      return Kip.modules[rp].pdf_lines
    end
  end
  nothing
end

"""
Detect flat-form fields on `page_info` of the PDF at `path`.

Pass `lines_fn=Pictures.pdf_lines` (or register `PDFForms.LINES_FN[]`). If
`files/pictures.jl` is already loaded in this session, its `pdf_lines` is
discovered automatically without adding a top-level UI.jl dependency.
"""
function detect_flat_fields(
  path::AbstractString,
  page_info::PDFDoc.PageInfo,
  text_spans::AbstractVector{PDFDoc.TextSpan};
  lines_fn=nothing,
  existing_fields::AbstractVector{PDFDoc.FormField}=PDFDoc.FormField[]
)::Vector{PDFDoc.FormField}
  (page_info.blank || page_info.source_index <= 0) && return PDFDoc.FormField[]
  fn = lines_fn !== nothing ? lines_fn : _default_lines_fn()
  fn === nothing && throw(ArgumentError("detect_flat_fields requires `lines_fn` (e.g. Pictures.pdf_lines)"))

  src_path = isempty(page_info.source_path) ? String(path) : page_info.source_path
  raw = fn(src_path, page_info.source_index)
  raw === nothing && return PDFDoc.FormField[]
  lines = raw isa Tuple ? raw[1] : raw
  detect_flat_fields_from_lines(lines, page_info, text_spans; existing_fields=existing_fields)
end
