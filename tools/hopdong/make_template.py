import docx, copy, sys
from docx.oxml.ns import qn

d = docx.Document('/home/claude/hd/src.docx')
allp = [docx.text.paragraph.Paragraph(e, d) for e in d.element.body.iter(qn('w:p'))]


def setp(i, text, expect=None):
    p = allp[i]
    if expect and expect not in p.text:
        sys.exit(f'para {i} mismatch: {p.text!r}')
    runs = p.runs
    runs[0].text = text
    for r in runs[1:]:
        r.text = ''


setp(7,  'Hôm nay, ngày {{ngay_ky}} chúng tôi gồm:', 'Hôm nay')
setp(9,  'Do Ông\\Bà:  {{a_ten}}  Sinh Năm: {{a_ns}}', 'PHÙNG')
setp(10, 'Số CMND/CCCD:  {{a_cccd}}     Nơi cấp: {{a_noicap}}', 'CMND')
setp(11, 'HKTT: {{a_hktt}}', 'HKTT')
setp(13, 'Do Ông\\Bà: {{b_ten}}  Sinh Năm:  {{b_ns}}', 'NGUYỄN MINH')
setp(14, 'Số CMND/CCCD : {{b_cccd}}      Nơi cấp: {{b_noicap}}', 'CMND')
setp(15, 'HKTT: {{b_hktt}}', 'HKTT')
setp(18, '1. Địa chỉ nhà ở: {{dia_chi}}', 'Địa chỉ')
setp(19, ' 2. Diện tích: {{dien_tich}}', 'Diện tích')
setp(20, 'Mục đích sử dụng: {{muc_dich}}', 'Mục đích')
setp(73, '1. Thời điểm giao nhận nhà đất là ngày : {{ngay_giao}}', 'giao nhận')
setp(74, '2. Thời hạn cho thuê nhà đất là {{thoi_han}}. ', 'Thời hạn')
setp(75, '- Tính tiền nhà từ ngày  {{tu_ngay}} đến hết ngày {{den_ngay}}', 'Tính tiền')
setp(78, 'Từ ngày {{tu_ngay}} đến {{den_ngay}} giá thuê là: {{gia}} VNĐ/Tháng ({{gia_chu}}/Tháng)', 'giá thuê là')
setp(80, '- Bên B đặt cọc tiền thuê nhà :  {{coc}} VNĐ ({{coc_chu}})', 'đặt cọc')
setp(84, '{{ky_tt}}', 'Đóng 03')
setp(85, 'Thanh toán trong vòng {{han_tt}} ngày trước ngày đầu của kỳ thanh toán tiếp theo.', 'Thanh toán trong')
setp(123, '- Nếu Bên A chấm dứt hợp đồng trước thời hạn mà không phải do lỗi của bên B thì bên A phải bồi thường '
          'cho bên B số tiền là  {{boi_thuong}} VNĐ ({{boi_thuong_chu}})( chưa bao gồm tiền cọc và tiền nhà đã đóng '
          'mà chưa sử dụng hết)', 'bồi thường')
setp(124, '- Nếu bên B chấm dứt hợp đồng trước thời hạn thì bên B  phải thông báo cho bên A biết trước ít nhất một '
          'tháng và mất toàn bộ số tiền đã đặt cọc cho bên A trước đó là : {{coc}} VNĐ ({{coc_chu}})', 'mất toàn bộ')
setp(126, '{{thoa_thuan}}', '.....')


def boxrun(r, key):
    r.text = '{{' + key + '}}'
    rpr = r._r.get_or_add_rPr()
    f = rpr.find(qn('w:rFonts'))
    if f is not None:
        for a in ('w:ascii', 'w:cs', 'w:eastAsia', 'w:hAnsi'):
            f.set(qn(a), 'Segoe UI Symbol')
    for tag in ('w:sz', 'w:szCs'):                     # ô vuông cỡ chữ thường (mẫu cũ để 22pt)
        e = rpr.find(qn(tag))
        if e is not None:
            e.set(qn('w:val'), '26')


p82 = allp[82]
boxes = [r for r in p82.runs if r.text == 'ﬦ']
assert len(boxes) == 2, [r.text for r in p82.runs]
boxrun(boxes[0], 'cb_tm')
boxrun(boxes[1], 'cb_ck')
for i, key, label, expect in [(87, 'cb_ck', 'Tài khoản: {{chu_tk}}', 'Tài khoản'), (91, 'cb_tm', 'Tiền mặt:', 'Tiền mặt')]:
    p = allp[i]
    if expect not in p.text:
        sys.exit(f'{i}: {p.text!r}')
    bx = [r for r in p.runs if 'ﬦ' in r.text]
    assert bx, [r.text for r in p.runs]
    boxrun(bx[0], key)
    rest = [r for r in p.runs if r._r is not bx[0]._r and r.text.strip()]
    rest[0].text = ' ' + label
    for r in rest[1:]:
        r.text = ''
setp(88, ' Ngân Hàng: {{ngan_hang}}', 'Ngân Hàng')
setp(89, 'Số tài khoản: {{so_tk}}', 'Số tài khoản')
setp(90, 'Chi nhánh: {{chi_nhanh}}', 'Chi nhánh')

t = d.tables[0]
tmpl_run = t.rows[1].cells[1].paragraphs[0].runs[0]._r


def setcell(cell, text):
    ps = cell.paragraphs
    for extra in ps[1:]:
        extra._p.getparent().remove(extra._p)
    p = ps[0]
    if p.runs:
        p.runs[0].text = text
        for r in p.runs[1:]:
            r.text = ''
    else:
        nr = copy.deepcopy(tmpl_run)
        p._p.append(nr)
        docx.text.run.Run(nr, p).text = text


for k in range(1, 12):
    row = t.rows[k].cells
    setcell(row[0], str(k))
    setcell(row[1], '{{tb%d_ten}}' % k)
    setcell(row[2], '{{tb%d_sl}}' % k)
    setcell(row[3], '{{tb%d_tt}}' % k)

d.save('/home/claude/hd/template.docx')
print('ok')
