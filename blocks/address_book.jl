# The people of the Contacts app, read from the app's own files
#
# The Contacts app keeps the contacts of each account in a SQLite database:
# ~/Library/Application Support/AddressBook/Sources/<account>/AddressBook-v22.abcddb.
# The contacts that are on this Mac only are in AddressBook-v22.abcddb in that
# folder. `people` reads them all, as contacts of a `contact` block (see
# contact.jl), for the list of a contact block's "Add from Contacts" button.
# It reads them again only when one of the files has changed.
#
#     people()   # each contact of the Contacts app, sorted by name
#
# A contact gets its name, its role and its company, and each email, phone
# number, address, web address and note. A company has the line `kind:
# company`. The country of an address is left out when it's the country of
# this Mac. The photo is left out: a `contact` block names a picture file.
#
# macOS lets an app read these files only when it has Full Disk Access. Then
# `people` throws a `NoAccess`, which says so. The files aren't a format that
# Apple publishes: the tables and the columns read here are the ones that the
# Contacts app writes now.

@use "../files/database" => Database
@use "./contact" => Contacts
@use SQLite: DBInterface
@use Tables

export people, databases, NoAccess, FOLDER, REGION

"The Contacts folder of the person who runs Ladder now"
own_folder() = joinpath(homedir(), "Library", "Application Support", "AddressBook")

"The folder of the Contacts app's files"
const FOLDER = Ref(own_folder())

# A built app keeps the value that the line above had on the Mac that built it, so it is worked out again at each start
__init__() = (FOLDER[] = own_folder(); nothing)

"The name of the file of a database of contacts"
const FILE = "AddressBook-v22.abcddb"

"Ladder may not read the Contacts app's files"
struct NoAccess <: Exception
  why::String
end

Base.showerror(io::IO, e::NoAccess) = print(io, e.why)

"The databases of the Contacts app: the one for the contacts on this Mac only, and one for each account"
databases(folder=FOLDER[]) = begin
  found = String[]
  try
    own = joinpath(folder, FILE)
    isfile(own) && push!(found, own)
    sources = joinpath(folder, "Sources")
    isdir(sources) && for s in readdir(sources)
      p = joinpath(sources, s, FILE)
      isfile(p) && push!(found, p)
    end
  catch err
    err isa Base.IOError || rethrow()
    throw(NoAccess("Ladder may not read the Contacts app's files. Give Ladder Full Disk Access in System Settings › Privacy & Security, then try again."))
  end
  found
end

"""
The two letters of the country of this Mac, like "au", or "" when it isn't
known. An address in that country leaves its country out. A test sets it.
"""
const REGION = Ref{Union{Nothing,String}}(nothing)

region() = begin
  REGION[] === nothing || return REGION[]
  locale = Sys.isapple() ? (try readchomp(`defaults read -g AppleLocale`) catch; "" end) : ""
  m = match(r"_([A-Za-z]{2})", locale)
  REGION[] = m === nothing ? "" : lowercase(m[1])
end

"The words of a cell, or \"\" for a cell with no value"
words(x) = x === missing || x === nothing ? "" : String(strip(string(x)))

"What a label of the Contacts app for a phone number is in a `contact` block. A label of its own, or none, is `phone`."
phone_label(label) = begin
  l = lowercase(words(label))
  occursin("fax", l) ? "fax" : occursin("mobile", l) || l == "iphone" ? "mobile" : occursin("<work>", l) ? "work" : occursin("<home>", l) ? "home" : "phone"
end

"An address on one line: the street, then the suburb with its state and its postcode, then the country when it isn't this Mac's"
one_line(street, city, state, zip, country, code) = begin
  parts = String[]
  for s in split(words(street), r"\r?\n|\r")
    isempty(strip(s)) || push!(parts, String(strip(s)))
  end
  town = join(filter(!isempty, [words(city), words(state), words(zip)]), " ")
  isempty(town) || push!(parts, town)
  here = !isempty(region()) && lowercase(words(code)) == region()
  isempty(words(country)) || here || push!(parts, words(country))
  join(parts, ", ")
end

"Each row that `sql` gives, as a vector of its cells"
rows_of(db, sql) = [[Tables.getcolumn(r, i) for i in 1:length(Tables.columnnames(r))] for r in DBInterface.execute(db, sql)]

"What the cells of `rows` give for each owner, the owner in the first cell, in the order of the rows"
by_owner(rows, f) = begin
  out = Dict{Int,Vector{Any}}()
  for r in rows
    r[1] === missing && continue
    push!(get!(Vector{Any}, out, Int(r[1])), f(r))
  end
  out
end

"The contacts of one database of the Contacts app"
read_book(path) = Database.reading(path) do db
  people = rows_of(db, """
    select r.Z_PK, r.ZFIRSTNAME, r.ZMIDDLENAME, r.ZLASTNAME, r.ZORGANIZATION, r.ZJOBTITLE, r.ZDISPLAYFLAGS
    from ZABCDRECORD r join Z_PRIMARYKEY k on r.Z_ENT = k.Z_ENT
    where k.Z_NAME in ('ABCDContact', 'ABCDSubscribedContact')""")
  emails = by_owner(rows_of(db, "select ZOWNER, ZADDRESS from ZABCDEMAILADDRESS order by ZOWNER, ZORDERINGINDEX"), r -> words(r[2]))
  phones = by_owner(rows_of(db, "select ZOWNER, ZFULLNUMBER, ZLABEL from ZABCDPHONENUMBER order by ZOWNER, ZORDERINGINDEX"), r -> (words(r[2]), phone_label(r[3])))
  places = by_owner(rows_of(db, "select ZOWNER, ZSTREET, ZCITY, ZSTATE, ZZIPCODE, ZCOUNTRYNAME, ZCOUNTRYCODE from ZABCDPOSTALADDRESS order by ZOWNER, ZORDERINGINDEX"),
                    r -> one_line(r[2:7]...))
  webs = by_owner(rows_of(db, "select ZOWNER, ZURL from ZABCDURLADDRESS order by ZOWNER, ZORDERINGINDEX"), r -> words(r[2]))
  notes = by_owner(rows_of(db, "select ZCONTACT, ZTEXT from ZABCDNOTE"), r -> words(r[2]))
  out = Contacts.Contact[]
  for (pk, given, middle, family, org, job, flags) in people
    k = Int(pk)
    name = join(filter(!isempty, words.((given, middle, family))), " ")
    firm = words(org)
    company = !isempty(firm) && (isempty(name) || (flags !== missing && (Int(flags) & 1) == 1))
    c = Contacts.Contact()
    if company
      Contacts.rename!(c, firm)
      Contacts.add!(c, :kind, "company")
    else
      isempty(name) && continue   # a contact with no name and no company says nothing to pick it by
      Contacts.rename!(c, name)
      Contacts.add!(c, :role, words(job))
      Contacts.add!(c, :company, firm)
    end
    foreach(x -> Contacts.add!(c, :email, x), get(emails, k, ()))
    for (number, label) in get(phones, k, ())
      value = Contacts.tidy(number)
      isempty(value) || push!(c.lines, Contacts.Detail(:phone, label, value))
    end
    foreach(x -> Contacts.add!(c, :address, x), get(places, k, ()))
    foreach(x -> Contacts.add!(c, :web, x), get(webs, k, ()))
    foreach(x -> Contacts.add!(c, :note, x), get(notes, k, ()))
    push!(out, c)
  end
  out
end

"What `people` last read, and the files with when each changed then"
const READ = Ref{Tuple{Vector{Tuple{String,Float64}},Vector{Contacts.Contact}}}((Tuple{String,Float64}[], Contacts.Contact[]))

"""
Each contact of the Contacts app, sorted by name. A person in two accounts is
there once, with the most details that either account has. It throws a
`NoAccess` when Ladder may not read the files.
"""
people() = begin
  files = [(p, Database.changed(p)) for p in databases()]
  files == READ[][1] && return READ[][2]
  all = Contacts.Contact[]
  for (p, _) in files
    found = try
      read_book(p)
    catch err
      # A database that a newer Contacts app wrote in another way is left out. One that may not be read says why.
      err isa NoAccess && rethrow()
      occursin(r"not permitted|authoriz|unable to open"i, sprint(showerror, err)) &&
        throw(NoAccess("Ladder may not read the Contacts app's files. Give Ladder Full Disk Access in System Settings › Privacy & Security, then try again."))
      Contacts.Contact[]
    end
    append!(all, found)
  end
  best = Dict{String,Contacts.Contact}()
  for c in all
    key = lowercase(Contacts.title(c))
    had = get(best, key, nothing)
    (had === nothing || length(c.lines) > length(had.lines)) && (best[key] = c)
  end
  list = sort!(collect(values(best)), by=c -> lowercase(Contacts.title(c)))
  READ[] = (files, list)
  list
end
