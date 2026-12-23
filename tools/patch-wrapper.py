#!/usr/bin/env python3
"""Build the isolated windowsplus wrapper from the pinned original zmair.swf.

The original 4399 SWF is never written. We patch only a derived copy:
  * append five constants (leave all existing pool indices valid);
  * replace the empty onDeactivate handler with two Stage assignments:
        stage.scaleMode = "showAll"; stage.align = "";
  * register that handler on Stage.ENTER_FRAME by appending one call before
    the wrapper constructor's final return.

This is deliberately tiny. Recompiling the decompiled proprietary wrapper with
FFDec produced VerifyError #1024, whereas this targeted ABC patch leaves every
other original method, code path, embedded pay/login asset and component intact.
"""
from __future__ import annotations

import hashlib
import lzma
import struct
import sys
import zlib
from pathlib import Path


ORIGINAL_SHA256 = "A893F0FAD5197ACD72F5733A2CBF3D0AFEE4AA6E4C9F29CF45469B57B0444A01"


def u30(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            byte |= 0x80
        out.append(byte)
        if not value:
            return bytes(out)


def decode_swf(raw: bytes) -> bytes:
    """Return an uncompressed FWS container."""
    if raw[:3] == b"FWS":
        return raw
    if raw[:3] == b"ZWS":
        expected = struct.unpack_from("<I", raw, 4)[0]
        stored_compressed = struct.unpack_from("<I", raw, 8)[0]
        props = raw[12:17]
        payload = raw[17:]
        if stored_compressed != len(payload):
            raise ValueError("unexpected ZWS header")
        body = lzma.decompress(props + (expected - 8).to_bytes(8, "little") + payload, format=lzma.FORMAT_ALONE)
        result = b"FWS" + raw[3:8] + body
        if len(result) != expected:
            raise ValueError("ZWS length mismatch")
        return result
    if raw[:3] == b"CWS":
        expected = struct.unpack_from("<I", raw, 4)[0]
        result = b"FWS" + raw[3:8] + zlib.decompress(raw[8:])
        if len(result) != expected:
            raise ValueError("CWS length mismatch")
        return result
    raise ValueError("not a supported SWF")


def find_abc(swf: bytes):
    """Find the single DoABC tag. Returns (abc_start, abc_end, length_field_pos)."""
    pos = 21  # 940x590 RECT (9 bytes), frame rate and count (4 bytes), first tag
    while pos + 2 <= len(swf):
        header = struct.unpack_from("<H", swf, pos)[0]
        tag = header >> 6
        length = header & 0x3F
        pos += 2
        if length == 0x3F:
            length = struct.unpack_from("<I", swf, pos)[0]
            pos += 4
        data = pos
        end = pos + length
        if tag == 82:
            zero = swf.index(0, data + 4, end)
            # The byte before the six-byte extended tag header is not useful,
            # but the 4-byte LE size follows the 2-byte tag code at pos - 6.
            return zero + 1, end, pos - 4
        if tag == 0:
            break
        pos = end
    raise ValueError("DoABC not found")


def build_abc(abc: bytes, trace: bool = False, zoom_probe: bool = False) -> bytes:
    """Apply the pinned minimal ABC edits and return the new ABC bytes."""
    old_string_count = 236
    old_multiname_count = 181
    strings_end = 2790
    multiname_count_pos = 2895
    multiname_end = 3504

    # Pool count fields have the same encoded width before/after our additions.
    assert abc[18:20] == u30(old_string_count) == bytes.fromhex("ec01")
    assert abc[multiname_count_pos:multiname_count_pos + 2] == u30(old_multiname_count) == bytes.fromhex("b501")

    # Appended strings retain every original string's index. Index 238 is an
    # explicitly pooled empty string for stage.align = "" (centered).
    new_strings = [b"noScale" if zoom_probe else b"showAll", b"enterFrame", b"", b"align", b"scaleMode"]
    strings_index = old_string_count
    js_index = None
    if zoom_probe:
        js = b"(function(){var d=document.documentElement;if(!d||!document.body){return;}if(d.style.zoom){d.style.zoom='';}var iw=window.innerWidth,ih=window.innerHeight,w=iw-16,h=ih-39;var s=Math.min(w/940,h/590);var c=document.getElementById('left_box');if(!c){var ds=document.getElementsByTagName('div');if(ds.length){c=ds[0];}}if(c){var box=document.getElementById('wpwrap');if(!box){box=document.createElement('div');box.id='wpwrap';c.parentNode.insertBefore(box,c);}if(c.parentNode!=box){box.appendChild(c);}box.style.position='fixed';box.style.left=(((w-940*s)/2)-((iw-940)/2-10))+'px';box.style.top=(((h-590*s)/2)-((ih-590)/2-20))+'px';box.style.margin='0px';box.style.padding='0px';c.style.position='relative';c.style.left='0px';c.style.top='0px';c.style.margin='0px';c.style.zoom=''+s;}})()"
        new_strings.append(b"eval")
        eval_index = strings_index + len(new_strings) - 1
        new_strings.append(js)
        js_index = strings_index + len(new_strings) - 1
    string_blob = b"".join(u30(len(s)) + s for s in new_strings)

    # QName(kind=7), public namespace index 1 (empty name), appended name index.
    def qname(name_index: int) -> bytes:
        return bytes([7]) + u30(1) + u30(name_index)

    mn_enter_frame = old_multiname_count       # 181
    mn_align = old_multiname_count + 1          # 182
    mn_scale_mode = old_multiname_count + 2    # 183
    multiname_blob = qname(strings_index + 1) + qname(strings_index + 3) + qname(strings_index + 4)
    mn_eval = None
    if zoom_probe:
        mn_eval = old_multiname_count + 3
        multiname_blob += qname(eval_index)

    stage_mn = 67
    html_field_mn = 6
    window_mn = 107
    on_deactivate_mn = 24
    add_event_listener_mn = 84
    str_show_all = strings_index       # 236
    str_enter_frame = strings_index + 1  # 237
    str_empty = strings_index + 2      # 238

    # New onDeactivate body. Original was d030d0660a1200000047 (10 bytes).
    handler = (
        b"\xd0\x30"                              # getlocal0; pushscope
        + (
            b"\x60" + u30(47) + b"\xd0\x66" + u30(stage_mn) + b"\x66" + u30(mn_scale_mode) + b"\x4f" + u30(94) + u30(1)
            if trace else b""
        )                                         # optional Log.WriteLog(stage.scaleMode)
        + b"\xd0\x66" + u30(stage_mn)            # this.stage
        + b"\x2c" + u30(str_show_all)            # "showAll"
        + b"\x61" + u30(mn_scale_mode)           # .scaleMode =
        + b"\xd0\x66" + u30(stage_mn)            # this.stage
        + b"\x2c" + u30(str_empty)               # ""
        + b"\x61" + u30(mn_align)                # .align =
        + (
            # html.width = stage.nativeWindow.width; html.height = stage.nativeWindow.height
            b"\x60\x06\x60\x43\x66\x44\x66\x49\x61\x49"
            + b"\x60\x06\x60\x43\x66\x44\x66\x4b\x61\x4b"
            + b"\x60" + u30(html_field_mn) + b"\x66" + u30(window_mn) + b"\x2c" + u30(js_index) + b"\x4f" + u30(mn_eval) + u30(1)
            if zoom_probe else b""
        )                                         # fit HTMLLoader to Stage, then evaluate display helper
        + b"\x47"                                # returnvoid
    )

    # Constructor: append registration of our existing handler as Stage
    # ENTER_FRAME listener immediately before its final returnvoid.
    # Existing deactivate and move listeners remain untouched.
    old_ctor_start, old_ctor_end = 5484, 5732
    old_ctor = abc[old_ctor_start:old_ctor_end]
    assert len(old_ctor) == 248 and old_ctor[-1] == 0x47
    extra_registration = (
        b"\xd0\x66" + u30(stage_mn)              # getlocal0; getproperty stage
        + b"\x2c" + u30(str_enter_frame)          # pushstring "enterFrame"
        + b"\xd0\x66" + u30(on_deactivate_mn)     # getlocal0; getproperty onDeactivate
        + b"\x4f" + u30(add_event_listener_mn) + u30(2)  # callpropvoid addEventListener, 2
    )
    new_ctor = old_ctor[:-1] + extra_registration + b"\x47"
    assert len(extra_registration) == 12 and len(new_ctor) == 260

    old_handler_start, old_handler_end = 4317, 4327
    assert abc[old_handler_start:old_handler_end] == bytes.fromhex("d030d0660a1200000047")
    assert len(handler) < 128  # one-byte u30 code length

    # All coordinates below refer to the original ABC. Edits do not overlap.
    edits = [
        (18, 20, u30(old_string_count + len(new_strings))),
        (strings_end, strings_end, string_blob),
        (multiname_count_pos, multiname_count_pos + 2, u30(old_multiname_count + (4 if zoom_probe else 3))),
        (multiname_end, multiname_end, multiname_blob),
        (4312, 4313, u30(2)),                         # handler max_stack: 1 -> 2
        (4316, 4317, u30(len(handler))),             # handler code_length
        (old_handler_start, old_handler_end, handler),
        (5482, 5484, u30(len(new_ctor))),            # ctor code_length: 248 -> 260
        (old_ctor_start, old_ctor_end, new_ctor),
    ]
    edits.sort(key=lambda item: (item[0], item[1]))
    out = bytearray()
    cursor = 0
    for start, end, replacement in edits:
        if start < cursor:
            raise ValueError("overlapping edits")
        out += abc[cursor:start]
        out += replacement
        cursor = end
    out += abc[cursor:]
    return bytes(out)


def main(argv: list[str]) -> int:
    if len(argv) not in (3, 4) or (len(argv) == 4 and argv[3] not in ("trace", "zoom")):
        print("usage: patch-wrapper.py <original-zmair.swf> <output.swf> [trace|zoom]")
        return 2
    src, dst = Path(argv[1]), Path(argv[2])
    raw = src.read_bytes()
    actual = hashlib.sha256(raw).hexdigest().upper()
    if actual != ORIGINAL_SHA256:
        raise SystemExit(f"unexpected original wrapper SHA256: {actual}")
    swf = decode_swf(raw)
    abc_start, abc_end, abc_length_field = find_abc(swf)
    abc = swf[abc_start:abc_end]
    if len(abc) != 6938:
        raise SystemExit(f"unexpected ABC length: {len(abc)}")
    new_abc = build_abc(abc, len(argv) == 4 and argv[3] == "trace", len(argv) == 4 and argv[3] == "zoom")
    new_fws = swf[:abc_start] + new_abc + swf[abc_end:]
    new_tag_length = len(new_abc) + (abc_start - (abc_length_field + 4))
    new_fws = new_fws[:abc_length_field] + struct.pack("<I", new_tag_length) + new_fws[abc_length_field + 4:]
    new_fws = new_fws[:4] + struct.pack("<I", len(new_fws)) + new_fws[8:]
    # CWS is the ordinary zlib-compressed SWF container, accepted by AIR 3.4.
    compressed = zlib.compress(new_fws[8:], 9)
    out = b"CWS" + new_fws[3:8] + compressed
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(out)
    print(f"patched wrapper {len(raw)} -> {len(out)} bytes")
    print(f"ABC {len(abc)} -> {len(new_abc)} bytes; constructor 248 -> 260 bytes")
    print(f"SHA256 {hashlib.sha256(out).hexdigest().upper()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
