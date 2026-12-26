"""Draws a chat photo again in a process of its own that has given up nearly every right.

Started by `chat_media_photo.py` as `python -I chat_media_decoder.py`: a JPEG on stdin, the new pictures
on stdout. The image library is C code that reads bytes from strangers, so it is treated as if it could
be taken over: by then this process can open no file and no connection, start no program and read the
memory of no other process, it has no environment, and its time and memory are limited.

`python -I chat_media_decoder.py probe` tries all of that instead and prints what still worked, or "none".

The server imports only the constants from here. Pillow is imported in `main`, never in the server.
"""

from __future__ import annotations

import ctypes
import errno
import os
import resource
import socket
import struct
import sys
import warnings
from io import BytesIO

MAX_INPUT = 2_000_000
MAX_SIDE = 2048
MAX_FULL = 1_800_000  # the app refuses files over 2 MB
THUMB_SIDE = 640
HEAD = struct.Struct(">HH3sII")  # width, height, average colour, length of full, length of thumb
EXIT_BROKEN, EXIT_TOO_LARGE = 2, 3

_NOBODY = 65534
_LIMITS = (
    (resource.RLIMIT_CPU, 5),
    (resource.RLIMIT_AS, 512 * 1024 * 1024),
    (resource.RLIMIT_FSIZE, 0),
    (resource.RLIMIT_CORE, 0),
    (resource.RLIMIT_NPROC, 0),
    (resource.RLIMIT_NOFILE, 0),  # pipes that are already open go on working
)

# What is left after the filter: the pipes, memory, time and the end. Numbers from the kernel sources,
# arch/x86/entry/syscalls/syscall_64.tbl and include/uapi/asm-generic/unistd.h.
#   read write mmap mprotect munmap brk mremap madvise rt_sigreturn futex clock_gettime exit exit_group
_SYSCALLS = {
    "x86_64": (0xC000003E, (0, 1, 9, 10, 11, 12, 25, 28, 15, 202, 228, 60, 231)),
    "aarch64": (0xC00000B7, (63, 64, 222, 226, 215, 214, 216, 233, 139, 98, 113, 93, 94)),
}
_LOAD, _JUMP_IF_EQUAL, _RETURN = 0x20, 0x15, 0x06
_KILL, _REFUSE, _ALLOW = 0x80000000, 0x00050000 | errno.EPERM, 0x7FFF0000
_PR_SET_SECCOMP, _PR_SET_NO_NEW_PRIVS, _SECCOMP_MODE_FILTER = 22, 38, 2


class _Instruction(ctypes.Structure):
    _fields_ = [("code", ctypes.c_uint16), ("jt", ctypes.c_uint8), ("jf", ctypes.c_uint8), ("k", ctypes.c_uint32)]


class _Program(ctypes.Structure):
    _fields_ = [("len", ctypes.c_ushort), ("filter", ctypes.POINTER(_Instruction))]


class _Piece(ctypes.Structure):
    _fields_ = [("base", ctypes.c_void_p), ("len", ctypes.c_size_t)]


def filter_program(machine: str) -> list[tuple[int, int, int, int]]:
    """The seccomp filter: a foreign architecture kills the process, an unlisted call gets EPERM."""
    architecture, calls = _SYSCALLS[machine]
    return [
        (_LOAD, 0, 0, 4),
        (_JUMP_IF_EQUAL, 1, 0, architecture),
        (_RETURN, 0, 0, _KILL),
        (_LOAD, 0, 0, 0),
        *((_JUMP_IF_EQUAL, len(calls) - index, 0, number) for index, number in enumerate(calls)),
        (_RETURN, 0, 0, _REFUSE),
        (_RETURN, 0, 0, _ALLOW),
    ]


def _filter_system_calls() -> None:
    libc = ctypes.CDLL(None, use_errno=True)
    lines = filter_program(os.uname().machine)
    program = _Program(len(lines), (_Instruction * len(lines))(*lines))
    zero, one = ctypes.c_ulong(0), ctypes.c_ulong(1)
    if libc.prctl(_PR_SET_NO_NEW_PRIVS, one, zero, zero, zero) != 0:
        raise OSError(ctypes.get_errno(), "no_new_privs")
    if libc.prctl(_PR_SET_SECCOMP, ctypes.c_ulong(_SECCOMP_MODE_FILTER), ctypes.byref(program), zero, zero) != 0:
        raise OSError(ctypes.get_errno(), "seccomp")


def _leave_root() -> None:
    if os.getuid() == 0:
        os.setgroups([])
        os.setgid(_NOBODY)
        os.setuid(_NOBODY)
    if 0 in (os.getuid(), os.geteuid()):
        raise PermissionError(errno.EPERM, "still root")


def give_up_rights() -> None:
    """Cannot be taken back. On Linux every step has to work, otherwise no photo is touched."""
    linux = sys.platform == "linux"
    _leave_root()
    for limit, value in _LIMITS:
        try:
            resource.setrlimit(limit, (value, value))
        except (ValueError, OSError):
            if linux:
                raise
    if linux:
        _filter_system_calls()


def draw(image, data: bytes) -> bytes:
    """`image` is the module PIL.Image."""
    with image.open(BytesIO(data), formats=["JPEG"]) as source:
        if max(source.size) > MAX_SIDE:
            raise ValueError("size")
        source.load()
        picture = image.new("RGB", source.size)
        picture.paste(source.convert("RGB"))
    for quality in (80, 70, 60, 50):
        full = BytesIO()
        picture.save(full, "JPEG", quality=quality)
        if full.tell() <= MAX_FULL:
            break
    else:
        raise OverflowError("too large")
    tone = bytes(picture.resize((1, 1), image.Resampling.BOX).getpixel((0, 0)))
    size = picture.size
    picture.thumbnail((THUMB_SIDE, THUMB_SIDE))
    thumb = BytesIO()
    picture.save(thumb, "JPEG", quality=70)
    return HEAD.pack(*size, tone, full.tell(), thumb.tell()) + full.getvalue() + thumb.getvalue()


def _reads_memory(process: int) -> bool:
    """The server's memory holds its secrets. Asking for a bad address (EFAULT) means the door was open."""
    libc = ctypes.CDLL(None, use_errno=True)
    here = ctypes.create_string_buffer(8)
    local, remote = _Piece(ctypes.addressof(here), 8), _Piece(4096, 8)
    count = libc.process_vm_readv(
        process, ctypes.byref(local), ctypes.c_ulong(1), ctypes.byref(remote), ctypes.c_ulong(1), ctypes.c_ulong(0)
    )
    return count >= 0 or ctypes.get_errno() == errno.EFAULT


def _starts_program() -> bool:
    try:
        child = os.fork()
    except OSError:
        return False
    if child == 0:
        os._exit(0)
    return True


def _works(action) -> bool:
    try:
        action()
    except OSError:
        return False
    return True


def probe() -> bytes:
    linux = sys.platform == "linux"
    server = os.getppid()  # asked now: the filter refuses this question as well
    _leave_root()
    # Once before the filter, so that the server's own protection is tested and not only ours.
    open_doors = ["parent memory"] if linux and _reads_memory(server) else []
    if set(os.environ) - {"LC_CTYPE", "__CF_USER_TEXT_ENCODING"}:
        open_doors.append("environment")
    give_up_rights()
    if _works(lambda: os.open("/", os.O_RDONLY)):
        open_doors.append("file")
    if _works(socket.socket):
        open_doors.append("connection")
    if _starts_program():
        open_doors.append("process")
    if linux:
        if _reads_memory(server):
            open_doors.append("parent memory with filter")
        try:
            # If this works, this process is gone, nothing is printed and the server sees a failed test.
            os.execve(sys.executable, [sys.executable, "-c", ""], {})
        except PermissionError:
            pass
        except OSError:
            open_doors.append("program")
    return ", ".join(open_doors).encode() or b"none"


def _write(result: bytes) -> None:
    view = memoryview(result)
    while view:
        view = view[os.write(1, view):]


def main() -> int:
    testing = sys.argv[1:] == ["probe"]
    try:
        from PIL import Image

        Image.MAX_IMAGE_PIXELS = MAX_SIDE * MAX_SIDE
        warnings.simplefilter("error", Image.DecompressionBombWarning)
        # Once with a picture of our own, so that everything is loaded while files can still be opened.
        own = BytesIO()
        Image.new("RGB", (THUMB_SIDE + 8, 16)).save(own, "JPEG")
        draw(Image, own.getvalue())

        data = sys.stdin.buffer.read(MAX_INPUT + 1)
        if testing:
            _write(probe())
            return 0
        give_up_rights()
        if len(data) > MAX_INPUT:
            return EXIT_TOO_LARGE
        _write(draw(Image, data))
        return 0
    except OverflowError:
        return EXIT_TOO_LARGE
    except BaseException as exc:  # noqa: BLE001 - whatever a hostile picture causes ends here
        if testing:
            _write(f"{type(exc).__name__}: {exc}"[:200].encode())
        return EXIT_BROKEN


if __name__ == "__main__":
    os._exit(main())
