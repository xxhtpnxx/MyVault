# CopyHTPN – bối cảnh dự án (đọc trước khi làm)

Tweak iOS quản lý clipboard (chữ, link, ảnh), kèm công cụ cho môi giới nhà đất (kho hàng, sổ khách, đóng dấu ảnh, tự xếp CC/NC).
Repo: github.com/xxhtpnxx/MyVault · Package `com.htpn.copyhtpn` · bản hiện tại xem `control` (Version).

## Build
- Theos, rootless, `iphone:clang:16.5:14.0`, arm64 + arm64e, ARC.
- Build chạy trên GitHub Actions (`.github/workflows/build.yml`): push lên `main` → ra .deb ở Release "latest".
- Prefs bundle: `copyhtpnprefs/` (dùng chung `MVAITemplates.m`). Danh sách cài đặt nằm ở `copyhtpnprefs/Resources/Root.plist`; bảng ⚙︎ trong tweak tự dựng lại từ file này.
- Có file .m mới thì phải thêm vào `CopyHTPN_FILES` trong `Makefile`.
- Mỗi bản mới: tăng `Version` trong `control` (dạng `1.0.0~betaN`).
- Bảng chính được tách thành category `MVPanelController+*.m`. Method `_xxx` mới phải khai báo trong `MVPanelController+Private.h`, ở đúng `@interface MVPanelController (TênCategory)`. Biến/hàm C dùng ở nhiều file thì bỏ `static` và khai báo `extern` trong file .h đó.

## Kiến trúc
- **SpringBoard** (`%group SB` trong Tweak.x): ghi lịch sử clipboard, lưu dữ liệu, bong bóng nổi, bảng SB, license, backup.
- **Trong app** (`%group Keyboard`): thanh nút trên bàn phím (MVKeyBar), bảng chạy ngay trong app để dùng bàn phím thật (MVAppHost).
- App bị sandbox nên SB chép snapshot vào `<app>/tmp/CopyHTPN/` (MVSnapshot); app gửi lệnh ngược về SB qua tệp lệnh + Darwin notification (hằng số ở MVShared.h). App không phản hồi trong 1 giây thì dùng lại bảng SB.
- `%group FBSnack`: hook riêng cho app Facebook (CoreText/UILabel…).
- Dữ liệu nằm ở `/var/mobile/Library/CopyHTPN/`.

## Bản đồ file (số dòng ≈)
| File | Vai trò |
|---|---|
| Tweak.x (1500) | Hook + %ctor |
| MVStore (2100) | Model MVItem/MVFolder, lưu, tìm kiếm không dấu, thùng rác 7 ngày |
| MVPanelController.m (970) | Bảng chính: dựng giao diện, chế độ Lịch sử / Yêu thích, sidebar, menu ☰, mở tab theo yêu cầu |
| MVPanelController+Private.h | Ivar, hằng số, biến dùng chung + khai báo method của mọi category (sửa ivar/khai báo ở đây) |
| MVPanelController+Select.m (450) | Gom (ô tick), chọn nhiều tin / thư mục, sắp xếp tin |
| MVPanelController+KhoPair.m (450) | Kho hàng, ghép cặp chữ + ảnh, gom kho, mở thống kê / sổ khách |
| MVPanelController+Filter.m (470) | Bộ lọc tìm kiếm + tìm kiếm, bàn phím tìm |
| MVPanelController+Actions.m (720) | Dán / đóng, lưu vào thư mục, chia sẻ, thư mục khoá, mẫu / ghi chú, chuyển tin |
| MVPanelController+Table.m (660) | cellForRow / didSelect, ô thư mục (MVSidebarCell), script thư mục, sửa sidebar, kéo đổi thứ tự, vuốt |
| MVPanelController+Menus.m (440) | Menu nhấn giữ, preview tối, kéo thả tin vào thư mục |
| MVPanelController+Compact.m | Giao diện gọn: nút thư mục trên tiêu đề, cây thư mục thả xuống, 3 thư mục hay dùng + thư mục con, thẻ gọn, chọn ảnh, chạm chỗ trống để đóng |
| MVCompactCard | Ô thẻ tin gọn (mode 0/1 cả ảnh/2 tick từng ảnh) |
| MVItemCell (1200) / MVCardCell (480) | Ô tin kiểu cũ / thẻ kiểu mới |
| MVKeyBar (1000) | Thanh nút trên bàn phím (trong app) |
| MVFBPicker (2100) | Chọn/lấy nội dung từ Facebook |
| MVKhach (1600) | Sổ khách ghép căn |
| MVKho (900) | Kho hàng + danh bạ chủ nhà |
| MVSettingsController (900) | ⚙︎ cài đặt trong bảng |
| MVAutoSort (+ .inc dữ liệu) | Tự xếp tin CC/NC vào thư mục |
| MVWatermark | Đóng dấu ảnh, che số nhà/biển số/mặt |
| MVHopDong (+ MVHopDongTemplate.h) | Soạn hợp đồng thuê nhà từ mẫu Word: Claude đọc tin căn + ảnh CCCD, xuất .docx. Mẫu tạo bằng tools/hopdong/*.py |
| `MVPhotoEnhance.m` | ✨ Làm sáng ảnh (Core Image tự chỉnh + mức Nhẹ/Vừa/Mạnh), giữ ảnh gốc 7 ngày ở images-goc, lệnh enhance / unenhance |
| `MVFilterSheet.m` | 🎨 Lọc căn: bảng nút màu (NC/CC, giá, phòng ngủ, thư mục, m²), áp vào bộ lọc tìm kiếm của bảng (`_showFilterSheet` trong +Filter) |
| `MVListingScore.m` | ⭐ Chấm điểm tin bằng Claude (JSON score/good/missing/rewrite, chỗ thiếu để [điền …]) |
| `MVScriptText.m` | Sửa chữ trong script (từ điển khu vực…), lớp cha của MVScriptRunner, dùng được cả trong app Cài đặt |
| `MVScriptAIEdit.m` | ✨ Sửa script bằng Claude (Script đã thêm › Sửa bằng Claude): Claude trả JSON tìm/thay, ghép + chạy thử tin mẫu, lưu giữ <tên>.bak, ↩ Lấy lại bản trước |
| MVLicense | Key ECDSA P-256 theo mã máy, dùng thử 3 ngày |
| MVBackup / MVCopyVault | Sao lưu .copyhtpn (tar) / nhập dữ liệu từ CopyVault |
| MVSnapshot / MVAppHost / MVEditSession | Cầu nối SB ↔ app |
| MVBubbleWindow / MVCardContainer | Cửa sổ bong bóng / thẻ chứa bảng |
| MVScriptRunner | Script JS khi dán (main(text) → string) |
| MVTextPrompt / MVSearchKeyboard | Ô nhập kiểu CFUserNotification / bàn phím mini để tìm |
| Còn lại | MVToast, MVStats, MVImageTrim, MVExtras (xem ảnh), MVAITemplates |

## Màu & giao diện gọn
- `gMVCompactUI` (cài đặt `compactUI`, mặc định bật). Màu: `MVThemeColor(role)` trong MVShared.h, 35 vai (0–5 nền theo "Màu nền", 6+ giao diện gọn: bộ "Xám dịu" mặc định), kiểu nút `gMVBtnStyle` (4 dịu mặc định, 3 = 3D phím qua `MVKeyfy`), khoá cài đặt `MVCustomColorKeys()`, hàng chọn màu trong Root.plist (`pickColor:` + `colorKey`) mở `MVColorSheet` (dải màu + thanh màu).
- Dán / chép vài ảnh: `-[MVStore pasteItem:imageIndexes:]`, `copyItem:imageIndexes:completion:` (lệnh app `pasteIdx` / `copyIdx`).

## Quy ước khi trả lời
- Chat bằng tiếng Việt; chữ trong giao diện cũng là tiếng Việt.
- Chỉ đưa phần code thay đổi (diff, hoặc cả hàm bị sửa), không viết lại cả file.
- Hỏi xin đúng file cần đọc, không đòi cả repo.
- README là changelog dài, không cần đọc trừ khi được hỏi.

## Đang làm / lỗi hiện tại
- (cập nhật mỗi lần mở chat mới)
