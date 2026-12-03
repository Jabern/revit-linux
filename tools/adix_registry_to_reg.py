#!/usr/bin/env python3
"""Convert AdIX Registry.dat hives to a Windows .reg file.

AdIX packages (.adix) carry a root-level `Registry.dat`: an offline registry hive
rooted at ROOT\\REGISTRY\\MACHINE (and ...\\USER). Autodesk's installer applies it
at install time; a manual install must apply it itself.

Usage:
    adix_registry_to_reg.py <hive> [<hive> ...] > out.reg
    WINEPREFIX=<prefix> wine reg import out.reg

Requires the `regipy` Python package.
"""
import sys

# Placeholders used in Autodesk package values, expanded to standard Windows paths.
PLACEHOLDERS = {
    '[ProgramFilesCommonX64]': r'C:\Program Files\Common Files',
    '[ProgramFilesX64]': r'C:\Program Files',
    '[ProgramFilesCommonX86]': r'C:\Program Files (x86)\Common Files',
    '[ProgramFilesX86]': r'C:\Program Files (x86)',
    '[ProgramData]': r'C:\ProgramData',
    '[Common AppData]': r'C:\ProgramData',
    '[CommonAppData]': r'C:\ProgramData',
}

ROOTS = {
    'ROOT\\REGISTRY\\MACHINE': 'HKEY_LOCAL_MACHINE',
    'ROOT\\REGISTRY\\USER': 'HKEY_CURRENT_USER',
}


def expand(s):
    for k, v in PLACEHOLDERS.items():
        s = s.replace(k, v)
    return s


def escape(s):
    return s.replace('\\', '\\\\').replace('"', '\\"')


def hexbytes(data):
    return ','.join('%02x' % b for b in data)


def fmt_value(v):
    t = (v.value_type or '').upper()
    val = v.value
    if t == 'REG_SZ':
        return '"%s"' % escape(expand(str(val)))
    if t == 'REG_EXPAND_SZ':
        return 'hex(2):' + hexbytes((expand(str(val)) + '\0').encode('utf-16-le'))
    if t == 'REG_DWORD':
        return 'dword:%08x' % (int(val) & 0xffffffff)
    if t == 'REG_QWORD':
        return 'hex(b):' + hexbytes(int(val).to_bytes(8, 'little'))
    if t == 'REG_MULTI_SZ':
        items = val if isinstance(val, list) else [str(val)]
        return 'hex(7):' + hexbytes(('\0'.join(expand(i) for i in items) + '\0\0').encode('utf-16-le'))
    if isinstance(val, bytes):
        return 'hex:' + hexbytes(val)
    return '"%s"' % escape(expand(str(val)))


def convert(paths):
    """Return the .reg text for the given hive files."""
    from regipy.registry import RegistryHive

    out = ['Windows Registry Editor Version 5.00', '']

    def walk(key, path):
        path = path + '\\' + key.name if path else (key.name or '')
        for prefix, root in ROOTS.items():
            if path == prefix or path.startswith(prefix + '\\'):
                try:
                    values = list(key.get_values())
                except Exception:  # noqa: BLE001 - malformed values are skipped
                    values = []
                if values:
                    out.append('[%s%s]' % (root, path[len(prefix):]))
                    for v in values:
                        name = '@' if v.name in (None, '', '(default)') else '"%s"' % escape(v.name)
                        out.append('%s=%s' % (name, fmt_value(v)))
                    out.append('')
                break
        for child in key.iter_subkeys():
            walk(child, path)

    for p in paths:
        walk(RegistryHive(p).root, '')
    return '\n'.join(out) + '\n'


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.stdout.write(convert(sys.argv[1:]))
