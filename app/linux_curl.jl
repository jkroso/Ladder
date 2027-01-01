# The `curl` of the Linux app. Ladder gets everything from the web with the
# computer's own curl: pictures, link cards, pages and its own updates. macOS and
# Windows come with one. Many Linux systems don't, like a new Ubuntu, so the
# app brings one for them.
#
# It's the program of the package CURL_jll. It's small, since it uses the libcurl
# that Julia brings. app.jl puts its folder at the end of PATH when the computer has
# no curl: see `use_own_curl!`.

"The place of curl in the app, and the file to put there. It gets the package in a project of its own, so Ladder's has nothing new."
app_files() = begin
  dir = mktempdir()
  code = "using Pkg; Pkg.add(\"CURL_jll\"); using CURL_jll; print(stdout, CURL_jll.curl_path)"
  from = read(`$(Base.julia_cmd()) --startup-file=no --project=$dir -e $code`, String)
  to = joinpath(dir, "curl")
  write(to, read(from))   # cp would make it a file that only reads, and some shared disks let nothing change that
  chmod(to, 0o755)
  run(`patchelf --set-rpath $("\$ORIGIN/../julia") $to`)   # where the app has Julia's own libraries
  [joinpath("lib", "tools", "curl") => to]
end
