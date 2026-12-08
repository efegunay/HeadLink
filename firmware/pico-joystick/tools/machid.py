"""Minimal macOS IOKit HID access via ctypes, NON-exclusive.

hidapi on macOS opens devices exclusively (seize) by default, which stops other
apps - including GeForce NOW - from reading the joystick while we hold it.
This opens with kIOHIDOptionsTypeNone, the same way HeadLink will.
"""

import ctypes
import ctypes.util
from ctypes import (CFUNCTYPE, POINTER, byref, c_bool, c_char_p, c_double, c_int32, c_long, c_uint8,
                    c_uint32, c_void_p)

_iokit = ctypes.cdll.LoadLibrary(ctypes.util.find_library("IOKit"))
_cf = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreFoundation"))

kCFStringEncodingUTF8 = 0x08000100
kCFNumberSInt32Type = 3
kIOHIDOptionsTypeNone = 0
kIOHIDReportTypeInput, kIOHIDReportTypeOutput, kIOHIDReportTypeFeature = 0, 1, 2

_cf.CFStringCreateWithCString.restype = c_void_p
_cf.CFStringCreateWithCString.argtypes = [c_void_p, c_char_p, c_uint32]
_cf.CFNumberCreate.restype = c_void_p
_cf.CFNumberCreate.argtypes = [c_void_p, c_long, c_void_p]
_cf.CFNumberGetValue.restype = c_bool
_cf.CFNumberGetValue.argtypes = [c_void_p, c_long, c_void_p]
_cf.CFDictionaryCreateMutable.restype = c_void_p
_cf.CFDictionaryCreateMutable.argtypes = [c_void_p, c_long, c_void_p, c_void_p]
_cf.CFDictionarySetValue.argtypes = [c_void_p, c_void_p, c_void_p]
_cf.CFSetGetCount.restype = c_long
_cf.CFSetGetCount.argtypes = [c_void_p]
_cf.CFSetGetValues.argtypes = [c_void_p, c_void_p]
_cf.CFStringGetCString.restype = c_bool
_cf.CFStringGetCString.argtypes = [c_void_p, c_char_p, c_long, c_uint32]
_cf.CFGetTypeID.restype = c_long
_cf.CFGetTypeID.argtypes = [c_void_p]
_cf.CFStringGetTypeID.restype = c_long
_cf.CFNumberGetTypeID.restype = c_long
_cf.CFRunLoopGetCurrent.restype = c_void_p
_cf.CFRunLoopRunInMode.restype = c_int32
_cf.CFRunLoopRunInMode.argtypes = [c_void_p, c_double, c_bool]

_iokit.IOHIDManagerCreate.restype = c_void_p
_iokit.IOHIDManagerCreate.argtypes = [c_void_p, c_uint32]
_iokit.IOHIDManagerSetDeviceMatching.argtypes = [c_void_p, c_void_p]
_iokit.IOHIDManagerCopyDevices.restype = c_void_p
_iokit.IOHIDManagerCopyDevices.argtypes = [c_void_p]
_iokit.IOHIDDeviceGetProperty.restype = c_void_p
_iokit.IOHIDDeviceGetProperty.argtypes = [c_void_p, c_void_p]
_iokit.IOHIDDeviceOpen.restype = c_int32
_iokit.IOHIDDeviceOpen.argtypes = [c_void_p, c_uint32]
_iokit.IOHIDDeviceClose.restype = c_int32
_iokit.IOHIDDeviceClose.argtypes = [c_void_p, c_uint32]
_iokit.IOHIDDeviceSetReport.restype = c_int32
_iokit.IOHIDDeviceSetReport.argtypes = [c_void_p, c_uint32, c_long, POINTER(c_uint8), c_long]
_iokit.IOHIDDeviceScheduleWithRunLoop.argtypes = [c_void_p, c_void_p, c_void_p]

INPUT_CALLBACK = CFUNCTYPE(None, c_void_p, c_int32, c_void_p, c_uint32, c_uint32, POINTER(c_uint8), c_long)
_iokit.IOHIDDeviceRegisterInputReportCallback.argtypes = [c_void_p, POINTER(c_uint8), c_long, INPUT_CALLBACK,
                                                          c_void_p]

_key_cb = ctypes.addressof(c_void_p.in_dll(_cf, "kCFTypeDictionaryKeyCallBacks"))
_val_cb = ctypes.addressof(c_void_p.in_dll(_cf, "kCFTypeDictionaryValueCallBacks"))
_default_mode = c_void_p.in_dll(_cf, "kCFRunLoopDefaultMode").value


def _cfstr(s):
    return _cf.CFStringCreateWithCString(None, s.encode(), kCFStringEncodingUTF8)


def _cfnum(n):
    v = c_int32(n)
    return _cf.CFNumberCreate(None, kCFNumberSInt32Type, byref(v))


def _prop(dev, name):
    ref = _iokit.IOHIDDeviceGetProperty(dev, _cfstr(name))
    if not ref:
        return None
    tid = _cf.CFGetTypeID(ref)
    if tid == _cf.CFStringGetTypeID():
        buf = ctypes.create_string_buffer(256)
        if _cf.CFStringGetCString(ref, buf, 256, kCFStringEncodingUTF8):
            return buf.value.decode(errors="replace")
        return None
    if tid == _cf.CFNumberGetTypeID():
        v = c_int32()
        _cf.CFNumberGetValue(ref, kCFNumberSInt32Type, byref(v))
        return v.value
    return None


def list_devices(vid, pids):
    """Returns [(device_ref, pid, serial, product)] for matching HID devices."""
    mgr = _iokit.IOHIDManagerCreate(None, 0)
    match = _cf.CFDictionaryCreateMutable(None, 0, _key_cb, _val_cb)
    _cf.CFDictionarySetValue(match, _cfstr("VendorID"), _cfnum(vid))
    _iokit.IOHIDManagerSetDeviceMatching(mgr, match)
    devset = _iokit.IOHIDManagerCopyDevices(mgr)
    if not devset:
        return []
    n = _cf.CFSetGetCount(devset)
    arr = (c_void_p * n)()
    _cf.CFSetGetValues(devset, arr)
    out = []
    for dev in arr:
        pid = _prop(dev, "ProductID")
        if pid in pids:
            out.append((dev, pid, _prop(dev, "SerialNumber") or "", _prop(dev, "Product") or ""))
    list_devices._keep = (mgr, devset)  # keep refs alive
    return out


def is_pico_serial(sn):
    return len(sn) == 16 and all(c in "0123456789ABCDEFabcdef" for c in sn)


class Device:
    def __init__(self, vid, pids):
        devs = list_devices(vid, pids)
        if not devs:
            raise OSError("no matching HID device")
        devs.sort(key=lambda d: not is_pico_serial(d[2]))
        self.ref, self.pid, self.serial, self.product = devs[0]
        rc = _iokit.IOHIDDeviceOpen(self.ref, kIOHIDOptionsTypeNone)
        if rc != 0:
            raise OSError(f"IOHIDDeviceOpen failed: 0x{rc & 0xFFFFFFFF:08x}")
        self._cb = None

    def set_report(self, report_type, data):
        """data[0] is the report ID (as hidapi does)."""
        buf = (c_uint8 * len(data))(*data)
        rc = _iokit.IOHIDDeviceSetReport(self.ref, report_type, data[0], buf, len(data))
        if rc != 0:
            raise OSError(f"IOHIDDeviceSetReport failed: 0x{rc & 0xFFFFFFFF:08x}")

    def on_input(self, handler, max_len=64):
        """handler(bytes) gets each input report (first byte = report ID). Then call run()."""
        self._buf = (c_uint8 * max_len)()

        def cb(ctx, result, sender, rtype, report_id, report, length):
            handler(bytes(report[:length]))

        self._cb = INPUT_CALLBACK(cb)
        _iokit.IOHIDDeviceRegisterInputReportCallback(self.ref, self._buf, max_len, self._cb, None)
        _iokit.IOHIDDeviceScheduleWithRunLoop(self.ref, _cf.CFRunLoopGetCurrent(), _default_mode)

    def run(self, seconds):
        _cf.CFRunLoopRunInMode(_default_mode, seconds, False)

    def close(self):
        _iokit.IOHIDDeviceClose(self.ref, kIOHIDOptionsTypeNone)
