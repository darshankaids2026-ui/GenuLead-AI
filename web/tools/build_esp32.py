#!/usr/bin/env python3
"""Packs the web page into firmware/genu_lead_wifi/web_files.h, so the ESP32 can serve it.

Run after any change in web/:   python3 web/tools/build_esp32.py
Needs Pillow (pip install pillow) to shrink the photos.
"""
import gzip, io, pathlib
from PIL import Image

WEB = pathlib.Path(__file__).resolve().parent.parent
OUT = WEB.parent / 'firmware/genu_lead_wifi/web_files.h'
TYPES = {'.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.woff2': 'font/woff2', '.jpg': 'image/jpeg'}
PHOTO_HEIGHT = 620   # the ESP32 has little storage, so photos go in smaller and in grey

files = ['index.html', 'style.css', 'config.js', 'gait.js', 'ai.js', 'showcase.js', 'dashboard.js']
files += sorted(f'fonts/{p.name}' for p in (WEB / 'fonts').glob('*.woff2')) + sorted(f'img/{p.name}' for p in (WEB / 'img').glob('*.jpg'))

arrays, table, total = [], [], 0
for i, name in enumerate(files):
    path, data, zipped = WEB / name, (WEB / name).read_bytes(), False
    if name == 'config.js':
        text = data.decode()
        for a, b in (("device: 'http://192.168.4.1'", "device: ''"), ('onDevice: false', 'onDevice: true')):
            assert a in text, a
            text = text.replace(a, b)
        data = text.encode()
    if path.suffix == '.jpg':
        im = Image.open(path).convert('L'); im.thumbnail((2000, PHOTO_HEIGHT)); b = io.BytesIO(); im.save(b, 'JPEG', quality=62, optimize=True); data = b.getvalue()
    if path.suffix in ('.html', '.css', '.js'):
        data, zipped = gzip.compress(data, 9, mtime=0), True
    total += len(data)
    body = ',\n'.join(','.join(map(str, data[k:k + 40])) for k in range(0, len(data), 40))
    arrays.append(f'// {name}\nconst uint8_t FILE_{i}[] PROGMEM = {{\n{body}}};\n')
    table.append(f'  {{"/{name}", "{TYPES[path.suffix]}", {str(zipped).lower()}, FILE_{i}, sizeof FILE_{i}}},')
OUT.write_text('// Made by web/tools/build_esp32.py from the files in web/. Do not edit by hand.\n#pragma once\n#include <Arduino.h>\n\n'
               'struct WebFile { const char *path; const char *type; bool gzip; const uint8_t *data; size_t size; };\n\n'
               + '\n'.join(arrays) + '\nconst WebFile WEB_FILES[] = {\n' + '\n'.join(table) + '\n};\n')
print(f'{len(files)} files, {total / 1024:.0f} KB on the ESP32')
