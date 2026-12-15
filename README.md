# CopyHTPN – tweak quản lý clipboard (khung khởi đầu)

Tweak chạy trong SpringBoard, tự ghi lại mọi thứ bạn copy (chữ, link, ảnh) và hiện một bong bóng nổi để mở lịch sử.

## Tính năng có sẵn

### Gửi căn + script: dùng script nút CC / NC (v1.0.0 beta 318)
- Công tắc script bật mà thư mục (và nhóm cha) chưa gắn "Script khi dán": tự dùng script của nút **CC** / **NC** trên bàn phím theo tên thư mục ("CC - …" / nhóm CHUNG CƯ → CC · "NC - …" / nhóm NGUYÊN CĂN → NC). Chưa chọn script cho nút đó thì báo rồi gửi bản gốc

### Sửa Facebook / app treo lúc mở (v1.0.0 beta 317)
- Icon nút "Gửi căn" (beta 311) gọi UIKit ngay lúc dyld nạp tweak (khi đọc thứ tự nút bàn phím) -> app treo ở màn hình chờ (0x8BADF00D). Giờ chỉ đọc tên icon, không đụng UIKit

### ✨ Làm nét ảnh (v1.0.0 beta 317)
- Bảng ✨ (nhấn giữ tin ảnh › Làm sáng, nút ✨ trên thẻ, ☰ Thích › làm cả thư mục) thêm: **Làm sáng** Tắt / Nhẹ / Vừa / Mạnh · công tắc **Làm nét** (Nhẹ / Vừa / Mạnh) · **Khử nhiễu trước khi làm nét** · **Chuẩn đăng Facebook**; xem trước Trước / Sau ngay khi đổi, nhớ lựa chọn lần trước
- Làm nét chỉ trên độ sáng (CISharpenLuminance) nên viền không lem màu; chạy trên máy, gần như tức thì
- Khử nhiễu (CINoiseReduction) chạy trước khi làm nét, cho ảnh phòng tối / vừa làm sáng bị nổi hạt
- Chuẩn Facebook: ảnh lớn hơn 2048px thu về đúng 2048px (Lanczos) rồi làm nét nhẹ sau khi thu, để FB không nén lại làm mờ
- Thứ tự: làm sáng → khử nhiễu → thu 2048px → làm nét. Ảnh gốc vẫn giữ 30 ngày (↩ Lấy lại ảnh gốc); làm lại luôn làm từ ảnh gốc

### Gửi căn: báo rõ khi không chạy được script (v1.0.0 beta 317)
- Công tắc script đang bật mà căn không chạy được script: hiện câu báo lý do (thư mục chưa gắn script, không thấy file script trong app, script lỗi) rồi gửi bản gốc; ghi vào nhật ký lỗi để dò

### Gửi căn: công tắc chạy script, thông báo hiện đúng câu (v1.0.0 beta 314)
- Nút **Gửi căn** trên bàn phím (thanh trên và chân bàn phím): **nhấn giữ** để bật / tắt chạy "Script khi dán" của thư mục khi gửi. Chạm thường vẫn mở bảng chọn căn
- Bật: icon đổi thành cuộn giấy, mỗi căn gửi đi là một bản random mới từ script của thư mục căn đó (thư mục chưa gắn script hoặc script lỗi thì gửi bản gốc). Tắt: icon máy bay giấy, gửi bản gốc như cũ
- Messenger, Zalo và Facebook nhớ riêng, mặc định tắt, nhớ cả sau khi respring. Cây đũa FBMagic không bị ảnh hưởng
- Thông báo trạng thái (tải ảnh, làm sáng, gộp / tách, script…) hiện đúng câu trong khung chữ ở đầu màn hình — trước đây chỉ hiện "Đã chép"
- Nút ⬇︎ khi đang xem cả tin / phần chữ: tải hết ảnh của căn

### Lấy từ CopyVault: vào Lịch sử / chọn từng tin (v1.0.0 beta 231)
- ⚙︎ › "Lấy từ CopyVault vào Lịch sử / chọn từng tin…": tick nhóm → chép hết lên đầu Lịch sử (giữ thứ tự cũ), không tự tạo thư mục trùng nữa
- Tuỳ chọn: bỏ qua tin đã có, tự gộp chữ + ảnh (ảnh chép ngay sau tin chữ ≤ 3 phút)
- Chạm ⓘ một nhóm: xem từng tin (ảnh nhỏ, tiêu đề, "đã có ở …"), tick theo số → "Vào Lịch sử" hoặc "Gom vào…" thư mục có sẵn (cả thư mục con)

### Sửa xoá từng ảnh hiện nhầm (v1.0.0 beta 230)
- Xoá ảnh số 1 trong tin nhiều ảnh: trước đây ảnh nhỏ còn nhớ theo vị trí nên nhìn như mất ảnh cuối; giờ nhớ theo tên ảnh, các ảnh dồn lên đúng

### Công tắc chữ trạng thái FBMagic (v1.0.0 beta 229)
- Cài đặt › Facebook › "Hiện chữ trạng thái khi dùng cây đũa" (cần FBMagic 0.5.4): tắt là không hiện thanh chữ xanh trên màn hình

### FBMagic: Quay lại về bảng thư mục (v1.0.0 beta 228)
- Đang xem căn trong 1 thư mục, bấm "Quay lại" là về bảng thư mục tối (xổ sẵn nhóm vừa xem), không ra menu chữ trắng nữa

### Vuốt đa nhiệm đóng bảng, vuốt xoá cả cặp (v1.0.0 beta 227)
- Trong app: vuốt sang đa nhiệm / ra màn hình chính là bảng tự đóng (trừ lúc đang hiện ô nhập)
- Thẻ gọn ghép chữ + tin ảnh: vuốt Xoá / Bỏ thích là xoá / bỏ cả 2 tin

### Bảng thư mục 2 cột hiện hết (v1.0.0 beta 226)
- Bảng thư mục con (NC, CC…) mở ngay trong bảng, dài tới đáy bảng, không còn bị bàn phím của app cắt mất nửa dưới
- Nhiều thư mục: hàng tự thấp lại (tên + số tin trên 1 dòng) cho vừa hết; chạm ra ngoài để đóng

### FBMagic Tự chọn hiện đủ ảnh (v1.0.0 beta 225)
- Tin gộp chữ + ảnh giờ cũng có ảnh nhỏ trong app (trước chỉ tin ảnh riêng mới có) → danh sách Tự chọn không còn ô trống
- Ảnh nhỏ của tin trong Yêu thích được làm trước; ảnh tới chậm thì danh sách tự thử lại
- Tải ảnh nhiều tin: lấy lần lượt từng tin nên đủ ảnh

### Sửa Safe Mode khi Tải ảnh (v1.0.0 beta 224)
- Tải ảnh về máy giờ chạy trong app (Facebook, Zalo…), không chạy trong SpringBoard nữa (SpringBoard ghi vào Thư viện Ảnh bị iOS tắt → Safe Mode)
- Mở bảng ở bong bóng SpringBoard thì báo cần mở trong app

### FBMagic: sửa dán tin gộp thiếu ảnh (v1.0.0 beta 223)
- Tin gộp chữ + ảnh: dán chữ trước, 1 giây sau dán ảnh (trước đây chữ + ảnh chung 1 lần dán nên Facebook chỉ nhận chữ)
- Tin gộp không bị ghép nhầm với tin ảnh ngay sau nó
- Cây đũa: "Tự chọn" lên trước và là mặc định, "Auto" xếp sau

### Gom theo cặp tick, Tải ảnh về máy (v1.0.0 beta 222)
- Gom vào Yêu thích: tự gộp theo thứ tự tick 1-2, 3-4, 5-6… (mỗi cặp 1 chữ + 1 ảnh → 1 tin gộp). Tắt/bật trong Cài đặt
- Tự gộp chỉ còn ở Lịch sử (bỏ khỏi ☰ Yêu thích và khi mở thư mục)
- Tải ảnh về máy: nút "Tải về" trên thanh nổi khi tick tin ảnh / tin gộp, mục "Tải n ảnh về máy" khi nhấn giữ tin, nút "Tải về" khi xem ảnh (nhấn giữ = tải tất cả)

### Nút Tách tin đã gộp, bỏ Yêu thích ra Lịch sử (v1.0.0 beta 221)
- Tick tin đã gộp chữ + ảnh: thanh nổi có thêm nút "Tách" (bỏ gộp) cạnh Xoá · Bỏ; tin ảnh tách ra nằm ngay dưới tin chữ
- Bỏ khỏi Yêu thích: tin ra Lịch sử thành tin mới nhất (số thứ tự cuối, nằm trên cùng)

### Sửa bảng thư mục 2 cột hiện trống (v1.0.0 beta 220)
- Bảng thư mục con hiện đủ 2 cột; cao theo số thư mục (nhiều quá thì cuộn)

### Bảng thư mục 2 cột, tự gộp ở Lịch sử (v1.0.0 beta 219)
- Chạm NC ▾ / CC ▾ …: bảng thư mục con 2 cột, 📁 + số thứ tự (trên xuống: cột trái trước), số tin; "Tất cả …" ở đầu
- Lịch sử: tin chữ + các ảnh chép ngay sau (≤ 3 phút) → nút Gộp trên thẻ, 🧩 Tự gộp (menu ☰), tự gộp khi mở nếu bật cài đặt
- Sửa nút Gộp bị cắt chữ "…": giờ là icon 🔗 + "Gộp"

### Tự gộp nâng cấp, tách nhấn giữ (v1.0.0 beta 218)
- Nhấn giữ ô vuông đầu tin chữ: chỉ hiện menu gọi / mở / chép; nhấn giữ phần chữ: menu tin như cũ
- Nút 🔗 Gộp trên thẻ chữ + ảnh chưa gộp (Yêu thích), chạm 1 cái là gộp
- Cài đặt "Tự gộp khi mở thư mục" (mặc định tắt)
- 🧩 Tự gộp: bảng xem trước từng cặp (ảnh nhỏ, đầu tin, số ảnh), chạm / vuốt để bỏ cặp sai, rồi Gộp (n)
- Nhiều tin ảnh liền nhau gắn hết vào tin chữ ngay trên
- ⚠ báo ảnh trùng với tin khác; tuỳ chọn gộp xong tự xếp vào thư mục CC / NC hợp nhất
- Menu "Tách tin (chữ / ảnh riêng)" (nhấn giữ tin → Thêm)

### Ô đầu tin chữ thông minh (v1.0.0 beta 217)
- Ô vuông đầu tin chữ tự nhận ra nội dung: số điện thoại (…4 số cuối), link (tên trang), địa chỉ (ngõ/ngách), mã OTP, số tài khoản, giờ hẹn, email, khách cần thuê, giá, tin mẫu {…}, ghi chú (chữ cái đầu)
- Bình thường: icon nhỏ trong ô màu nhạt + 1 chữ · đã tick: tô màu, ✓ lớn "Đã chọn"
- Nhấn giữ ô: hiện chi tiết + việc cần làm (Gọi · Mở Zalo · Chép số / Mở trang / Mở Bản đồ / Chép mã / Chép số TK / Gửi email…)

### Viền neon tin đã tick, sửa dán tin đã gộp (v1.0.0 beta 216)
- Tin đang tick: viền xanh neon phát sáng (màu chỉnh ở "Viền phát sáng tin đã tick")
- Sửa: tin đã gộp (chữ + ảnh) tick rồi bấm Dán chỉ ra chữ → giờ dán chữ trước, ảnh ngay sau

### Tick nhiều tin cùng lúc, nút Xoá (v1.0.0 beta 215)
- Sửa: tick phần chữ không còn bỏ tick phần ảnh (và ngược lại) → tick được cùng lúc tin chữ + tin ảnh, hay bao nhiêu tin tuỳ ý
- Khối ☰ 🖼 ✓✓ hiện đúng phần nào đang được tick
- Thanh nổi thêm nút Xoá (hỏi lại, vào Thùng rác 7 ngày) cạnh ✕ Bỏ; khoảng trống trên thanh cho chạm xuyên xuống tin bên dưới

### Đường kẻ ngăn dòng thư mục · ngày · giờ (v1.0.0 beta 214)
- Thẻ tin: kẻ 1 đường mảnh giữa dòng THƯ MỤC · ngày · giờ và nội dung tin

### Thanh nút nổi khi tick, ▲👁▼ giữa cột (v1.0.0 beta 213)
- Tick xong: thanh Chia sẻ · Gộp · Gom · Dán (cùng cỡ, cân giữa) + ✕ Bỏ bên dưới, nổi đè lên tin dưới, cách tin đã chọn 1 khoảng, không đẩy danh sách; gần đáy màn hình thì nổi phía trên tin
- Màu nút: Chia sẻ xanh dương, Gộp cam, Gom xanh ngọc, Dán đỏ — chỉnh trong Cài đặt "Thanh nút khi tick"
- Cụm ▲ 👁 ▼ nằm giữa khoảng từ đầu thẻ tới nút ⇪ chia sẻ

### Vùng chạm tick to, cột nút dồn xuống, chạm thanh tiêu đề để đóng (v1.0.0 beta 212)
- Cột phải dồn xuống đáy: ▲ 👁 ▼ rồi ⇪ chia sẻ ở góc dưới; nút ··· chuyển xuống cuối hàng dưới, sau khối tick
- Chạm cả vùng trống dưới ảnh (chỗ số thứ tự) = tick cả tin; ô số thứ tự sáng lên khi đã tick
- Tin chỉ có chữ: chạm ô vuông to đầu tin = tick phần chữ
- Chạm khoảng trống trên thanh tiêu đề (giữa ☰, ô thư mục, ⚙︎) cũng đóng bảng (theo cài đặt "Đóng bảng khi chạm nền")

### Icon ảnh mới, FBMagic giao diện tối (v1.0.0 beta 211)
- Nút xem nhiều ảnh: icon mới (ô ảnh 8 màu + khung neon phía sau) kèm số ảnh ▾
- FBMagic (bảng chọn thư mục, danh sách căn, nhật ký): giao diện tối
- Danh sách thư mục FBMagic: icon thư mục thẳng một cột; thư mục con thụt vào so với thư mục cha; 🔥 / 🕘 chuyển ra sau tên

### Viền từng nút, cỡ khối tick, màu riêng ▲▼👁 (v1.0.0 beta 210)
- Số thứ tự mặc định không viền, chữ nhỏ hơn; vẫn nằm giữa hàng nút cho thẳng
- Cài đặt "viền từng nút": bật / tắt viền cho số thứ tự, nút xem nhiều ảnh, khối tick, ▲▼👁, ···, chia sẻ
- Khối tick ☰ 🖼 ✓✓: chỉnh chiều ngang mỗi nấc và chiều cao · chỉnh cỡ chữ số thứ tự
- Màu riêng cho nút ▲ ▼ 👁; dòng màu "Số thứ tự (dưới ảnh)" đổi tên cho dễ tìm

### Khối tick ☰ | 🖼 | ✓✓, số thứ tự dưới ảnh (v1.0.0 beta 209)
- Khối 3 nấc vuông góc sát đáy thẻ: ☰ chọn phần chữ · 🖼 chọn phần ảnh · ✓✓ chọn tất cả (cả chữ + ảnh vào nhóm Gom)
- Số thứ tự nằm dưới ảnh, ô rộng bằng ảnh, thẳng cột từ tin này sang tin khác (không che ảnh)
- Dòng trên tiêu đề: THƯ MỤC · ngày · giờ (không còn bị che)
- Nút ··· chuyển sang cột phải dưới ▲ 👁 ▼; bo góc mặc định nhỏ hơn (vuông hơn)

### Bỏ khung ô thông số (v1.0.0 beta 208)
- Giá · m² · tầng mặc định chỉ còn biểu tượng + chữ màu, không nền không khung (giống dòng thông số phụ)
- Cài đặt → "Kiểu ô thông số": có nền + khung · chỉ khung mảnh · chỉ chữ màu

### Bộ "Xám dịu" mặc định, tick tròn, thanh nút ngay dưới tin, bảng chọn màu mới (v1.0.0 beta 207)
- Màu mặc định mới "Xám dịu": nền xám, nút viền xám mảnh, nhấn xanh #0A7C7D · băng giá · xanh da trời · đỏ. Bỏ 15 bộ màu có sẵn cho nhẹ
- Kiểu nút mới "Dịu" (mặc định): chip thông số nền pha màu nhạt không viền, thư mục hay dùng có chấm màu trước tên
- Ô tick tròn kiểu ảnh iPhone: chưa tick nền trắng nhạt, đã tick nền xanh đậm + ✓. Tick ảnh ở góc dưới ảnh, tick chữ cạnh nút chia sẻ; bỏ nút ✓ gom cũ
- Tick xong: thanh Dán · Chia sẻ · Gộp · Gom n · ✕ hiện ngay dưới tin vừa tick (tin đó cuộn khỏi màn hình thì hiện ở đáy bảng)
- Thông số phụ chọn màu riêng từng chữ: thang máy, ô tô, full đồ, mặt tiền, phòng ngủ
- Bảng chọn màu mới: dải màu có sẵn + thanh màu, thanh đậm/nhạt, thanh sáng/tối, chạm mã để nhập

### 15 bộ màu, nút 3D phím, chạm nền trên để đóng (v1.0.0 beta 206)
- Cài đặt → 🎨 Bộ màu có sẵn: 15 bộ (Neon bàn phím, Xanh đêm, Hổ phách, Synth, Rừng xanh, Sáng iOS, Đỏ bàn phím, Cam neon, Biển ngọc, Chanh trên đen, Than chì, Mint sáng, Hoàng kim, Băng giá, Hoa anh đào). Chọn xong vẫn chỉnh lẻ từng màu được
- Kiểu nút mới "3D phím (giống bàn phím)": mặt phím bóng, viền bạc, đáy đổ bóng; nút đang chọn là phím màu nổi
- Bo góc đồng bộ (mặc định bật): kéo 1 thanh "bo góc" là nút, ô tick, thẻ tin, ảnh đổi theo
- Đóng bảng khi chạm nền: chọn nền trên (quanh ☰ / thư mục / ⚙︎ / tab), nền dưới, cả hai hoặc tắt; chạm 1 hay 2 lần
- Chỉnh cỡ ô tick chọn chữ / ảnh (mặc định nhỏ lại) và cỡ chữ thông số phụ (mặc định to hơn)

### Chạm = dán, tick riêng chữ / ảnh, ▲▼ (v1.0.0 beta 205)
- Chạm phần chữ của thẻ = dán tin luôn; chạm ảnh = dán ảnh luôn (cài đặt "Chạm tin = xem toàn bộ" tắt mặc định)
- Ô tick riêng: ô vuông cạnh tiêu đề = chọn chữ, ô ở góc ảnh = chọn ảnh (ô trống → tô màu + ✓). Chọn là vào nhóm Gom · Gộp · Chia sẻ · Dán
- Cột phải mỗi thẻ: ▲ lên · 👁 xem toàn bộ nội dung · ▼ xuống
- Dòng dưới: #số · ngày · giờ, mỗi phần 1 màu (chỉnh trong Cài đặt), bật/tắt ngày
- Sửa Gộp: nhận cả "cả bộ tin" (chữ có sẵn ảnh) làm nguồn ảnh; báo rõ đang chọn mấy phần chữ / ảnh

### Xem trước khi chỉnh giao diện (v1.0.0 beta 204)
- ⚙︎ trong bảng → trang có mục Giao diện gọn: đầu trang có hình XEM TRƯỚC (thanh trên cùng, tab, ô NC/CC, 2 thẻ tin mẫu có ảnh, thông số, nút) — đổi màu / cỡ / viền / bo góc / kiểu nút là hình đổi ngay

### Tuỳ chỉnh khung / viền / bo góc, chọn chữ-ảnh vào Gom (v1.0.0 beta 203)
- Cài đặt → Giao diện gọn: viền nút (0,5–3), viền khung thẻ (0,5–3), bo góc nút / thẻ / ảnh, đệm trong thẻ, khoảng cách thẻ, kiểu nút (viền neon · đặc màu · chỉ viền)
- Ô NC / CC / … chứa luôn thư mục con: chạm ô → menu chọn thư mục (bỏ hàng chip thư mục con cho gọn)
- Tin chỉ có chữ: ô vuông bên trái là ô tick phần chữ; tin có ảnh: ô tick chữ vuông to cạnh tiêu đề
- Chọn ảnh / chọn chữ tự vào nhóm tick → hiện thanh Gom · Gộp · Chia sẻ · Dán
- Ảnh chưa có thì tự xin ảnh lớn và thử lại (không còn ô ảnh trống)

### Gộp tin, chạm xem toàn bộ (v1.0.0 beta 202)
- Nút trên cùng (☰ · thư mục · ⚙︎ · Xong, tab, ô tìm, hàng thư mục) nhỏ gọn hơn
- Ô tick ✓ tô xanh lá đặc
- Đang tick: thêm nút **Gộp** — 1 tin chữ + các tin ảnh đã tick thành 1 tin (ảnh cũ vào Thùng rác 7 ngày)
- ☰ (Yêu thích) → **🧩 Tự gộp chữ + ảnh thành 1 tin…**: trong thư mục đang mở (hoặc mọi thư mục), tin chữ ngay trên tin ảnh được gộp; ảnh liền ảnh / chữ liền chữ báo ra để chạm tới sửa
- Chạm vào tin = mở toàn bộ nội dung + Dán tin · Sao chép · Sửa · Thu gọn (Cài đặt → Giao diện gọn → "Chạm tin = xem toàn bộ nội dung", tắt để chạm là dán ngay như cũ)

### Thông số nổi bật, tick chữ, chỉnh cỡ (v1.0.0 beta 201)
- Thẻ gọn: hàng thông số chính có khung (🏷 giá · ↔ m² · ≋ số tầng), hàng phụ nhỏ (thang máy · slot ô tô · full đồ · MT · PN), tự đọc từ nội dung tin
- ○ cạnh tiêu đề = chọn phần chữ → Dán chữ (không kèm ảnh) · Sao chép · Sửa · Chia sẻ
- Ô số ảnh "🖼 n ▾" có màu riêng; góc nút vuông hơn
- Cài đặt → Giao diện gọn: chỉnh cỡ chữ thông số, cao nút Dán / Chia sẻ…, cỡ nút ✓ chia sẻ ···, cỡ ảnh đại diện; màu giá / m² / tầng / thông số phụ / ô số ảnh

### Giao diện gọn (v1.0.0 beta 200)
- Thư mục đang xem nằm trên thanh tiêu đề (vd "NC › Hà Cầu 6 ▾"): chạm để mở cây thư mục đè lên danh sách, chọn thư mục con xong tự đóng. Không còn cột thư mục chiếm chỗ
- Tab Lịch sử / Thích / Kho thu nhỏ, nằm cùng hàng ô tìm kiếm
- Hàng dưới: 3 thư mục ⭐ hay dùng (chưa gắn ⭐ thì lấy 3 nhóm đầu) + các thư mục con của nhóm đang mở
- Thẻ tin gọn: ảnh · tiêu đề · thông số · [🖼 n ▾] giá · #số · giờ · ✓ chia sẻ ··· (··· = menu như nhấn giữ)
- Chạm ảnh đại diện = chọn cả ảnh → Dán n ảnh · Chia sẻ · Đóng dấu · Chọn ảnh…
- Chạm "🖼 n ▾" = lưới ảnh: tick từng ảnh (đánh số theo thứ tự dán), ⤢ xem ảnh lớn, Chọn tất cả → Dán k ảnh · Chia sẻ k · Đóng dấu · Xoá k
- Chạm chỗ trống trong bảng (dưới tin cuối, lề bảng) để đóng bảng; cây thư mục đang mở thì đóng cây trước
- Cài đặt → CopyHTPN → Giao diện gọn: bật/tắt, chỉnh màu từng phần (màu chọn, chữ, viền các nút, 3 thư mục hay dùng, nút gom / chia sẻ / đóng dấu / xoá, viền thẻ). Mặc định tông bàn phím: xanh ngọc, chữ đỏ, viền neon
- Ghi lịch sử clipboard: văn bản, URL, hình ảnh (ảnh lưu thành file PNG)
- Ghi nhận app nguồn (bundle id) và thời gian
- Tìm kiếm (không phân biệt hoa thường / dấu tiếng Việt)
- Ghim mục quan trọng (không bị xoá khi dọn dẹp)
- Vuốt để xoá / ghim, nút "Xoá hết" giữ lại mục đã ghim
- Chống trùng lặp: copy lại nội dung cũ sẽ đưa nó lên đầu
- Bong bóng nổi kéo thả được, tự bám cạnh màn hình
- Chạm một mục → copy lại vào clipboard (rung nhẹ) → bạn dán như bình thường

### Cài đặt ngay trong bảng (v1.0.0 beta 75–76)
- Nút **⚙︎** cạnh nút Xong: mở các cài đặt của CopyHTPN ngay trong bảng (công tắc, thanh trượt, lựa chọn, ô chữ), lưu ngay khi đổi, không cần sang app Cài đặt
- Danh sách lấy từ chính `Root.plist` của Cài đặt → CopyHTPN nên luôn khớp; thêm cài đặt mới vào đó là bảng tự có
- (beta 76) Các nút cũng dùng được ngay trong bảng: Kích hoạt (nhập key, sao chép mã máy, xem trạng thái), Màu riêng, Sao lưu ngay / Khôi phục từ file, Nhập từ CopyVault (tất cả hoặc theo thư mục), Sao lưu lên iCloud, Thêm script, Gửi nhật ký lỗi, Xoá lịch sử, Liên hệ. SpringBoard làm việc như khi bấm trong app Cài đặt rồi trả kết quả về bảng
- Khôi phục / nhập CopyVault từ bảng trong app: xong thì bảng tự đóng, mở lại để thấy dữ liệu mới
- Đổi **Mã khoá thư mục** trong bảng phải nhập mã cũ trước
- Một số thay đổi giao diện (màu nền, chiều cao bảng) hiện đầy đủ khi mở lại bảng

### Chuyển tin giữa các thư mục (v1.0.0 beta 74)
- Yêu thích → nhấn giữ một thư mục → **Chuyển tin sang thư mục khác…** → chọn thư mục đích (hoặc ＋ Thư mục mới…)
- Mỗi lần đều hỏi: **Di chuyển** (tin rời thư mục cũ) hoặc **Sao chép** (thư mục cũ giữ nguyên, thư mục mới có bản sao riêng, kể cả ảnh gốc)
- Giữ nguyên thứ tự tin; tin chuyển sang xếp lên trên cùng thư mục đích. Bản sao không mang theo ghim và từ viết tắt
- Di chuyển xong, thư mục cũ trống → hỏi **Xoá thư mục?** (Giữ lại / Xoá; xoá thì vào Thùng rác 7 ngày)
- Nhóm: chỉ chuyển tin nằm trực tiếp trong nhóm, không gồm thư mục con. Thư mục đang khoá phải nhập mã trước
- Dọn trùng lặp không còn gộp cùng một nội dung nằm ở hai thư mục khác nhau

### Sắp xếp tin (v1.0.0 beta 72)
- ☰ → **Sắp xếp tin** (công tắc bật/tắt như "Sắp xếp thư mục"), cả Lịch sử và Yêu thích: mỗi tin có ≡ để kéo lên/xuống; chạm một tin → Lên đầu / Lên 5 / Lên 1 / Xuống 1 / Xuống 5 / Xuống cuối. Bấm **✓ Xong sắp xếp** ở dưới để thoát
- Nhấn giữ một tin → **Đưa lên đầu** hoặc **Di chuyển lên / xuống…** (cả hai tab)
- Lịch sử: tin đã ghim vẫn luôn ở trên cùng; không sắp xếp được khi đang tìm kiếm

### Chọn nhiều / xoá nhiều (v1.0.0 beta 69)
- ☰ → **Chọn nhiều tin** (hoặc nhấn giữ một tin → **Chọn nhiều**): tích từng tin, **Chọn tất cả** = mọi tin đang hiện (theo bộ lọc / thư mục / tìm kiếm), rồi **Xoá (n)**. Tin xoá vào Thùng rác 7 ngày
- Yêu thích → ☰ → **Chọn nhiều thư mục để xoá** (hoặc +/- → ☑︎): tích thư mục (tích nhóm = tích cả thư mục con) → Xoá: chỉ xoá thư mục (tin về Lịch sử) hoặc xoá cả tin bên trong. Thư mục đang khoá phải mở khoá trước
- Lịch sử → ☰ → **Xoá ảnh trong Lịch sử**: xoá mọi tin ảnh chưa ghim, chưa lưu Yêu thích

### Nhập từ CopyVault (v1.0.0 beta 68)
- Cài đặt → CopyHTPN → **Nhập từ CopyVault (kèm ảnh gốc)**: tự tìm thư mục CopyVault, đọc `CopyVault.plist` và từng file `Archive/<thời gian>.plist`, `History/<thời gian>.plist`
- Lưu trữ có nhóm → thư mục Yêu thích cùng tên (trùng tên thì gộp vào thư mục sẵn có); chưa có nhóm → "Lưu trữ (CopyVault)"; Lịch sử → Lịch sử. Giữ ghi chú, app nguồn, thời gian; copy nhiều ảnh → 1 mục đủ ảnh gốc
- Không xoá gì; mục đã nhập trước đó (cùng mã) được thay ảnh xem trước bằng ảnh gốc
- (beta 73) Tin chữ đã có sẵn trong Lịch sử CopyHTPN (trùng nội dung) được chuyển vào đúng thư mục thay vì bị bỏ qua; nếu đã nằm trong thư mục khác thì giữ nguyên (mỗi nội dung chỉ 1 bản)
- **Nhập từ CopyVault theo thư mục…** (v1.0.0 beta 70): hiện danh sách nhóm CopyVault kèm số tin (+ "Lưu trữ (CopyVault)", "Lịch sử CopyVault"), tích nhóm cần chuyển → Nhập

### Sao lưu & khôi phục (v1.0.0 beta 18)
- Cài đặt → CopyHTPN → **Sao lưu ngay**: tạo file `CopyHTPN-<ngày>.copyhtpn` (lịch sử, thư mục, ảnh, tên mục, cài đặt) và mở bảng chia sẻ
- **Khôi phục từ file…**: chọn file `.copyhtpn` → thay toàn bộ dữ liệu hiện tại; key/dùng thử của máy giữ nguyên
- File là tar thường; ảnh ghi/đọc từng file nên không tốn bộ nhớ. Giữ 3 bản gần nhất ở `/var/mobile/Library/CopyHTPN/Backups`

### Đặt tên mục (v1.0.0 beta 8)
- Nhấn giữ một mục → **Đặt tên** / **Đổi tên** (chữ, link, ảnh). Tên in đậm ở dòng đầu, nội dung bên dưới; tìm kiếm tìm cả theo tên. Để trống = xoá tên

### Kích hoạt (v1.0.0 beta 3–5)
- Lùi đồng hồ máy không kéo dài được dùng thử hay key theo tháng (máy nhớ thời điểm muộn nhất đã thấy)
- Mỗi máy có **mã máy** 16 ký tự (Cài đặt → CopyHTPN → Kích hoạt → Sao chép mã máy)
- Key = chữ ký ECDSA P‑256 của mã máy, chỉ tạo được bằng khoá riêng của người bán; key máy này không dùng được cho máy khác
- Chưa có key: dùng thử 3 ngày, hết hạn thì ngừng ghi lịch sử và không mở bảng
- **Tạo key**: GitHub → Actions → "Tạo key CopyHTPN" → Run workflow → nhập mã máy, chọn thời hạn (1/3/6/12 tháng hoặc Vĩnh viễn) → mở lần chạy → key nằm ở phần Summary
- Key theo tháng có dạng `YYYYMMDD.<chữ ký>`, dùng hết ngày ghi trong key; hết hạn thì khoá lại tới khi nhập key mới. Gia hạn: nhập ngày hết hạn cũ vào ô "Tính từ ngày"
- Khoá riêng lưu trong secret `LICENSE_PRIVATE_KEY` của repo (giữ một bản sao an toàn; mất khoá này thì không tạo được key mới cho bản đã phát hành)

### v1.0.0 beta 2
- Luôn chế độ tối
- Tổng số mục trên tab: "Lịch sử (n)", "Yêu thích (n)", và số ở dòng "Tất cả"
- Bảng dạng thẻ nổi bo tròn 4 góc, cách mép màn hình; chạm ra ngoài hoặc kéo vạch trên cùng xuống để đóng
- Cài đặt → Chiều cao bảng CopyHTPN (50–95% màn hình); tự thu lên trên bàn phím

### v1.0.0 beta – bảng chạy trong app (bàn phím thật)
- Mở từ nút/vuốt trên bàn phím: bảng hiện **ngay trong app đang dùng** → ô tìm kiếm, đặt tên thư mục, sửa nội dung đều dùng bàn phím thật (có dấu, tweak bàn phím)
- SpringBoard vẫn ghi lịch sử; trước khi mở, nó chép bản sao (danh sách, thư mục, ảnh thu nhỏ, icon, cài đặt) vào `<app>/tmp/CopyHTPN/`; thao tác trong app gửi ngược về SpringBoard qua tệp lệnh nhỏ
- App không phản hồi trong 1 giây → tự dùng bảng SpringBoard như cũ
- Tắt được: Cài đặt → CopyHTPN → **Mở bảng trong app (bàn phím thật)**
- Bong bóng nổi vẫn dùng bảng SpringBoard

### v0.9.2
- Số thứ tự ở đầu mỗi mục; bật/tắt trong Cài đặt → Hiện số thứ tự
- Lịch sử: copy trước = số nhỏ hơn. Yêu thích: đưa vào thư mục sau = số lớn hơn (và xếp lên trên). Kết quả tìm kiếm giữ nguyên số của mục

### v0.9.1
- Copy nhiều ảnh cùng lúc → 1 mục chứa đủ tất cả ảnh (nhãn ×N trên ảnh thu nhỏ), dán ra cũng đủ tất cả
- Lưu nguyên file gốc (HEIC/JPEG/PNG/GIF), không chuyển sang PNG → nhanh, nhẹ, giữ chất lượng

### v0.9.0 – đổi tên thành CopyHTPN
- Gói mới: `com.htpn.copyhtpn` (thay thế `com.yourname.myvault`) – **gỡ bản MyVault cũ trước khi cài**
- Lịch sử, thư mục, ảnh và cài đặt cũ được tự chuyển sang khi khởi động lần đầu
- Dữ liệu ở `/var/mobile/Library/CopyHTPN/`

### v0.8.0
- **Bàn phím tìm kiếm riêng trong bảng**: gõ tới đâu lọc tới đó, không mở hộp thoại; tìm không cần dấu ("mo lao" → "Mỗ Lao"). Nút "Gõ có dấu" mở hộp thoại hệ thống nếu cần
- Giảm độ trễ: kiểm tra clipboard mỗi 0,3s; dán sau 0,15s; giữ nút 0,2s để đọc chính tả; rung được chuẩn bị trước; độ nhạy vuốt mặc định "Rất nhanh"

### v0.7.1
- Tìm kiếm / đặt tên thư mục: bảng CopyHTPN vẫn hiện phía sau hộp thoại (không còn bị "nhảy ra ngoài")
- Cài đặt → **Cỡ chữ trong CopyHTPN** (7–15pt, mặc định 13)

### Sửa nội dung (v0.7)
- Ở cả Lịch sử và Yêu thích: nhấn giữ mục → **Sửa nội dung**, hoặc vuốt trái → **Sửa** (ảnh không sửa được)
- Đang mở app: trình soạn thảo hiện ngay trong app đó (bàn phím hoạt động, xuống dòng được). Nội dung đã sửa cũng được copy sẵn để dán
- Ở màn hình chính: soạn thảo ngay trong bảng CopyHTPN
- App không phản hồi (không được tiêm tweak): dùng hộp thoại 1 dòng, dấu ⏎ = xuống dòng

### Nhập liệu & khung thư mục (v0.6)
- Tìm kiếm, tạo/đổi tên thư mục dùng **hộp thoại hệ thống iOS** (CFUserNotification) → luôn có bàn phím, kể cả khi đang mở app khác
- Chiều rộng khung thư mục ở tab Yêu thích: kéo vạch ở mép phải khung, hoặc thanh trượt trong Cài đặt (90–260pt)

### Vuốt để mở (v0.5)
- Vuốt lên ở thanh dưới cùng của bàn phím (chỗ 🌐/😀/🎤) để mở CopyHTPN
- Độ nhạy: Chậm (70pt) / Vừa (45pt) / Nhanh (28pt, mặc định) / Rất nhanh (14pt); hất nhanh thì chỉ cần ~40% quãng đó
- Mở ngay giữa lúc vuốt, có rung phản hồi; không ảnh hưởng các nút trên thanh

### Giao diện Lịch sử / Yêu thích (v0.4)
- **Lịch sử**: danh sách toàn màn hình mọi thứ đã copy. Nút ☰ để lọc (Tất cả / Văn bản / Hình ảnh / URL) hoặc xoá lịch sử. Vuốt phải một mục → **⭐ Lưu** vào thư mục.
- **Yêu thích**: chỉ ở đây mới có thanh thư mục: *Tất cả* + các thư mục của bạn + nút **+/-** (thêm thư mục, hoặc bật chế độ sắp xếp/xoá). Nút ☰ ẩn/hiện thanh thư mục.
- Cột trái mỗi mục: ngày (dd/MM) ở trên, icon app nhỏ ở giữa, giờ ở dưới.

### Thư mục (v0.2)
- Thanh bên trái: Tất cả / Văn bản / H. Ảnh / URL + các thư mục bạn tự tạo (kèm số lượng)
- Tab **Lịch sử / Yêu thích** (Yêu thích = mục đã ghim hoặc đã cho vào thư mục)
- Tạo thư mục: chạm "＋ Thư mục mới" ở cuối thanh bên
- Nhấn giữ thư mục → Đổi tên / Xoá (xoá thư mục không xoá nội dung)
- Kéo thả thư mục lên/xuống để sắp xếp thứ tự
- Đưa nội dung vào thư mục: **nhấn giữ mục → Chuyển vào thư mục**, hoặc **kéo mục thả lên tên thư mục**
- Mỗi mục hiện icon app nguồn, ngày giờ, nhãn 📁 tên thư mục ở góc phải
- Mục trong thư mục không bị tự xoá khi lịch sử đầy
- Nút ☰ ẩn/hiện thanh bên

### Cài đặt & bàn phím (v0.3)
- Mục **CopyHTPN** trong app Cài đặt: bật/tắt tweak, ẩn/hiện bong bóng, giới hạn lịch sử, nút bàn phím, tự dán, xoá lịch sử. Đổi là có hiệu lực ngay, không cần respring.
- **Nút trên bàn phím** (thanh dưới cùng của bàn phím, iPhone Face ID):
  - *Thay nút đọc chính tả 🎤* (mặc định) hoặc *Đặt cạnh nút 🎤* hoặc *Tắt*
  - Chạm → mở CopyHTPN; chọn một mục → tự dán vào ô đang nhập
  - Nhấn giữ → đọc chính tả như cũ
  - Nếu bạn đã tắt đọc chính tả, nút sẽ nằm ở góc phải, đối xứng với nút 🌐/😀
- Cơ chế: app gửi darwin notification cho SpringBoard → SpringBoard mở bảng → chọn xong gửi lại lệnh dán cho đúng app đó.

Dữ liệu lưu tại `/var/mobile/Library/CopyHTPN/` (`history.plist`, `folders.plist` + thư mục `images/`).

## Cấu trúc file
| File | Vai trò |
|---|---|
| `Tweak.x` | Hook SpringBoard, khởi động mọi thứ |
| `MVStore.h/.m` | Theo dõi clipboard, lưu/đọc lịch sử |
| `MVPanelController.h/.m` | Giao diện danh sách + tìm kiếm |
| `MVBubbleWindow.h/.m` | Cửa sổ nổi chứa bong bóng |
| `MVItemCell.h/.m` | Ô hiển thị một mục (icon app, ngày, nội dung, nhãn thư mục) |
| `MVShared.h` | Hằng số dùng chung (tên thông báo, key cài đặt) |
| `copyhtpnprefs/` | Trang cài đặt trong app Settings (PreferenceBundle) |
| `Makefile`, `control`, `CopyHTPN.plist` | Cấu hình build Theos (rootless) |

## Build
Cần cài [Theos](https://theos.dev/docs/installation) trên macOS/Linux (hoặc WSL), kèm **iPhoneOS16.5.sdk** từ [theos/sdks](https://github.com/theos/sdks) đặt vào `$THEOS/sdks/` (trang Cài đặt cần framework riêng `Preferences`).

```bash
cd CopyHTPN
make package FINALPACKAGE=1          # tạo file .deb trong packages/
# hoặc cài thẳng qua SSH:
export THEOS_DEVICE_IP=192.168.1.x
make do
```
Đổi `Package:` trong `control` và bundle id thành tên của bạn trước khi phát hành.
Muốn bản rootful (jailbreak cũ) thì xoá dòng `THEOS_PACKAGE_SCHEME = rootless` và đổi `Architecture` thành `iphoneos-arm`.

## Build tự động trên GitHub
Mỗi lần push lên nhánh `main`, GitHub Actions tự build file `.deb`
(xem tab **Actions** → lần chạy mới nhất → mục **Artifacts** → tải `CopyHTPN-deb`).
Có thể chạy tay bằng nút **Run workflow**.

## Ý tưởng tuỳ biến tiếp
- **Danh sách app bỏ qua** trong Cài đặt (dùng thư viện AltList)
- **Tự xếp vào thư mục theo từ khoá**
- **Mở bằng cử chỉ** thay cho bong bóng: tích hợp Activator hoặc hook nút nguồn/âm lượng
- **Bỏ qua app nhạy cảm** (ngân hàng, trình quản lý mật khẩu): kiểm tra `sourceApp` trong `_captureFrom:` và `return` sớm
- **Nhóm / thư mục / ghi chú** cho từng mục, xuất/nhập lịch sử, khoá bằng Face ID (`LocalAuthentication`)
- **Đồng bộ iCloud** hoặc với máy tính
- **Xem trước link** (`LPLinkView`) và nhận diện số điện thoại, email, mã OTP

## Lưu ý
- Sau khi cài, các app đang mở cần được tắt hẳn rồi mở lại thì nút bàn phím mới xuất hiện.
- Trên iOS 16+, lần đầu tự dán có thể hiện hỏi "Cho phép dán". Chọn *Cài đặt → [tên app] → Dán từ ứng dụng khác → Cho phép* để không hỏi lại.
- iPhone có nút Home không có thanh dưới bàn phím nên chỉ dùng được bong bóng.
- Tính năng nhấn giữ để đọc chính tả là "best effort" và có thể không chạy trên mọi bản iOS.
- Đây là khung mẫu chưa được build thử trên máy thật; có thể cần chỉnh nhỏ tuỳ phiên bản iOS / jailbreak.
- `_accessibilityFrontMostApplication` và `_setSecure:` là API riêng của Apple – có thể khác giữa các bản iOS.
- Nếu tweak làm SpringBoard crash, vào Safe Mode và gỡ gói.
