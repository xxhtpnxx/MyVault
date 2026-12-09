// MVKho - đưa căn từ CopyHTPN sang app KHOHANG BĐS.
// CopyHTPN không đọc kho: SpringBoard chỉ thả mỗi căn thành một thư mục nhỏ trong
// /var/mobile/Library/KhoHangBDS/inbox/ (info.plist + ảnh nhỏ) rồi báo app Kho.
// App KHOHANG BĐS tự nhận vào database của nó (ảnh gốc lấy sau từ CopyHTPN khi bấm "Tải ảnh về Kho").
#pragma once
#import <UIKit/UIKit.h>
#import "MVStore.h"

#define kMVKhoDir          @"/var/mobile/Library/KhoHangBDS"
#define kMVNotifyKhoInbox  "com.htpn.khohangbds/inbox"   // có căn mới trong inbox (SpringBoard -> app Kho)

@interface MVStore (Kho)
// pairs: [{ "text": uid tin chữ (có thể thiếu), "img": uid tin ảnh (có thể thiếu) }]
// App: gửi lệnh cho SpringBoard. SpringBoard: ghi inbox ngay.
- (void)sendPairsToKho:(NSArray<NSDictionary *> *)pairs;
- (void)_khoExportPairs:(NSArray<NSDictionary *> *)pairs;   // SpringBoard
@end

// Ghép "căn" từ các tin đã chọn theo thứ tự danh sách đang hiện:
// tin chữ + tin ảnh ngay sau nó (hoặc chính nó nếu đã kèm ảnh); tin ảnh lẻ thành căn chỉ có ảnh.
FOUNDATION_EXPORT NSArray<NSDictionary *> *MVKhoPairs(NSArray<MVItem *> *list, NSSet<NSString *> *selectedUIDs);

// Thông báo nhỏ tự tắt ở cuối view
FOUNDATION_EXPORT void MVKhoToast(UIView *view, NSString *text);
