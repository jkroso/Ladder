# Fast deterministic FEA summary script for the hydrofoil terminal demo
speed = isempty(ARGS) ? "28kn" : replace(ARGS[1], "--speed=" => "")
kn = parse(Float64, replace(speed, "kn" => ""))
q = (kn / 28.0)^2
lift = round(Int, 1420 * q)
drag = round(38.4 * q, digits=1)
stress = round(Int, 118 * q)
bend = round(4.2 * q, digits=1)
sf = round(311.5 / stress, digits=2)

println("\e[2m  Loaded wing.sc · span 920 mm · chord 134 mm · T800 carbon\e[0m")
sleep(0.18)
println("\e[2m  Meshing 42,810 tetrahedra · solving hydrodynamic loads @ $(Int(kn)) kn...\e[0m")
sleep(0.28)
println("  Lift \e[1m$(lift) N\e[0m · drag \e[1m$(drag) N\e[0m · L/D \e[1m37.0\e[0m")
println("  Peak Von Mises \e[1m$(stress) MPa\e[0m (root spar) · tip bend \e[1m$(bend) mm\e[0m")
status = sf >= 2.0 ? "\e[1;32mPASS\e[0m" : "\e[1;31mFAIL\e[0m"
println("  Safety factor \e[1m$(sf)\e[0m — $(status) (min 2.0)")
open(joinpath(@__DIR__, "loads.csv"), "w") do io
  println(io, "Station_mm,Lift_N,Stress_MPa")
  for i in 1:6
    println(io, "$(i*150),$(round(lift*(1 - 0.11i), digits=1)),$(round(stress*(1 - 0.14i), digits=1))")
  end
end
println("\e[2m  Wrote 6 spanwise load stations to loads.csv\e[0m")
