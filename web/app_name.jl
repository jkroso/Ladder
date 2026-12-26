# Tells UI.jl's web engine that the app is Ladder. The scripts of a page see that
# name in `navigator.userAgent`, and the files that Ladder keeps from the web are
# in ~/Library/Caches/Ladder/web. Load this in a file that can get files from the
# web and doesn't load base.jl.

@use "github.com/jkroso/UI.jl/Interface/Web/app_name" APP

__init__() = (APP[] = "Ladder"; nothing)
