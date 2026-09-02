# clipscp

Send whatever is in your clipboard — or any file — to a remote host with `scp`, and get the
remote path back in your clipboard, ready to paste.

```console
$ clipscp                       # a screenshot is in the clipboard
Uploaded: joan@devbox:/tmp/clip-20260815-101500.png
Path copied to the clipboard - just paste it.
```

## The problem

You are working on a remote box over SSH — a shell, an editor, a coding agent like Claude Code
or OpenCode. You copy a screenshot, a stack trace or a PDF on your laptop and… the remote side
has no idea your clipboard exists.

## The solution

`clipscp` writes the clipboard to a temporary file with the right extension, `scp`s it to
`/tmp` on the remote host, and replaces your clipboard with the remote path. Paste it into the
remote shell (or into your agent's prompt, which will happily read the file) and carry on.

## Install

```bash
git clone https://github.com/jfisbein/clipscp.git
cd clipscp
./install.sh
```

Or in one line:

```bash
curl -fsSL https://raw.githubusercontent.com/jfisbein/clipscp/main/install.sh | bash
```

The installer drops the script in `/usr/local/bin` when writable, otherwise in `~/.local/bin`
(override with `CLIPSCP_INSTALL_DIR`).

## Usage

```bash
export CLIPSCP_HOST=joan@devbox        # put this in ~/.zshrc or ~/.bashrc

clipscp                                # send the clipboard
clipscp report.pdf                      # send a file           -> /tmp/report.pdf
clipscp a.log b.log                     # send several files
clipscp --host root@nas ~/photo.jpg     # one-off destination
clipscp --move build.log                # send, then delete the local file
journalctl -u nginx | clipscp -         # send stdin            -> /tmp/clip-….txt
```

What ends up on the other side depends on what the clipboard holds:

| Clipboard content                     | Remote file                     |
|---------------------------------------|---------------------------------|
| Screenshot / image                     | `/tmp/clip-20260815-101500.png` (`.jpg`, `.gif`, `.webp`… as appropriate) |
| Plain text                             | `/tmp/clip-20260815-101500.txt` |
| Files copied in a file manager         | `/tmp/<original name>` for each one |
| PDF, RTF, CSV, JSON flavours           | `/tmp/clip-….pdf`, `.rtf`, …    |
| HTML with no plain-text flavour        | `/tmp/clip-….html`              |

Copied files are picked up from `text/uri-list` and from the GNOME Files flavours
(`x-special/gnome-copied-files` and the older plain-text Nautilus list), so a plain
Ctrl+C in your file manager works.

Not sure what your clipboard is offering? Ask:

```console
$ clipscp --targets
backend: xclip
targets:
  TIMESTAMP
  TARGETS
  image/png
  text/html
```

## Options

| Option | Meaning |
|--------|---------|
| `-H`, `--host HOST` | Destination, overrides `$CLIPSCP_HOST`. Accepts `user@host`, an `ssh_config` alias, and `user@host:port` |
| `-d`, `--dir DIR`   | Remote directory (default `/tmp`, or `$CLIPSCP_REMOTE_DIR`) |
| `-n`, `--name NAME` | Remote file name (single file only) |
| `-e`, `--ext EXT`   | Force the extension used for clipboard content |
| `-m`, `--move`      | Move instead of copy: delete each local file once its upload succeeds |
| `--no-clip`         | Do not touch the clipboard afterwards |
| `--targets`         | Show the detected backend and clipboard MIME types |
| `-q`, `--quiet`     | Print only the resulting remote path (handy in scripts) |
| `-h`, `--help` / `-V`, `--version` | The usual |

### Moving instead of copying

`--move` (`-m`) deletes each local file right after its own `scp` succeeds, so a file is gone
locally if and only if it is on the remote host. If a transfer fails, that file and the ones
after it stay where they were. It applies to files given as arguments and to files copied from
a file manager; clipboard content and stdin have nothing to delete and are unaffected. If the
upload works but the local file cannot be removed (read-only directory, for example),
`clipscp` warns on stderr, still hands you the remote path, and exits with status 1.

## Environment

| Variable | Meaning |
|----------|---------|
| `CLIPSCP_HOST` | Default destination host |
| `CLIPSCP_REMOTE_DIR` | Default remote directory (default `/tmp`) |

### Hosts, ports and keys

`clipscp` shells out to your system `scp`, so everything in `~/.ssh/config` just works:

```sshconfig
Host devbox
    HostName devbox.example.com
    User joan
    Port 2222
    IdentityFile ~/.ssh/id_ed25519
```

```bash
export CLIPSCP_HOST=devbox
```

A port can also be given inline: `clipscp --host joan@devbox.example.com:2222`.

## How it works

1. Reads the clipboard flavours (`xclip -t TARGETS`, `wl-paste --list-types`, `clipboard info`)
   and picks the most useful one: image → copied files → PDF/RTF/CSV/JSON → plain text →
   HTML. A copied image also advertises `text/html` and `text/plain`, so the order matters.
2. Writes it to a private temp file with a matching extension, mode `0600`.
3. `scp -p` to `$CLIPSCP_REMOTE_DIR` (default `/tmp`) on the destination host.
4. Puts the remote path back in the clipboard.

Remote names are reduced to `[A-Za-z0-9._-]` (`my report.pdf` → `my_report.pdf`), so nothing
in a file name can be interpreted by the remote side. Clipboard files travel as `0600`,
because the default `/tmp` is world-readable and your screenshot is nobody else's business.
Files you pass as arguments keep their own permissions.

## Requirements

* `scp` (OpenSSH) and access to the remote host
* Linux X11: `xclip` (`sudo apt install xclip`) — `xsel` also works, text only
* Linux Wayland: `wl-clipboard` (`sudo apt install wl-clipboard`)
* macOS: `pngpaste` for images (`brew install pngpaste`); text works out of the box

## Tests

No remote host and no display needed — `scp` and `xclip` are stubbed:

```bash
tests/run-tests.sh
```

## Credits

Inspired by [clipssh](https://github.com/samuellawrentz/clipssh) by Samuel Lawrentz, which
does the screenshot half of this over `ssh`.

## License

MIT
