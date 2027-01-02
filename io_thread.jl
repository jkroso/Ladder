# A thread of its own for Julia's reading and writing.
#
# Julia does all of it on the main thread: files, pipes, sockets, timers and the
# output of programs. A window that waits for a key or a click holds that thread,
# so what came in is read only once the window has something to do:
#
#     own_io!()   # from here on, another thread reads it at once

const moved = Ref(false)

"True when Julia was started with one thread and no more"
only_thread() = Threads.nthreads(:default) == 1 && Threads.nthreads(:interactive) == 0

# A built app starts with what this held while it was built
__init__() = (moved[] = false; nothing)

"""
Give Julia's reading and writing a thread of its own, once. A Julia that can't
do this reads when the window next draws. So does a Ladder that was told to
have one thread, with `LADDER_THREADS=1,0`: on a computer that has trouble with
more, this one would end it. Rosetta, which runs Intel programs on a Mac, is
such a computer.
"""
own_io!() = begin
  (moved[] || only_thread()) && return
  moved[] = true
  isdefined(Base.Experimental, :make_io_thread) && (try Base.Experimental.make_io_thread() catch end)
  nothing
end
