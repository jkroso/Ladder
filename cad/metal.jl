# Work for the Mac's graphics card, through Metal, with no window
#
# Metal is macOS's way to the graphics card. A program in Metal's shading
# language runs once for each point of a grid, on thousands of points at a time,
# and reads and writes rows of numbers that the Mac's memory and the card share.
# Metal can also find which triangle a ray hits, with the ray tracing hardware
# of an M3 or newer.
#
#     gpu = card()                                  # the Mac's graphics card
#     step = program(gpu, source, "trace")          # a function of a shader, ready to run
#     sums = row(gpu, Float32, 4 * 1600 * 1067)     # numbers that both sides see
#     solid = triangles(gpu, points)                # triangles that rays can be sent at
#     run!(gpu, step, (1600, 1067), [sums], solid)  # once for each point of the grid
#     numbers(sums)                                 # what the shader wrote
#
# All of it is macOS's own code, called as UI.jl calls AppKit. Check
# `Sys.isapple()` before you use it.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg send nsstring jstring with_pool
@use "github.com/jkroso/MiniFB.jl/skia" metal_device metal_queue

const METAL = "/System/Library/Frameworks/Metal.framework/Metal"
const Id = Ptr{Cvoid}

"The graphics card and the queue that its work waits in"
struct Card
  device::Id
  queue::Id
end

"Numbers in memory that the Mac and its graphics card share"
struct Row{T}
  buffer::Id
  length::Int
end

"A shader's function, compiled for the card"
struct Program
  pipeline::Id
end

"Triangles in the form that the card sends rays at"
struct Solid
  structure::Id
  points::Row{Float32}
end

"The sizes of a grid, as Metal counts them"
struct Grid
  wide::UInt
  high::UInt
  deep::UInt
end

"How much memory a set of triangles needs: for itself, to be built, and to be changed"
struct Room
  structure::UInt
  build::UInt
  refit::UInt
end

"What went wrong, in Metal's words"
said(err::Id) = err == C_NULL ? "Metal didn't say why" : jstring(msg(err, "localizedDescription"))

"The Mac's graphics card. Shares MiniFB's Metal device and command queue when available so textures can be wrapped zero-copy in Skia with FIFO ordering. Throws on a Mac that has none that Metal can use."
card() = begin
  dev = metal_device()
  q = metal_queue()
  if dev != C_NULL && q != C_NULL
    msg(dev, "retain")
    msg(q, "retain")
    return Card(dev, q)
  end
  device = ccall((:MTLCreateSystemDefaultDevice, METAL), Id, ())
  device == C_NULL && error("This Mac has no graphics card that Metal can use")
  Card(device, msg(device, "newCommandQueue"))
end

"True when `gpu` uses MiniFB's shared Metal command queue (enabling FIFO cross-encoder ordering with Skia)"
shared_queue(gpu::Card) = gpu.queue != C_NULL && gpu.queue == metal_queue()

"True when the card can find the triangle that a ray hits"
traces(gpu::Card) = ccall((:objc_msgSend, libobjc), Bool, (Id, Id), gpu.device, sel("supportsRaytracing"))

"The card's name, as macOS gives it"
name(gpu::Card) = jstring(msg(gpu.device, "name"))

"The function `entry` of the shader `source`, compiled for the card. It throws with the compiler's words when the source is wrong."
program(gpu::Card, source::AbstractString, entry::AbstractString) = with_pool() do
  err = Ref{Id}(C_NULL)
  library = ccall((:objc_msgSend, libobjc), Id, (Id, Id, Id, Id, Ptr{Id}), gpu.device,
                  sel("newLibraryWithSource:options:error:"), nsstring(source), C_NULL, err)
  library == C_NULL && error("The shader didn't compile: $(said(err[]))")
  func = msg(library, "newFunctionWithName:", nsstring(entry))
  msg(library, "release")
  func == C_NULL && error("The shader has no function called $entry")
  pipeline = ccall((:objc_msgSend, libobjc), Id, (Id, Id, Id, Ptr{Id}), gpu.device,
                   sel("newComputePipelineStateWithFunction:error:"), func, err)
  msg(func, "release")
  pipeline == C_NULL && error("The card didn't take the shader's function $entry: $(said(err[]))")
  Program(pipeline)
end

"Room for `n` values of type `T`, all zero, that the card and the Mac share"
row(gpu::Card, ::Type{T}, n::Integer) where T = begin
  buffer = ccall((:objc_msgSend, libobjc), Id, (Id, Id, UInt, UInt), gpu.device,
                 sel("newBufferWithLength:options:"), max(1, n) * sizeof(T), 0)
  buffer == C_NULL && error("The card has no room for $(n * sizeof(T)) bytes")
  Row{T}(buffer, n)
end

"The values of `data`, copied to where the card sees them"
row(gpu::Card, data::Vector{T}) where T = begin
  r = row(gpu, T, length(data))
  isempty(data) || copyto!(numbers(r), data)
  r
end

"The values of a row, in the memory that the card shares. A write here is a write to the card's copy."
numbers(r::Row{T}) where T = unsafe_wrap(Array, Ptr{T}(msg(r.buffer, "contents")), r.length)

"Make every value of a row zero"
clear!(r::Row{T}) where T = (ccall(:memset, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, Csize_t), msg(r.buffer, "contents"), 0, r.length * sizeof(T)); r)

"""
The triangles whose corners are `points`, three numbers to a corner and three
corners to a triangle, in the form that the card sends rays at. It waits while
the card builds it: a fraction of a second for a million triangles.
"""
triangles(gpu::Card, points::Vector{Float32}) = with_pool() do
  length(points) % 9 == 0 || error("A triangle has three corners of three numbers each")
  corners = row(gpu, points)
  part = msg(cls("MTLAccelerationStructureTriangleGeometryDescriptor"), "descriptor")
  msg(part, "setVertexBuffer:", corners.buffer)
  send(part, "setVertexStride:", UInt(12))
  send(part, "setTriangleCount:", UInt(length(points) ÷ 9))
  plan = msg(cls("MTLPrimitiveAccelerationStructureDescriptor"), "descriptor")
  msg(plan, "setGeometryDescriptors:", msg(cls("NSArray"), "arrayWithObject:", part))
  room = ccall((:objc_msgSend, libobjc), Room, (Id, Id, Id), gpu.device, sel("accelerationStructureSizesWithDescriptor:"), plan)
  structure = ccall((:objc_msgSend, libobjc), Id, (Id, Id, UInt), gpu.device, sel("newAccelerationStructureWithSize:"), room.structure)
  structure == C_NULL && error("The card has no room for $(length(points) ÷ 9) triangles")
  # Room that only the card uses while it builds (32 is Metal's "private" storage)
  scratch = ccall((:objc_msgSend, libobjc), Id, (Id, Id, UInt, UInt), gpu.device, sel("newBufferWithLength:options:"), room.build, 32)
  work = msg(gpu.queue, "commandBuffer")
  builder = msg(work, "accelerationStructureCommandEncoder")
  ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Id, Id, Id, UInt), builder,
        sel("buildAccelerationStructure:descriptor:scratchBuffer:scratchBufferOffset:"), structure, plan, scratch, 0)
  msg(builder, "endEncoding")
  msg(work, "commit")
  msg(work, "waitUntilCompleted")
  msg(scratch, "release")
  problem = msg(work, "error")
  problem == C_NULL || error("The card couldn't take the triangles: $(said(problem))")
  Solid(structure, corners)
end

"A GPU-only RGBA8 2D texture for shader sampling, filled via blit from a `Row{UInt32}`"
rgba_texture(gpu::Card, w::Integer, h::Integer) = with_pool() do
  desc = ccall((:objc_msgSend, libobjc), Id, (Id, Id, UInt, UInt, UInt, Bool),
               cls("MTLTextureDescriptor"),
               sel("texture2DDescriptorWithPixelFormat:width:height:mipmapped:"),
               UInt(70), UInt(w), UInt(h), false)  # MTLPixelFormatRGBA8Unorm = 70
  send(desc, "setUsage:", UInt(1))        # MTLTextureUsageShaderRead
  send(desc, "setStorageMode:", UInt(2))  # MTLStorageModePrivate
  tex = msg(gpu.device, "newTextureWithDescriptor:", desc)
  tex == C_NULL && error("The card has no room for a $(w)×$(h) texture")
  tex
end

"Release an `MTLTexture` inside an autorelease pool"
release_texture!(tex::Id) = (tex == C_NULL || with_pool(() -> msg(tex, "release")); nothing)

"Work that the card has been given. Ask `done` whether it has finished."
struct Work
  buffer::Id
end

"""
Give the card `steps` to run, one after another, each once for each point of a
grid of `size`. A step is a program and its rows, which the shader gets as its
buffers 0, 1, 2 and so on. One of the rows can be a `Solid`, which the shader
sends rays at. It doesn't wait for the card: see `done` and `wait`.
"""
start!(gpu::Card, size, steps::Vector; blit=nothing) = with_pool() do
  work = msg(msg(gpu.queue, "commandBuffer"), "retain")
  for (step, rows) in steps
    coder = msg(work, "computeCommandEncoder")
    msg(coder, "setComputePipelineState:", step.pipeline)
    for (i, r) in enumerate(rows)
      if r isa Solid
        ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Id, UInt), coder, sel("setAccelerationStructure:atBufferIndex:"), r.structure, i - 1)
      else
        ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Id, UInt, UInt), coder, sel("setBuffer:offset:atIndex:"), r.buffer, 0, i - 1)
      end
    end
    # The card works on squares of 8 by 8 points. The shader must leave alone a point past the grid's edge.
    ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Grid, Grid), coder, sel("dispatchThreadgroups:threadsPerThreadgroup:"),
          Grid(cld(size[1], 8), cld(size[2], 8), 1), Grid(8, 8, 1))
    msg(coder, "endEncoding")
  end
  if blit !== nothing
    src, dst = blit
    w, h = UInt(size[1]), UInt(size[2])
    blitter = msg(work, "blitCommandEncoder")
    ccall((:objc_msgSend, libobjc), Cvoid,
          (Id, Id, Id, UInt, UInt, UInt, Grid, Id, UInt, UInt, Grid),
          blitter,
          sel("copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:"),
          src.buffer, UInt(0), 4w, 4w * h, Grid(w, h, UInt(1)),
          dst, UInt(0), UInt(0), Grid(UInt(0), UInt(0), UInt(0)))
    msg(blitter, "endEncoding")
  end
  msg(work, "commit")
  Work(work)
end

"The same for one step, `step` with `rows`. `solid`, if there is one, is the buffer after the rows."
start!(gpu::Card, step::Program, size, rows::Vector, solid::Union{Solid,Nothing}=nothing) =
  start!(gpu, size, Any[(step, solid === nothing ? rows : Any[rows..., solid])])

"True when the card has finished `w`. It throws if the card failed at it."
done(w::Work) = begin
  status = ccall((:objc_msgSend, libobjc), UInt, (Id, Id), w.buffer, sel("status"))
  status == 5 && error("The card stopped its work: $(said(msg(w.buffer, "error")))")
  status == 4
end

"How many seconds the card worked on `w`, which it has finished. The time that the work waited for its turn doesn't count."
took(w::Work) = ccall((:objc_msgSend, libobjc), Cdouble, (Id, Id), w.buffer, sel("GPUEndTime")) -
                ccall((:objc_msgSend, libobjc), Cdouble, (Id, Id), w.buffer, sel("GPUStartTime"))

"Wait for the card to finish `w`, then let go of it"
Base.wait(w::Work) = begin
  msg(w.buffer, "waitUntilCompleted")
  try done(w) finally close!(w) end
  nothing
end

"The same as `start!`, and it waits for the card to finish"
run!(gpu::Card, step::Program, size, rows::Vector, solid::Union{Solid,Nothing}=nothing) = wait(start!(gpu, step, size, rows, solid))

"Give back what the card holds for a value. Don't use the value afterwards."
close!(w::Work) = (msg(w.buffer, "release"); nothing)
close!(r::Row) = (msg(r.buffer, "release"); nothing)
close!(p::Program) = (msg(p.pipeline, "release"); nothing)
close!(s::Solid) = (msg(s.structure, "release"); close!(s.points))
close!(c::Card) = (msg(c.queue, "release"); msg(c.device, "release"); nothing)

export Card, Id, Row, Program, Solid, Work, card, shared_queue, traces, name, program, row, numbers, clear!, triangles, rgba_texture, release_texture!, start!, run!, done, took, close!
