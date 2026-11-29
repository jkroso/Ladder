# Where user extensions live in the built app (Welcome/settings/extensions) and
# moving any extensions that an older version stored in Application Support/Ladder/source.

"""
Move any user extensions (git clones or symlinks to local folders) from
`source/<user>/<repo>` into `extensions/<user>/<repo>`. Plain unpacked
directories that the app wrote into `source/` for its own libraries stay where
they are. An extension that is already at the destination is left untouched.
Returns the list of `"user/repo"` pairs that moved.
"""
migrate_extensions!(source::AbstractString, extensions::AbstractString) = begin
  moved = String[]
  isdir(source) || return moved
  for user in sort!(readdir(source))
    user_dir = joinpath(source, user)
    (isdir(user_dir) && !islink(user_dir)) || continue
    for name in sort!(readdir(user_dir))
      entry = joinpath(user_dir, name)
      (islink(entry) || isdir(joinpath(entry, ".git"))) || continue
      dest = joinpath(extensions, user, name)
      (ispath(dest) || islink(dest)) && continue
      try
        mkpath(dirname(dest))
        if islink(entry)
          symlink(readlink(entry), dest)
          rm(entry)
        else
          mv(entry, dest)
        end
        push!(moved, joinpath(user, name))
      catch err
        @warn "Ladder couldn't move extension to settings/extensions" entry dest exception=err
      end
    end
    try
      isempty(readdir(user_dir)) && rm(user_dir)
    catch
    end
  end
  moved
end
