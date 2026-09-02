# AGENT.md

Context for AI agents (and humans) working on this repo.

## What this is

`clipscp` is a single Bash script that sends the clipboard — or any file — to a remote host
over `scp` and then writes the resulting remote path back into the clipboard. Target use case:
working over SSH (remote shells, coding agents like Claude Code / OpenCode) where the remote
side cannot reach the local clipboard.

Inspired by [clipssh](https://github.com/samuellawrentz/clipssh), which only handles clipboard
screenshots over `ssh`. `clipscp` adds: any clipboard flavour (image, text, files, PDF…), file
and stdin arguments, `scp` transport, and configurable remote directory.

## Layout

```
clipscp              the whole tool; no dependencies beyond bash + coreutils + scp
install.sh           copies clipscp into /usr/local/bin or ~/.local/bin, checks deps
tests/run-tests.sh   test-suite; stubs scp and xclip, no network, no display
README.md            user-facing docs (English)
AGENT.md             this file
```

There is no build step, no package manifest and no CI yet. `clipscp` is the artifact.

## Conventions

* Bash with `set -euo pipefail`; target bash 4+ (`${array[@]+"${array[@]}"}` where empty arrays
  could bite on macOS bash 3.2).
* `shellcheck -S warning clipscp tests/run-tests.sh` must exit 0. Intentional exceptions carry
  an inline `# shellcheck disable=` with a reason.
* User-visible strings are English. Errors go through `die` (stderr, exit 1), progress through
  `info` (stderr, silenced by `--quiet`), results through `ok` (stdout).
* `--quiet` must print the remote path and nothing else on stdout — it is the scriptable
  interface.

## Design decisions worth keeping

* **`scp`, not `ssh 'cat >file'`.** Gives progress, `-p` mode preservation and works with the
  SFTP-based `scp` of OpenSSH 9+.
* **Remote names are sanitized to `[A-Za-z0-9._-]`.** OpenSSH 8 (`scp` protocol) puts the
  remote path through a remote shell while OpenSSH 9+ (SFTP) does not, so quoting rules differ
  between versions. Restricting the charset sidesteps the whole problem — no quoting is needed
  and nothing in a name can be interpreted remotely.
* **Clipboard temp files are `chmod 600` and copied with `scp -p`.** The default remote `/tmp`
  is world-readable. Files given as arguments keep their own mode on purpose.
* **Clipboard priority: image → copied files → PDF/RTF/CSV/JSON → plain text → HTML.** A
  copied image usually also advertises `text/html` and `text/plain`, so the order matters.
  HTML only gets `.html` when there is no plain-text flavour at all (browsers always offer
  both, and the user asked for `.txt` there). A `text/uri-list` that is not a `file://` URI
  (e.g. a copied browser link) falls back to text.
* **File-manager copies come in three shapes**, all funnelled through `stage_uri_blob`:
  `text/uri-list`, `x-special/gnome-copied-files` (`copy\nfile:///…`, what GNOME Files
  actually publishes) and the older Nautilus list that arrives inside `text/plain` behind an
  `x-special/nautilus-clipboard` marker line. Verified against real GNOME clipboards.
* **Backends are behind three functions**: `clip_targets`, `clip_read <mime> <file>`,
  `clip_write <text>`. Add a backend there and nothing else changes. Current ones: `wayland`
  (wl-clipboard), `xclip`, `xsel` (text only), `macos` (pbpaste/pbcopy/pngpaste/osascript).
* **Reading line-oriented clipboard data uses `while read … || [[ -n "$line" ]]`.** X11 hands
  over `text/uri-list` without a trailing newline; the naive loop drops the last file.
* **`user@host:port` is parsed by the script**, IPv6 literals in brackets included, and turned
  into `scp -P`. Everything else (aliases, keys, ProxyJump) is delegated to `~/.ssh/config`.
* **`--move` deletes per file, right after that file's `scp` returns 0.** The loop already
  `die`s on the first failure, so the invariant is simple: a local file is gone iff it is on
  the remote; later files are untouched. Files staged under `WORKDIR` (clipboard content,
  stdin) are skipped — the trap removes them anyway. A failed `rm` after a successful upload
  is a `warn` (stderr, not silenced by `--quiet`) plus exit 1, never a `die`: the file is
  already remote and the path is already in the clipboard. Deliberately no env var, no
  confirmation prompt, no trash, and `cut` in `x-special/gnome-copied-files` is *not*
  honoured — an explicit flag is the only way to delete anything.

## Testing

```bash
tests/run-tests.sh          # 123 assertions, ~1s, no network
```

The suite puts fake `scp` and `xclip` binaries first in `PATH`:

* fake `scp` logs its argv to `$SCP_LOG` and copies the file under `$FAKE_REMOTE`, so remote
  paths, ports and flags can be asserted. `FAKE_SCP_FAIL=1` simulates a failed transfer; `FAKE_SCP_FAIL_ON=<suffix>` fails only the source whose path ends with it.
* fake `xclip` serves flavours from files in `$CLIP_STORE` (`TARGETS` lists them, one file per
  MIME type with `/` and other characters replaced by `_`) and records what was copied back
  into `$CLIP_STORE/OUT`.

Add a test for every behaviour change; `start "<name>"` resets the fake clipboard, the fake
remote and the scp log.

## Manual check on a real machine

The stubs cannot cover the real X11/Wayland/macOS plumbing. When touching a backend:

```bash
clipscp --targets                     # what the clipboard really offers
CLIPSCP_HOST=user@host clipscp        # copy an image, then plain text, then a file
```

Note that `xclip`/`xsel` hold the X11 selection in a background process: if the owning process
dies, the copied path disappears from the clipboard. That is X11, not a bug here.

## Release

Bump `VERSION` in `clipscp`, tag `vX.Y.Z`, push. `install.sh` always pulls `main`.
