"""Turn template.docx into MVHopDongTemplate.h: each zip part stored raw-deflated so the tweak can
write a new .docx by copying the untouched parts and compressing only the filled-in document.xml."""
import zipfile, zlib, re, sys

src = '/home/claude/hd/template.docx'
out = sys.argv[1]
z = zipfile.ZipFile(src)
parts = []
for info in z.infolist():
    name = info.filename
    if name.startswith('word/fonts/') or name == 'word/_rels/fontTable.xml.rels':
        continue                                   # bỏ font nhúng cho nhẹ (Word dùng font trên máy)
    data = z.read(name)
    if name == 'word/fontTable.xml':
        data = re.sub(rb'<w:embed(Regular|Bold|Italic|BoldItalic)\b[^>]*/>', b'', data)
    parts.append((name, data))

lines = ['// Tạo tự động từ mẫu hợp đồng của bạn (tool/make_header.py). Đừng sửa tay.',
         '// Mỗi phần của file .docx: tên, dữ liệu đã nén (deflate thô), cỡ gốc, CRC32.',
         '#include <stdint.h>', '']
table = []
for k, (name, data) in enumerate(parts):
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    comp = c.compress(data) + c.flush()
    crc = zlib.crc32(data) & 0xffffffff
    arr = ','.join(str(b) for b in comp)
    lines.append(f'static const uint8_t kHD_part{k}[] = {{{arr}}};')
    table.append((name, f'kHD_part{k}', len(comp), len(data), crc))
lines += ['', 'typedef struct { const char *name; const uint8_t *data; uint32_t clen, ulen, crc; } MVHDPart;',
          'static const MVHDPart kHDParts[] = {']
for name, sym, cl, ul, crc in table:
    lines.append(f'    {{ "{name}", {sym}, {cl}u, {ul}u, 0x{crc:08x}u }},')
lines += ['};', f'static const int kHDPartCount = {len(table)};', '']
open(out, 'w').write('\n'.join(lines))
print(out, sum(t[2] for t in table), 'bytes compressed,', len(table), 'parts')
