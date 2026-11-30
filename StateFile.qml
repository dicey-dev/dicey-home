import QtQuick
import Quickshell
import Quickshell.Io

// One small state file under $XDG_STATE_HOME/omarchy/dicey.home, read and
// replaced without following symlinks.
//
// Quickshell's FileView saves through QSaveFile, which resolves a symlink at the
// final path (even a dangling one) and overwrites its target. This helper instead
// opens the state directory with O_NOFOLLOW and requires the user to own it,
// reads only a regular file opened with O_NOFOLLOW, and saves by creating a
// fresh O_EXCL|O_NOFOLLOW temp file in that directory, then renaming it over the
// final name: rename(2) replaces a planted symlink rather than writing through it.
// Saves are serialized; the newest pending text wins.
QtObject {
  id: file
  required property string directory
  required property string name
  property int maxBytes: 1048576
  readonly property string path: directory + "/" + name
  property bool saving: false
  property bool hasPending: false
  property string pendingText: ""
  property string writingText: ""

  signal loaded(string content)
  signal loadFailed()
  signal saved()
  signal saveFailed()

  // Exit codes: 0 ok, 3 missing, 4 unsafe (symlink, foreign owner, not a regular
  // file), 5 too large, 2 bad arguments. Kept free of backticks and "${".
  readonly property string script: `
import os, stat, sys
mode, directory, name, limit = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
if not name or name in (".", "..") or "/" in name or "\\0" in name or mode not in ("load", "save"):
    sys.exit(2)
if mode == "save":
    os.makedirs(directory, mode=0o700, exist_ok=True)
try:
    dfd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
except FileNotFoundError:
    sys.exit(3)
except OSError:
    sys.exit(4)
if os.fstat(dfd).st_uid != os.geteuid():
    sys.exit(4)
if mode == "load":
    try:
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC, dir_fd=dfd)
    except FileNotFoundError:
        sys.exit(3)
    except OSError:
        sys.exit(4)
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid():
        sys.exit(4)
    chunks, size = [], 0
    while size <= limit:
        chunk = os.read(fd, 65536)
        if not chunk:
            break
        chunks.append(chunk)
        size += len(chunk)
    if size > limit:
        sys.exit(5)
    sys.stdout.buffer.write(b"".join(chunks))
    sys.exit(0)
data = sys.stdin.buffer.read(limit + 1)
if len(data) > limit:
    sys.exit(5)
temp = ".%s.%d.tmp" % (name, os.getpid())
fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=dfd)
try:
    view = memoryview(data)
    while view:
        view = view[os.write(fd, view):]
    os.fsync(fd)
    os.close(fd)
    fd = -1
    os.replace(temp, name, src_dir_fd=dfd, dst_dir_fd=dfd)
except BaseException:
    if fd >= 0:
        os.close(fd)
    try:
        os.unlink(temp, dir_fd=dfd)
    except OSError:
        pass
    raise
os.fsync(dfd)
`

  function command(mode) {
    return ["python3", "-I", "-S", "-B", "-c", file.script, mode, file.directory, file.name, String(file.maxBytes)]
  }

  function save(text) {
    file.pendingText = String(text)
    file.hasPending = true
    if (!file.saving) file.flush()
  }

  function flush() {
    if (!file.hasPending) return
    file.writingText = file.pendingText
    file.hasPending = false
    file.saving = true
    writer.stdinEnabled = true
    writer.running = true
  }

  property Process reader: Process {
    command: file.command("load")
    running: true
    stdout: StdioCollector { id: readText; waitForEnd: true }
    onExited: function(code) {
      if (code === 0) file.loaded(readText.text)
      else file.loadFailed()
    }
  }

  property Process writer: Process {
    id: writer
    command: file.command("save")
    stdinEnabled: true
    onStarted: {
      writer.write(file.writingText)
      writer.stdinEnabled = false
    }
    onExited: function(code) {
      file.saving = false
      if (code === 0) file.saved()
      else file.saveFailed()
      if (file.hasPending) Qt.callLater(file.flush)
    }
  }
}
