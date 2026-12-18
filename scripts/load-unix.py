import ctypes as c
import sys

mpv = c.CDLL(sys.argv[1])
mpv.mpv_create.restype = c.c_void_p
handle = mpv.mpv_create()
if not handle:
    raise SystemExit("mpv_create failed")
mpv.mpv_terminate_destroy(c.c_void_p(handle))
