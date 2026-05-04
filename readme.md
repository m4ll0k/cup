# cup

Save the previous shell command as a reusable named function. One C file.
No dependencies. ~50 KB binary.

```
$ node scanner.js --url "https://example.com" --v8-string-ops
$ cup save scan -- https://example.com
saved: scan <arg>
$ scan https://google.com
# runs: node scanner.js --url "https://google.com" --v8-string-ops
```


## why this tool

You just typed a long command, watched it work, and you know you'll want it
again with one piece swapped out. You have three options today:

1. Retype it from history with arrow keys, edit the URL, hit enter.
2. Open `~/.zshrc`, write a function, source the file, run it.
3. Use shell history search, find the line, edit it, run it.

`cup` collapses (2) into one command, after the fact. You don't need to
plan ahead. You don't need to open your dotfiles. The previous command
becomes a function with a name, optionally with one argument substituted in.


## examples

Save a command verbatim, then re-run it later:

```
$ git log --oneline -20 --author=alice
$ cup save recent
saved: recent
$ recent
# runs the same git log command
```

Save a command with one piece you want to swap each time:

```
$ ls -la /tmp
$ cup save peek -- /tmp
saved: peek <arg>
$ peek ~/Downloads
# runs: ls -la ~/Downloads
$ peek /etc
# runs: ls -la /etc
```

Save a command containing a URL, swap the URL each time:

```
$ curl -sS -H "Accept: application/json" "https://api.example.com/v1/status"
$ cup save status -- https://api.example.com/v1/status
saved: status <arg>
$ status https://api.staging.example.com/v1/status
```


## install

### macOS

Build from source (requires Xcode command line tools — `xcode-select --install`):

```sh
git clone https://github.com/m4ll0k/cup
cd cup
make release
sudo install -m 0755 cup /usr/local/bin/cup
```

Then add this to the end of `~/.zshrc` (or `~/.bashrc`):

```sh
eval "$(cup init zsh)"   # or: eval "$(cup init bash)"
```

Open a new terminal, or `source ~/.zshrc` in the current one. Verify with
`cup doctor`.

### Linux (Ubuntu, Debian, Fedora — glibc)

```sh
sudo apt install -y gcc make    # Debian/Ubuntu
# sudo dnf install -y gcc make  # Fedora
git clone https://github.com/m4ll0k/cup
cd cup
make release
sudo install -m 0755 cup /usr/local/bin/cup
```

Then add `eval "$(cup init bash)"` (or `zsh`) to your shell rc.

### Alpine (musl) or any Linux via static binary

```sh
apk add gcc musl-dev make    # Alpine
git clone https://github.com/m4ll0k/cup
cd cup
gcc -std=c11 -Os -static -o cup cup.c
strip --strip-all cup
sudo install -m 0755 cup /usr/local/bin/cup
```

The static musl binary is around 76 KB and has no runtime dependencies. You
can copy it to any Linux box.

### WSL2

Use the Linux instructions inside WSL2. Native PowerShell and cmd.exe are
not supported.


## usage

```
cup init bash|zsh             emit shell snippet (eval the output once in your rc)
cup save <name>               save the previous command verbatim
cup save <name> -- <token>    save with one placeholder substitution
cup ls                        list saved commands
cup show <name>               show a saved command's template + origin
cup rm <name>                 remove a saved command
cup doctor                    diagnose installation
cup uninstall                 remove generated files
cup --version                 print version
cup --help                    this message
```

`cup save <name> -- <token>` means: find `<token>` in the previous command
exactly once, replace it with `$1`. The token must:

- appear exactly once (zero or two-or-more matches are refused, with the
  offsets shown so you can pick a more specific substring),
- not sit inside single quotes or `$'...'` quotes (those don't expand `$1`).


## build

### macOS or Linux

```sh
make             # debug build with ASan + UBSan -> ./cup-debug
make release     # size-optimized stripped release -> ./cup
make static      # static musl build via musl-gcc -> ./cup-static
make test        # run the test suite (T1..T33)
make clean       # remove build artifacts
```

### Build a static Linux binary from a Mac (cross-compile via Docker)

```sh
make static-docker
# builds inside alpine:3.19 and writes ./cup-static (Linux x86_64)
```

### Run the test suite inside a clean Linux container

```sh
docker run --rm -v "$PWD":/src:ro ubuntu:24.04 bash -c '
  apt-get update -qq && apt-get install -y -qq gcc make bash zsh
  mkdir /b && cp -r /src/* /b/ && cd /b && rm -rf cup cup-debug *.dSYM
  make && ./tests/run.sh'
```


## files

```
~/.config/cup/commands.json    source of truth (JSON, mode 0600)
~/.config/cup/aliases.sh       generated, sourced by your shell
~/.config/cup/cup.lock         flock target during writes
```

`$XDG_CONFIG_HOME` is honored if set.


## limitations

- One placeholder per command. If you need two arguments, write a real
  function in your dotfiles.
- The token to replace must appear exactly once in the captured command.
- Multi-line commands and heredocs are not supported.
- Saved names cannot shadow PATH commands without `--force`, and cannot be
  shell reserved words or builtins.
- Windows native shells (PowerShell, cmd.exe) are not supported. Use WSL2.
- For the wrapper to capture the right command, your shell must append
  history synchronously. zsh: `setopt INC_APPEND_HISTORY`. bash:
  `shopt -s histappend` and add `history -a` to `PROMPT_COMMAND`. `cup
  doctor` reports this as an advisory line.


## honesty

This tool was vibe-coded with Claude (Anthropic Opus 4.7) over a single
weekend session. I wrote the spec and the limitations I cared about; the
model wrote the C, the Makefile, the test suite, and most of this README.
I manually ran the demo in a fresh terminal on macOS and reviewed the
diffs.

What's actually been verified:

- 1496 lines of C, single file, no external dependencies.
- Compiles clean under `-std=c11 -pedantic -Wall -Wextra -Wpedantic
  -Wshadow -Wconversion -Wstrict-prototypes -Wmissing-prototypes
  -Wcast-qual` with Apple clang and GCC 13.
- 34 tests pass on macOS arm64 under ASan + UBSan.
- 32 tests pass on Ubuntu 24.04 (glibc) under ASan + UBSan inside Docker.
- 31 tests pass on Alpine 3.19 (musl) inside Docker (T19 skipped because
  the container runs as root, T20 skipped because Alpine doesn't ship
  libubsan, T25 skipped because no docker-in-docker).
- Release binary sizes: 52 KB on macOS arm64, 35 KB on Linux glibc x86_64,
  76 KB static musl x86_64.

What hasn't been independently audited: the C code. If you find a bug,
please file an issue with steps to reproduce.


## license

MIT. See LICENSE.
