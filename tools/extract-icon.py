#!/usr/bin/env python3
"""Write the largest PNG image of an executable's application icon.

Usage: extract-icon.py <program.exe> <icon-group-name> <out.png>

Used to take the application icon from the user's own installation, so the
repository does not need to redistribute it. Requires the `pefile` package.
"""
import os
import struct
import sys

import pefile

RT_ICON, RT_GROUP_ICON = 3, 14
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


def main(exe, group_name, out):
    pe = pefile.PE(exe, fast_load=True)
    pe.parse_data_directories([pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]])
    entries = {e.id: e for e in pe.DIRECTORY_ENTRY_RESOURCE.entries}

    def data(entry):
        leaf = entry.directory.entries[0].data.struct
        return pe.get_data(leaf.OffsetToData, leaf.Size)

    icons = {e.id: data(e) for e in entries[RT_ICON].directory.entries}
    for group in entries[RT_GROUP_ICON].directory.entries:
        if str(group.name or group.id) != group_name:
            continue
        grp = data(group)
        count = struct.unpack_from("<H", grp, 4)[0]
        # GRPICONDIRENTRY: width, height, colors, reserved, planes, bpp, size, id
        members = [struct.unpack_from("<BBBBHHIH", grp, 6 + 14 * i) for i in range(count)]
        for m in sorted(members, key=lambda m: (m[0] or 256), reverse=True):
            image = icons.get(m[7], b"")
            if image.startswith(PNG_MAGIC):
                try:
                    with open(out, "rb") as f:
                        same = f.read() == image
                except OSError:
                    same = False
                if not same:
                    # in one step, as revit_write_desktop_entry writes menu entries
                    tmp = os.path.join(os.path.dirname(out) or ".",
                                       f".{os.path.basename(out)}.{os.getpid()}.tmp")
                    try:
                        with open(tmp, "wb") as f:
                            f.write(image)
                        os.replace(tmp, out)
                    except OSError as e:
                        try:
                            os.unlink(tmp)
                        except OSError:
                            pass
                        sys.exit(f"{out}: {e}")
                return 0
    return 1


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    sys.exit(main(*sys.argv[1:]))
