# The words that start a script of sh in the tests. Windows can't start such a
# file itself, so there Git's shell runs it.

@use "../programs" unix_shell

export shell_program, in_shell, in_address, in_json

"The words that start the script of sh at `path`"
shell_program(path) = Sys.iswindows() ? Cmd([unix_shell(), in_shell(path)]) : Cmd([path])

"The path `path` as a script of sh writes it"
in_shell(path) = Sys.iswindows() ? replace(path, '\\' => '/') : path

"What goes after file:// for the path `path`"
in_address(path) = Sys.iswindows() ? "/" * in_shell(path) : path

"The path `path` as a string of JSON has it"
in_json(path) = replace(path, '\\' => "\\\\")
