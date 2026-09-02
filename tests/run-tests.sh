#!/usr/bin/env bash
#
# clipscp test-suite.
#
# Runs the real script against stubbed `scp` and `xclip` binaries, so nothing
# is sent anywhere and no clipboard/display is needed. Just: tests/run-tests.sh
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIPSCP="$ROOT/clipscp"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/clipscp-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

STUBS="$WORK/stubs"
export CLIP_STORE="$WORK/clipboard"
export FAKE_REMOTE="$WORK/remote"
export SCP_LOG="$WORK/scp.log"
mkdir -p "$STUBS" "$CLIP_STORE" "$FAKE_REMOTE"
: >"$SCP_LOG"

# ------------------------------------------------------------------ stubs ---

cat >"$STUBS/scp" <<'STUB'
#!/usr/bin/env bash
# Fake scp: logs the invocation and drops the file under $FAKE_REMOTE.
set -u
printf '%s\n' "$*" >>"$SCP_LOG"
if [[ -n "${FAKE_SCP_FAIL:-}" ]]; then
    echo "fake scp: connection refused" >&2
    exit 255
fi
args=("$@")
target="${args[-1]}"
unset 'args[-1]'
sources=()
skip=0
for a in ${args[@]+"${args[@]}"}; do
    if ((skip)); then skip=0; continue; fi
    case "$a" in
        -P|-o|-i|-F|-l|-c|-S|-J|-D|-X) skip=1 ;;
        -*) ;;
        *) sources+=("$a") ;;
    esac
done
if [[ -n "${FAKE_SCP_FAIL_ON:-}" && "${sources[0]}" == *"$FAKE_SCP_FAIL_ON" ]]; then
    echo "fake scp: connection lost while sending ${sources[0]}" >&2
    exit 1
fi
remote_path="${target##*:}"
dest="$FAKE_REMOTE$remote_path"
mkdir -p "$(dirname "$dest")"
cp "${sources[0]}" "$dest"
STUB

cat >"$STUBS/xclip" <<'STUB'
#!/usr/bin/env bash
# Fake xclip backed by files in $CLIP_STORE.
set -u
target=""; mode="in"
while (($#)); do
    case "$1" in
        -selection|-sel) shift 2 ;;
        -t|-target)      target="$2"; shift 2 ;;
        -o|-out)         mode="out"; shift ;;
        -i|-in)          mode="in"; shift ;;
        *)               shift ;;
    esac
done
if [[ "$mode" == "out" ]]; then
    if [[ "$target" == "TARGETS" ]]; then
        [[ -f "$CLIP_STORE/TARGETS" ]] || exit 1
        cat "$CLIP_STORE/TARGETS"
        exit 0
    fi
    f="$CLIP_STORE/${target//[^A-Za-z0-9._-]/_}"
    [[ -f "$f" ]] || exit 1
    cat "$f"
else
    cat >"$CLIP_STORE/OUT"
fi
STUB

chmod +x "$STUBS/scp" "$STUBS/xclip"
export PATH="$STUBS:$PATH"
export DISPLAY=":0"
unset WAYLAND_DISPLAY CLIPSCP_HOST CLIPSCP_REMOTE_DIR

# A PATH with the usual tools but no clipboard binary at all.
NOBIN="$WORK/nobin"; mkdir -p "$NOBIN"
for b in bash date mktemp chmod cat grep sed; do
    ln -sf "$(command -v "$b")" "$NOBIN/$b"
done
ln -sf "$STUBS/scp" "$NOBIN/scp"

# ---------------------------------------------------------------- harness ---

PASS=0; FAIL=0
CURRENT=""
OUT=""; STATUS=0

start() { CURRENT="$1"; : >"$SCP_LOG"; rm -rf "$CLIP_STORE" "$FAKE_REMOTE"; mkdir -p "$CLIP_STORE" "$FAKE_REMOTE"; }

clip_put() { # clip_put <mime> <content>
    printf '%s\n' "$1" >>"$CLIP_STORE/TARGETS"
    printf '%s' "$2" >"$CLIP_STORE/${1//[^A-Za-z0-9._-]/_}"
}

run() { OUT="$("$CLIPSCP" "$@" 2>&1)"; STATUS=$?; }

report() { # report <ok|ko> <message>
    if [[ "$1" == "ok" ]]; then
        PASS=$((PASS + 1))
        printf '  \033[0;32mok\033[0m   %s\n' "$CURRENT${2:+ - $2}"
    else
        FAIL=$((FAIL + 1))
        printf '  \033[0;31mFAIL\033[0m %s\n' "$CURRENT${2:+ - $2}"
        printf '       output: %s\n' "${OUT//$'\n'/ | }"
    fi
}

assert_status() { [[ "$STATUS" == "$1" ]] && report ok "exit $1" || report ko "expected exit $1, got $STATUS"; }
assert_out()    { [[ "$OUT" == *"$1"* ]] && report ok "output contains '$1'" || report ko "output missing '$1'"; }
assert_file()   { [[ -f "$FAKE_REMOTE$1" ]] && report ok "remote $1" || report ko "remote $1 missing (have: $(cd "$FAKE_REMOTE" && find . -type f | tr '\n' ' '))"; }
assert_content(){ local got; got="$(cat "$FAKE_REMOTE$1" 2>/dev/null)"; [[ "$got" == "$2" ]] && report ok "content of $1" || report ko "content of $1 is '$got', expected '$2'"; }
assert_clip()   { local got; got="$(cat "$CLIP_STORE/OUT" 2>/dev/null)"; [[ "$got" == "$1" ]] && report ok "clipboard='$1'" || report ko "clipboard is '$got', expected '$1'"; }
assert_no_clip(){ [[ ! -f "$CLIP_STORE/OUT" ]] && report ok "clipboard untouched" || report ko "clipboard was written: $(cat "$CLIP_STORE/OUT")"; }
assert_log()    { grep -qF -- "$1" "$SCP_LOG" && report ok "scp args contain '$1'" || report ko "scp args '$(cat "$SCP_LOG")' missing '$1'"; }
assert_local()  { [[ -f "$1" ]] && report ok "local ${1##*/} kept" || report ko "local $1 is gone"; }
assert_no_local(){ [[ ! -e "$1" ]] && report ok "local ${1##*/} removed" || report ko "local $1 still exists"; }
assert_no_out() { [[ "$OUT" != *"$1"* ]] && report ok "output lacks '$1'" || report ko "output unexpectedly contains '$1'"; }
# shellcheck disable=SC2206  # the unquoted $1 is the point: it is a glob pattern
assert_glob()   { local m=("$FAKE_REMOTE"$1); [[ -f "${m[0]}" ]] && report ok "remote matches $1" || report ko "no remote file matching $1"; }
# shellcheck disable=SC2206
glob_one()      { local m=("$FAKE_REMOTE"$1); printf '%s' "${m[0]#"$FAKE_REMOTE"}"; }

echo "clipscp test-suite"

# ------------------------------------------------------------------ tests ---

start "file argument"
echo "hello" >"$WORK/doc.txt"
CLIPSCP_HOST="user@server" run "$WORK/doc.txt"
assert_status 0
assert_file "/tmp/doc.txt"
assert_content "/tmp/doc.txt" "hello"
assert_clip "/tmp/doc.txt"
assert_log "user@server:/tmp/doc.txt"

start "clipboard image wins over text"
clip_put "text/plain" "some text"
clip_put "image/png" "PNGDATA"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.png"
assert_content "$(glob_one '/tmp/clip-*.png')" "PNGDATA"
assert_clip "$(glob_one '/tmp/clip-*.png')"

start "clipboard jpeg keeps its extension"
clip_put "image/jpeg" "JPEGDATA"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.jpg"

start "clipboard text becomes .txt"
clip_put "UTF8_STRING" "línea uno"
clip_put "text/plain" "línea uno"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.txt"
assert_content "$(glob_one '/tmp/clip-*.txt')" "línea uno"

start "clipboard files (text/uri-list) are sent as-is"
mkdir -p "$WORK/src"
echo "A" >"$WORK/src/a.txt"
echo "B" >"$WORK/src/my report.pdf"
clip_put "text/uri-list" "file://$WORK/src/a.txt
file://${WORK// /%20}/src/my%20report.pdf"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_file "/tmp/a.txt"
assert_content "/tmp/a.txt" "A"
assert_file "/tmp/my_report.pdf"
assert_clip "/tmp/a.txt /tmp/my_report.pdf"

start "GNOME Files copy (x-special/gnome-copied-files)"
mkdir -p "$WORK/src"; echo "A" >"$WORK/src/a.txt"
clip_put "x-special/gnome-copied-files" "copy
file://$WORK/src/a.txt"
clip_put "UTF8_STRING" "file://$WORK/src/a.txt"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_file "/tmp/a.txt"
assert_clip "/tmp/a.txt"

start "older Nautilus file list arriving as plain text"
clip_put "text/plain" "x-special/nautilus-clipboard
copy
file://$WORK/src/a.txt"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_file "/tmp/a.txt"
assert_clip "/tmp/a.txt"

start "http:// in the clipboard is treated as text"
clip_put "text/uri-list" "https://example.com/x"
clip_put "text/plain" "https://example.com/x"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.txt"
assert_content "$(glob_one '/tmp/clip-*.txt')" "https://example.com/x"

start "text/html only -> .html"
clip_put "text/html" "<b>hola</b>"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.html"

start "text/html + text/plain -> .txt"
clip_put "text/html" "<b>hola</b>"
clip_put "text/plain" "hola"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.txt"
assert_content "$(glob_one '/tmp/clip-*.txt')" "hola"

start "a directory in the clipboard is reported as such"
mkdir -p "$WORK/src/folder"
clip_put "text/uri-list" "file://$WORK/src/folder"
CLIPSCP_HOST="user@server" run
assert_status 1
assert_out "Directories are not supported"

start "the clipboard points at a file that is gone"
clip_put "text/uri-list" "file://$WORK/src/vanished.txt"
CLIPSCP_HOST="user@server" run
assert_status 1
assert_out "File not found"

start "PDF flavour in the clipboard"
clip_put "application/pdf" "%PDF-1.4"
clip_put "text/plain" "ignored"
CLIPSCP_HOST="user@server" run
assert_status 0
assert_glob "/tmp/clip-*.pdf"

start "no host configured"
clip_put "text/plain" "x"
run
assert_status 1
assert_out "No destination host"

start "--host overrides CLIPSCP_HOST"
echo "x" >"$WORK/doc.txt"
CLIPSCP_HOST="env@wrong" run --host "user@right" "$WORK/doc.txt"
assert_status 0
assert_log "user@right:/tmp/doc.txt"

start "port in user@host:port"
CLIPSCP_HOST="user@server:2222" run "$WORK/doc.txt"
assert_status 0
assert_log "-P 2222"
assert_log "user@server:/tmp/doc.txt"

start "IPv6 host with port"
run --host "[2001:db8::1]:2222" "$WORK/doc.txt"
assert_status 0
assert_log "-P 2222"
assert_log "[2001:db8::1]:/tmp/doc.txt"

start "--dir changes the remote directory"
CLIPSCP_HOST="user@server" run --dir /var/tmp "$WORK/doc.txt"
assert_status 0
assert_file "/var/tmp/doc.txt"
assert_clip "/var/tmp/doc.txt"

start "CLIPSCP_REMOTE_DIR is honoured"
CLIPSCP_HOST="user@server" CLIPSCP_REMOTE_DIR="/home/joan/inbox" run "$WORK/doc.txt"
assert_status 0
assert_file "/home/joan/inbox/doc.txt"

start "--name renames and sanitizes"
CLIPSCP_HOST="user@server" run --name "weird name;rm -rf.txt" "$WORK/doc.txt"
assert_status 0
assert_file "/tmp/weird_name_rm_-rf.txt"

start "--ext forces the clipboard extension"
clip_put "text/plain" "# title"
CLIPSCP_HOST="user@server" run --ext md
assert_status 0
assert_glob "/tmp/clip-*.md"

start "--no-clip leaves the clipboard alone"
CLIPSCP_HOST="user@server" run --no-clip "$WORK/doc.txt"
assert_status 0
assert_file "/tmp/doc.txt"
assert_no_clip

start "--quiet prints only the remote path"
CLIPSCP_HOST="user@server" run --quiet "$WORK/doc.txt"
assert_status 0
[[ "$OUT" == "/tmp/doc.txt" ]] && report ok "stdout is the bare path" || report ko "stdout is '$OUT'"

start "stdin with -"
printf 'piped\n' >"$WORK/pipe.txt"
OUT="$(CLIPSCP_HOST="user@server" "$CLIPSCP" - --name piped.log <"$WORK/pipe.txt" 2>&1)"; STATUS=$?
assert_status 0
assert_content "/tmp/piped.log" "piped"

start "several files in one call"
echo "1" >"$WORK/one.txt"; echo "2" >"$WORK/two.txt"
CLIPSCP_HOST="user@server" run "$WORK/one.txt" "$WORK/two.txt"
assert_status 0
assert_file "/tmp/one.txt"
assert_file "/tmp/two.txt"
assert_clip "/tmp/one.txt /tmp/two.txt"

start "--move deletes the local file after a successful upload"
echo "gone" >"$WORK/mv.txt"
CLIPSCP_HOST="user@server" run --move "$WORK/mv.txt"
assert_status 0
assert_content "/tmp/mv.txt" "gone"
assert_no_local "$WORK/mv.txt"
assert_out "Removed: $WORK/mv.txt"
assert_clip "/tmp/mv.txt"

start "-m keeps the local file when scp fails"
echo "safe" >"$WORK/mv.txt"
FAKE_SCP_FAIL=1 CLIPSCP_HOST="user@server" run -m "$WORK/mv.txt"
assert_status 1
assert_out "scp to user@server failed"
assert_local "$WORK/mv.txt"

start "--move with several files stops at the failing one"
echo "1" >"$WORK/one.txt"; echo "2" >"$WORK/two.txt"; echo "3" >"$WORK/three.txt"
FAKE_SCP_FAIL_ON="two.txt" CLIPSCP_HOST="user@server" run --move "$WORK/one.txt" "$WORK/two.txt" "$WORK/three.txt"
assert_status 1
assert_file "/tmp/one.txt"
assert_no_local "$WORK/one.txt"
assert_local "$WORK/two.txt"
assert_local "$WORK/three.txt"
[[ ! -f "$FAKE_REMOTE/tmp/three.txt" ]] && report ok "three.txt was not uploaded" || report ko "three.txt was uploaded after a failure"

start "--move deletes files copied from a file manager"
mkdir -p "$WORK/src"; echo "A" >"$WORK/src/a.txt"; echo "B" >"$WORK/src/b.txt"
clip_put "text/uri-list" "file://$WORK/src/a.txt
file://$WORK/src/b.txt"
CLIPSCP_HOST="user@server" run --move
assert_status 0
assert_file "/tmp/a.txt"
assert_file "/tmp/b.txt"
assert_no_local "$WORK/src/a.txt"
assert_no_local "$WORK/src/b.txt"

start "--move is a no-op for clipboard content"
clip_put "image/png" "PNGDATA"
CLIPSCP_HOST="user@server" run --move
assert_status 0
assert_glob "/tmp/clip-*.png"
assert_no_out "Removed"

start "--move is a no-op for stdin"
printf 'piped\n' >"$WORK/pipe.txt"
OUT="$(CLIPSCP_HOST="user@server" "$CLIPSCP" --move - --name piped.log <"$WORK/pipe.txt" 2>&1)"; STATUS=$?
assert_status 0
assert_content "/tmp/piped.log" "piped"
assert_no_out "Removed"
assert_local "$WORK/pipe.txt"

if [[ $EUID -ne 0 ]]; then
    start "--move warns when the local file cannot be removed"
    mkdir -p "$WORK/locked"; echo "stuck" >"$WORK/locked/mv.txt"; chmod 555 "$WORK/locked"
    CLIPSCP_HOST="user@server" run --move "$WORK/locked/mv.txt"
    assert_status 1
    assert_content "/tmp/mv.txt" "stuck"
    assert_local "$WORK/locked/mv.txt"
    assert_out "Warning: Uploaded, but could not remove the local file"
    assert_clip "/tmp/mv.txt"
    OUT="$(CLIPSCP_HOST="user@server" "$CLIPSCP" --quiet --move "$WORK/locked/mv.txt" 2>/dev/null)"; STATUS=$?
    assert_status 1
    [[ "$OUT" == "/tmp/mv.txt" ]] && report ok "--quiet stdout is still the bare path" || report ko "--quiet stdout is '$OUT'"
    chmod 755 "$WORK/locked"
fi

start "missing file"
CLIPSCP_HOST="user@server" run "$WORK/nope.txt"
assert_status 1
assert_out "File not found"

start "directory argument is rejected"
CLIPSCP_HOST="user@server" run "$WORK/src"
assert_status 1
assert_out "Directories are not supported"

start "empty clipboard"
CLIPSCP_HOST="user@server" run
assert_status 1
assert_out "clipboard is empty"

start "scp failure is reported"
FAKE_SCP_FAIL=1 CLIPSCP_HOST="user@server" run "$WORK/doc.txt"
assert_status 1
assert_out "scp to user@server failed"

start "unknown option"
CLIPSCP_HOST="user@server" run --bogus
assert_status 1
assert_out "Unknown option"

start "--host without a value"
run --host
assert_status 1
assert_out "requires a value"

start "--targets lists the clipboard flavours"
clip_put "image/png" "PNGDATA"
run --targets
assert_status 0
assert_out "backend: xclip"
assert_out "image/png"

start "--help and --version"
run --help
assert_status 0
assert_out "clipscp [options]"
run --version
assert_status 0
assert_out "clipscp 1."

start "no clipboard tool available"
PATH="$NOBIN" run --targets
assert_status 1
assert_out "No clipboard tool found"

# ----------------------------------------------------------------- result ---

echo
if ((FAIL)); then
    printf '\033[0;31m%d passed, %d failed\033[0m\n' "$PASS" "$FAIL"
    exit 1
fi
printf '\033[0;32m%d passed, 0 failed\033[0m\n' "$PASS"
