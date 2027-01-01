# A thread of its own for Julia's reading and writing.
#
# Julia does all of it on the main thread: files, pipes, sockets, timers and the
# output of programs. A window that waits for a key or a click holds that thread,
# so what came in is read only once the window has something to do:
#
#     own_io!()   # from here on, another thread reads it at once

const moved = Ref(false)

# A built app starts with what this held while it was built
__init__() = (moved[] = false; nothing)

"""
Give Julia's reading and writing a thread of its own, once. A Julia that can't
do this reads when the window next draws.
"""
own_io!() = begin
  moved[] && return
  moved[] = true
  isdefined(Base.Experimental, :make_io_thread) && (try Base.Experimental.make_io_thread() catch end)
  nothing
end
