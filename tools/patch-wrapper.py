#!/usr/bin/env python3
"""Build the isolated windowsplus wrapper from the read-only original zmair.swf.

The original 4399 SWF is never written. We patch only a derived copy:
  * append strings/multinames while preserving every original pool index;
  * replace the empty onDeactivate handler so it keeps Stage aligned top-left
    (stage.scaleMode = "noScale", stage.align = "TL") and sizes HTMLLoader
    directly to exact client pixels (stage.stageWidth x stage.stageHeight,
    eliminating hardcoded border/titlebar pixel offsets);
  * apply a display-only DOM viewport fitter in zoom mode that uniformly scales
    and centers both the Flash game page (#left_box / #flashgame1 / <object>)
    and the 4399 portal homepage (.content) without touching any game logic,
    network data, cookies, login dialogs, or user data;
  * register the handler on both Stage.ENTER_FRAME and Stage.RESIZE so
    maximize, restore, drag-resize, minimize-recovery, and page navigation all
    re-fit symmetrically.
"""
from __future__ import annotations

import hashlib
import lzma
import struct
import sys
import zlib
from pathlib import Path


ORIGINAL_SHA256 = "A893F0FAD5197ACD72F5733A2CBF3D0AFEE4AA6E4C9F29CF45469B57B0444A01"

# Display-only ES3/WebKit-533 viewport adapter:
# - Uses exact HTMLLoader client size (window.innerWidth / innerHeight), zero hardcoded DPI/border offsets.
# - Skips invalid/minimized dimensions (< 64px) to prevent negative/zero sizes.
# - Caches last applied key to avoid per-frame DOM thrashing.
# - Scales Flash game pages (#left_box + #flashgame1/<object>) and portal homepage (.content)
#   uniformly and centers them horizontally + vertically without transforming <body>/<html>
#   so native login/payment overlays stay properly positioned and interactive.
VIEWPORT_FIT_JS = (
    b"(function(){"
    b"var d=document.documentElement,bd=document.body;"
    b"if(!d||!bd){return;}"
    b"var w=window.innerWidth||d.clientWidth||0,h=window.innerHeight||d.clientHeight||0;"
    b"if(w<64||h<64){return;}"
    b"var o=document.getElementsByTagName('object'),e=document.getElementById('flashgame1'),b=document.getElementById('left_box');"
    b"if(e||o.length){"
    b"var ref=b||e||o[0];"
    b"var bw=parseFloat(ref.getAttribute('data-wp-bw'))||ref.offsetWidth||940;"
    b"var bh=parseFloat(ref.getAttribute('data-wp-bh'))||ref.offsetHeight||590;"
    b"if(!ref.getAttribute('data-wp-bw')){ref.setAttribute('data-wp-bw',bw);ref.setAttribute('data-wp-bh',bh);}"
    b"var s=Math.min(w/bw,h/bh),tw=Math.floor(bw*s),th=Math.floor(bh*s);"
    b"var ox=Math.floor((w-tw)/2),oy=Math.floor((h-th)/2);"
    b"var key='g:'+w+'x'+h+':'+tw+'x'+th+':'+ox+','+oy;"
    b"if(window.__wpLast===key){return;}"
    b"window.__wpLast=key;"
    b"d.style.overflow='hidden';d.style.margin='0px';d.style.padding='0px';d.style.width='100%';d.style.height='100%';"
    b"bd.style.overflow='hidden';bd.style.margin='0px';bd.style.padding='0px';bd.style.width='100%';bd.style.height='100%';bd.style.backgroundColor='#000';"
    b"if(b){b.style.position='fixed';b.style.left=ox+'px';b.style.top=oy+'px';b.style.margin='0px';b.style.width=tw+'px';b.style.height=th+'px';b.style.overflow='hidden';}"
    b"if(e){e.style.width=tw+'px';e.style.height=th+'px';e.setAttribute('width',tw);e.setAttribute('height',th);}"
    b"for(var i=0;i<o.length;i++){o[i].style.width=tw+'px';o[i].style.height=th+'px';o[i].setAttribute('width',tw);o[i].setAttribute('height',th);}"
    b"var f=document.getElementById('flashgame');"
    b"if(f){f.style.width=tw+'px';f.style.height=th+'px';f.setAttribute('width',tw);f.setAttribute('height',th);}"
    b"return;"
    b"}"
    b"var c=null;"
    b"if(document.getElementsByClassName){var cs=document.getElementsByClassName('content');if(cs&&cs.length){c=cs[0];}}"
    b"if(!c){var ds=document.getElementsByTagName('div');for(var j=0;j<ds.length;j++){if((' '+ds[j].className+' ').indexOf(' content ')>=0){c=ds[j];break;}}}"
    b"if(!c){return;}"
    b"var cw=parseFloat(c.getAttribute('data-wp-bw'))||c.offsetWidth||940;"
    b"var ch=parseFloat(c.getAttribute('data-wp-bh'))||c.offsetHeight||590;"
    b"if(!c.getAttribute('data-wp-bw')){c.setAttribute('data-wp-bw',cw);c.setAttribute('data-wp-bh',ch);}"
    b"var hs=Math.min(w/cw,h/ch),htw=cw*hs,hth=ch*hs;"
    b"var hox=Math.floor((w-htw)/2),hoy=Math.floor((h-hth)/2);"
    b"var hkey='h:'+w+'x'+h+':'+hs.toFixed(4)+':'+hox+','+hoy;"
    b"if(window.__wpLast===hkey){return;}"
    b"window.__wpLast=hkey;"
    b"d.style.overflow='hidden';d.style.margin='0px';d.style.padding='0px';d.style.width='100%';d.style.height='100%';"
    b"bd.style.overflow='hidden';bd.style.margin='0px';bd.style.padding='0px';bd.style.width='100%';bd.style.height='100%';bd.style.backgroundColor='#0b0e14';"
    b"c.style.position='fixed';c.style.left=hox+'px';c.style.top=hoy+'px';c.style.margin='0px';"
    b"c.style.webkitTransformOrigin='0 0';c.style.webkitTransform='scale('+hs+')';"
    b"})()"
)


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
            return zero + 1, end, pos - 4
        if tag == 0:
            break
        pos = end
    raise ValueError("DoABC not found")


def build_abc(abc: bytes, trace: bool = False, zoom_probe: bool = False) -> bytes:
    """Apply the minimal ABC edits and return the new ABC bytes."""
    old_string_count = 236
    old_multiname_count = 181
    strings_end = 2790
    multiname_count_pos = 2895
    multiname_end = 3504

    # Pool count fields have the same 2-byte u30 width before/after our additions.
    assert abc[18:20] == u30(old_string_count) == bytes.fromhex("ec01")
    assert abc[multiname_count_pos:multiname_count_pos + 2] == u30(old_multiname_count) == bytes.fromhex("b501")

    # Appended strings retain every original string index.
    # For zoom_probe, stage.scaleMode = "noScale" + stage.align = "TL" anchors
    # Stage (0,0) strictly to the top-left of the client area on every resize.
    new_strings = [
        b"noScale" if zoom_probe else b"showAll",  # 236
        b"enterFrame",                             # 237
        b"TL" if zoom_probe else b"",              # 238
        b"align",                                  # 239
        b"scaleMode",                              # 240
        b"resize",                                 # 241
    ]
    strings_index = old_string_count
    eval_index = None
    js_index = None
    if zoom_probe:
        new_strings.append(b"eval")
        eval_index = strings_index + len(new_strings) - 1
        new_strings.append(VIEWPORT_FIT_JS)
        js_index = strings_index + len(new_strings) - 1
    string_blob = b"".join(u30(len(s)) + s for s in new_strings)

    # QName(kind=7), public namespace index 1 (empty name), appended name index.
    def qname(name_index: int) -> bytes:
        return bytes([7]) + u30(1) + u30(name_index)

    mn_enter_frame = old_multiname_count       # 181
    mn_align = old_multiname_count + 1         # 182
    mn_scale_mode = old_multiname_count + 2    # 183
    multiname_blob = qname(strings_index + 1) + qname(strings_index + 3) + qname(strings_index + 4)
    mn_eval = None
    if zoom_probe:
        mn_eval = old_multiname_count + 3      # 184
        multiname_blob += qname(eval_index)

    # Existing verified multiname indices in zmair.swf:
    html_field_mn = 6       # zmair:html
    on_deactivate_mn = 24   # zmair:onDeactivate
    stage_mn = 67           # stage
    x_mn = 72               # x
    width_mn = 73           # width
    y_mn = 74               # y
    height_mn = 75          # height
    add_event_listener_mn = 84  # addEventListener
    stage_width_mn = 85     # stageWidth
    stage_height_mn = 86    # stageHeight
    window_mn = 107         # window

    str_scale_mode = strings_index       # 236
    str_enter_frame = strings_index + 1  # 237
    str_align = strings_index + 2        # 238
    str_resize = strings_index + 5       # 241

    zoom_block = b""
    if zoom_probe:
        js_call = (
            b"\x60" + u30(html_field_mn)       # getlex html
            + b"\x66" + u30(window_mn)         # getproperty window
            + b"\x2c" + u30(js_index)          # pushstring VIEWPORT_FIT_JS
            + b"\x4f" + u30(mn_eval) + u30(1)  # callpropvoid eval (1)
        )
        window_guard = (
            b"\x60" + u30(html_field_mn)       # getlex html
            + b"\x66" + u30(window_mn)         # getproperty window
            + b"\x12" + len(js_call).to_bytes(3, "little", signed=True)  # iffalse -> skip js_call
            + js_call
        )
        html_sync = (
            # html.x = 0; html.y = 0;
            b"\x60" + u30(html_field_mn) + b"\x24\x00\x61" + u30(x_mn)
            + b"\x60" + u30(html_field_mn) + b"\x24\x00\x61" + u30(y_mn)
            # html.width = stage.stageWidth; html.height = stage.stageHeight;
            + b"\x60" + u30(html_field_mn) + b"\x60" + u30(stage_mn) + b"\x66" + u30(stage_width_mn) + b"\x61" + u30(width_mn)
            + b"\x60" + u30(html_field_mn) + b"\x60" + u30(stage_mn) + b"\x66" + u30(stage_height_mn) + b"\x61" + u30(height_mn)
            + window_guard
        )
        zoom_block = (
            b"\x60" + u30(html_field_mn)       # getlex html
            + b"\x12" + len(html_sync).to_bytes(3, "little", signed=True)  # iffalse -> returnvoid
            + html_sync
        )

    # New onDeactivate body. Original was d030d0660a1200000047 (10 bytes).
    handler = (
        b"\xd0\x30"                              # getlocal0; pushscope
        + (
            b"\x60" + u30(47) + b"\xd0\x66" + u30(stage_mn) + b"\x66" + u30(mn_scale_mode) + b"\x4f" + u30(94) + u30(1)
            if trace else b""
        )
        + b"\xd0\x66" + u30(stage_mn)            # this.stage
        + b"\x2c" + u30(str_scale_mode)          # "noScale" or "showAll"
        + b"\x61" + u30(mn_scale_mode)           # .scaleMode =
        + b"\xd0\x66" + u30(stage_mn)            # this.stage
        + b"\x2c" + u30(str_align)               # "TL" or ""
        + b"\x61" + u30(mn_align)                # .align =
        + zoom_block
        + b"\x47"                                # returnvoid
    )

    # Constructor: register handler on both Stage.ENTER_FRAME and Stage.RESIZE
    # immediately before its final returnvoid.
    old_ctor_start, old_ctor_end = 5484, 5732
    old_ctor = abc[old_ctor_start:old_ctor_end]
    assert len(old_ctor) == 248 and old_ctor[-1] == 0x47
    extra_registration = (
        b"\xd0\x66" + u30(stage_mn)              # getlocal0; getproperty stage
        + b"\x2c" + u30(str_enter_frame)         # pushstring "enterFrame"
        + b"\xd0\x66" + u30(on_deactivate_mn)    # getlocal0; getproperty onDeactivate
        + b"\x4f" + u30(add_event_listener_mn) + u30(2)  # callpropvoid addEventListener, 2
        + b"\xd0\x66" + u30(stage_mn)            # getlocal0; getproperty stage
        + b"\x2c" + u30(str_resize)              # pushstring "resize"
        + b"\xd0\x66" + u30(on_deactivate_mn)    # getlocal0; getproperty onDeactivate
        + b"\x4f" + u30(add_event_listener_mn) + u30(2)  # callpropvoid addEventListener, 2
    )
    new_ctor = old_ctor[:-1] + extra_registration + b"\x47"
    assert len(extra_registration) == 24 and len(new_ctor) == 272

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
        (4316, 4317, u30(len(handler))),              # handler code_length
        (old_handler_start, old_handler_end, handler),
        (5482, 5484, u30(len(new_ctor))),             # ctor code_length: 248 -> 272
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
    print(f"ABC {len(abc)} -> {len(new_abc)} bytes; constructor 248 -> 272 bytes")
    print(f"SHA256 {hashlib.sha256(out).hexdigest().upper()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
