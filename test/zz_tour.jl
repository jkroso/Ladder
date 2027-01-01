@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const out = Sys.iswindows() ? raw"\\Mac\ladderwork\tour" : joinpath(get(ENV, "TOUR", "/work/tour"))
const sys = Sys.iswindows() ? "win" : Sys.isapple() ? "mac" : "lin"
const pages = joinpath(dirname(@__DIR__), "pages")
write(joinpath(dir, "site.html"), """<!DOCTYPE html><title>Hill & Co</title><style>body{font-family:system-ui;margin:40px;max-width:640px}h1{font-family:Georgia,serif;font-weight:600}code{font-family:ui-monospace,monospace;background:#eee;padding:2px 5px}button{font:inherit;padding:8px 14px;border-radius:8px;border:1px solid #bbb}input{font:inherit;padding:8px}</style><h1>AVA Tower — plans & prices</h1><p>To view the <b>whole</b> plan, type <code>plan --all</code>. <i>Kerning</i> AV To We.</p><p style="font-family:Helvetica">Helvetica line</p><p style="font-family:Arial">Arial line</p><p><input value="snow day"> <button>Send it</button> <select><option>One storey</select> <input type=checkbox checked></p>""")
const list = split(get(ENV, "PAGES", "welcome.md settings/settings.md plan.pdf letter.typ components.md . photos shop.db session.vt site.html hello.m4a knot.mp4 satellite.glb painting-the-hall.md orders.json"))
println("loaded"); flush(stdout)
const e = K.build_editor(joinpath(pages, "welcome.md"))
e.remember = false
const w = Window(e, size=(1200px, 900px))
println("window"); flush(stdout)
const (; frames) = drive(w, frames=3, latest=true)
for p in list
  path = p == "site.html" ? joinpath(dir, p) : p == "." ? pages : normpath(joinpath(pages, p))
  try
    Base.invokelatest(K.open!, e, path)
    t = time()
    while time() - t < 3; frames(1); sleep(0.05); end
    save_png(joinpath(out, "$sys-$(replace(p, '/' => '_', '.' => '_')).png"), w)
    println(p, " ok")
  catch err
    println(p, " FAILED "); showerror(stdout, err, catch_backtrace()); println()
  end
  flush(stdout)
end
ccall(:_exit, Cvoid, (Cint,), 0)
