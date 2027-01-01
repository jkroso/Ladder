# The programs that run on a Linux computer, as its /proc folder has them

"""
The program with the number `pid`: its parent, the person who runs it, the
terminal that controls it, and when it started, counted from when the computer
did. It's nothing when none runs with that number, or only its name is left.
"""
process(pid::Integer) = begin
  text = text_of("/proc/$pid/stat")
  cut = findlast(')', text)   # the program's name is in brackets, and can have brackets and spaces in it
  cut === nothing && return nothing
  has = split(text[nextind(text, cut):end])
  (length(has) < 20 || has[1] in ("Z", "X")) && return nothing
  user = match(r"^Uid:\s+\d+\s+(\d+)"m, text_of("/proc/$pid/status"))
  user === nothing && return nothing
  (pid=Int(pid), parent=parse(Int, has[2]), user=parse(UInt32, user[1]), tty=parse(Int32, has[5]) % UInt32, began=parse(Int, has[20]))
end

"The folder that the program `pid` is in, or nothing when it's gone or is another person's"
folder(pid::Integer) = try
  path = readlink("/proc/$pid/cwd")
  isdir(path) ? path : nothing
catch
  nothing
end

text_of(path) = try read(path, String) catch; "" end   # a program can end while it's read
