// The program that starts an app whose image is a file of its own (APP_FORM=image in bundle.jl).
//
// It is Julia's own starter with a few more arguments: the image, which is ../lib/IMAGE from this
// program, and an empty program to run. After that program Julia calls the `main` that the image
// holds, which is app.jl's. What the app was started with comes after `--`, so Julia reads none of
// it as an option of its own.
//
// The app has Julia's own starter too, as ../bin/julia. Julia runs that one, with the same image,
// each time it compiles a cache of a package.
// Off a Mac it has one more job. `ladder --join <socket>` joins what it's given and what it writes to a
// socket of a Ladder that's open, or to a pipe on Windows. An agent's program starts it that way to reach
// the tool that Ladder gives it: see agent/repl.jl. A Mac has a program of its own for that.
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

extern int jl_load_repl(int argc, char *argv[]);

#ifdef _WIN32
#include <windows.h>
#endif

// Let Julia find the libraries that the app has with it. It looks in the folders that JULIA_DEPOT_PATH names, and a
// person who uses Julia can have that set to a folder of their own. Then the app would end before its window opens. An
// empty part, as in `/my/folder:`, stands for the folders beside the program, which are the app's own. So this adds one.
// A JULIA_DEPOT_PATH with nothing in it means no folder at all, and the app runs as if it weren't set.
static void own_folders(void) {
#ifdef _WIN32
  static wchar_t set[32768];   // the longest that Windows has
  DWORD n = GetEnvironmentVariableW(L"JULIA_DEPOT_PATH", set, 32766);
  if (n >= 32766) return;
  if (n == 0) {
    SetEnvironmentVariableW(L"JULIA_DEPOT_PATH", NULL);
    return;
  }
  if (set[0] == L';' || set[n - 1] == L';' || wcsstr(set, L";;")) return;
  wcscat(set, L";");
  SetEnvironmentVariableW(L"JULIA_DEPOT_PATH", set);
#else
  const char *set = getenv("JULIA_DEPOT_PATH");
  if (!set) return;
  size_t n = strlen(set);
  if (n == 0) {
    unsetenv("JULIA_DEPOT_PATH");
    return;
  }
  if (set[0] == ':' || set[n - 1] == ':' || strstr(set, "::")) return;
  char *more = malloc(n + 2);
  snprintf(more, n + 2, "%s:", set);
  setenv("JULIA_DEPOT_PATH", more, 1);
  free(more);
#endif
}

// Start Julia with the image at `image`, and give the app all that this program was given
static int start(int argc, char *argv[], char *image) {
  own_folders();
  char **args = calloc(argc + 8, sizeof(char *));
  int n = 0;
  args[n++] = argv[0];
  args[n++] = "-J";
  args[n++] = image;
#ifdef THREADS
  // LADDER_THREADS changes how many threads the app has, for a computer that has trouble with more than one
  static char threads[64];
  const char *wanted = getenv("LADDER_THREADS");
  snprintf(threads, sizeof threads, "--threads=%s", wanted && *wanted ? wanted : THREADS);
  args[n++] = threads;
#endif
  /* The app must not run ~/.julia/config/startup.jl: that file is for the person's own Julia, and an error in it stops the app */
  args[n++] = "--startup-file=no";
  args[n++] = "-e";
  args[n++] = "";
  args[n++] = "--";
  for (int i = 1; i < argc; i++) args[n++] = argv[i];
  return jl_load_repl(n, args);
}

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>

static HANDLE joined;

// Send all that `from` gives to `to`. One of them is the pipe, which reads and writes at the same time.
static void pass(HANDLE from, HANDLE to) {
  char bytes[65536];
  OVERLAPPED reading = {0}, writing = {0};
  reading.hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
  writing.hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
  for (;;) {
    DWORD n = 0;
    BOOL ok = ReadFile(from, bytes, sizeof bytes, &n, from == joined ? &reading : NULL);
    if (!ok && GetLastError() == ERROR_IO_PENDING) ok = GetOverlappedResult(from, &reading, &n, TRUE);
    if (!ok || n == 0) return;
    for (DWORD at = 0; at < n;) {
      DWORD m = 0;
      ok = WriteFile(to, bytes + at, n - at, &m, to == joined ? &writing : NULL);
      if (!ok && GetLastError() == ERROR_IO_PENDING) ok = GetOverlappedResult(to, &writing, &m, TRUE);
      if (!ok || m == 0) return;
      at += m;
    }
  }
}
static DWORD WINAPI send_input(LPVOID nothing) {
  pass(GetStdHandle(STD_INPUT_HANDLE), joined);
  ExitProcess(0);   // the agent's program has closed it, so there's nobody to answer
}
static int join(const char *path) {
  joined = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, NULL);
  if (joined == INVALID_HANDLE_VALUE) return 1;
  CreateThread(NULL, 0, send_input, NULL, 0, NULL);
  pass(joined, GetStdHandle(STD_OUTPUT_HANDLE));
  return 0;
}

// Give this program a console that has no window. The programs that Ladder starts, such as git, use it.
// Without it, Windows opens a terminal's window for each of them. Windows 11 can make such a console since
// 2024. Before that, a hidden program makes one, and this program joins it and then ends the other.
static void quiet_console(void) {
  if (GetConsoleWindow()) return;
  DWORD names[3] = {STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE};
  HANDLE were[3];
  for (int i = 0; i < 3; i++) were[i] = GetStdHandle(names[i]);
  struct { int mode; BOOL has_show; WORD show; } no_window = {2, FALSE, 0};
  int made = 0;
  HRESULT (WINAPI *make)(void *, int *) = (void *)GetProcAddress(GetModuleHandleA("kernel32.dll"), "AllocConsoleWithOptions");
  if (!make || make(&no_window, &made) != 0 || made == 0) {
    STARTUPINFOA how = {sizeof how};
    SECURITY_ATTRIBUTES given = {sizeof given, NULL, TRUE};
    PROCESS_INFORMATION other;
    HANDLE from, to;   // the hidden program waits for words on this pipe, and none come
    char line[] = "cmd.exe /d /q /k";
    if (!CreatePipe(&from, &to, &given, 0)) return;
    SetHandleInformation(to, HANDLE_FLAG_INHERIT, 0);
    how.dwFlags = STARTF_USESTDHANDLES;
    how.hStdInput = from;
    if (CreateProcessA(NULL, line, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &how, &other)) {
      for (int i = 0; i < 200 && !AttachConsole(other.dwProcessId); i++) Sleep(5);
      TerminateProcess(other.hProcess, 0);
      CloseHandle(other.hProcess);
      CloseHandle(other.hThread);
    }
    CloseHandle(from);
    CloseHandle(to);
  }
  // What the app writes still goes where it went, not to a console that nobody sees
  for (int i = 0; i < 3; i++) SetStdHandle(names[i], were[i]);
}

// A program with a window has no input and no output when it's opened from the desktop. A program that
// Ladder starts gets Ladder's own, and Windows can't start it with none. So this gives Ladder NUL for each.
static void quiet_streams(void) {
  for (int i = 0; i < 3; i++) {
    if (_get_osfhandle(i) >= 0) continue;
    int nothing = _open("NUL", _O_RDWR | _O_BINARY);
    if (nothing < 0 || nothing == i) continue;
    _dup2(nothing, i);
    _close(nothing);
  }
}

// Words from Windows, as Julia reads them. What `main` gets has lost each letter that the system's old code page lacks.
static char *utf8(const wchar_t *words) {
  int size = WideCharToMultiByte(CP_UTF8, 0, words, -1, NULL, 0, NULL, NULL);
  char *text = calloc(size + 1, 1);
  WideCharToMultiByte(CP_UTF8, 0, words, -1, text, size, NULL, NULL);
  return text;
}

int main(void) {
  int argc = 0;
  wchar_t **given = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!given) return 1;
  char **argv = calloc(argc + 1, sizeof(char *));
  for (int i = 0; i < argc; i++) argv[i] = utf8(given[i]);
  if (argc == 3 && strcmp(argv[1], "--join") == 0) return join(argv[2]);
  quiet_console();
  quiet_streams();
  static wchar_t place[32768];   // the longest path that Windows has
  DWORD len = GetModuleFileNameW(NULL, place, 32768);
  if (len == 0 || len >= 32768) {
    fprintf(stderr, "%s: can't find its own place\n", argv[0]);
    return 1;
  }
  char *exe = utf8(place);
  char *slash = strrchr(exe, '\\');
  if (slash) *slash = '\0';
  size_t size = strlen(exe) + sizeof IMAGE + 2;
  char *image = malloc(size);
  snprintf(image, size, "%s\\" IMAGE, exe);
  return start(argc, argv, image);
}
#else
#include <limits.h>
#include <libgen.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#else
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>

static int pass(int from, int to) {
  char bytes[65536];
  ssize_t n = read(from, bytes, sizeof bytes);
  if (n <= 0) return 0;
  for (ssize_t at = 0; at < n;) {
    ssize_t m = write(to, bytes + at, n - at);
    if (m <= 0) return 0;
    at += m;
  }
  return 1;
}
static int join(const char *path) {
  struct sockaddr_un place = {.sun_family = AF_UNIX};
  if (strlen(path) >= sizeof place.sun_path) return 1;
  strcpy(place.sun_path, path);
  int joined = socket(AF_UNIX, SOCK_STREAM, 0);
  if (joined < 0 || connect(joined, (struct sockaddr *)&place, sizeof place) != 0) return 1;
  struct pollfd both[2] = {{0, POLLIN, 0}, {joined, POLLIN, 0}};
  while (poll(both, 2, -1) > 0) {
    if (both[0].revents && !pass(0, joined)) return 0;
    if (both[1].revents && !pass(joined, 1)) return 0;
  }
  return 0;
}
#endif

int main(int argc, char *argv[]) {
  char exe[PATH_MAX], image[PATH_MAX + 64];
#ifdef __APPLE__
  char raw[PATH_MAX];
  uint32_t size = sizeof raw;
  int found = _NSGetExecutablePath(raw, &size) == 0 && realpath(raw, exe) != NULL;
#else
  if (argc == 3 && strcmp(argv[1], "--join") == 0) return join(argv[2]);
  int found = realpath("/proc/self/exe", exe) != NULL;
#endif
  if (!found) {
    fprintf(stderr, "%s: can't find its own place\n", argv[0]);
    return 1;
  }
  snprintf(image, sizeof image, "%s/../lib/" IMAGE, dirname(exe));
  return start(argc, argv, image);
}
#endif
