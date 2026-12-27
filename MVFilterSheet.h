#import <UIKit/UIKit.h>

// 🎨 Bộ lọc màu: Nguyên căn / Chung cư, giá, số phòng ngủ, thư mục (chọn nhiều), diện tích
@interface MVFilterState : NSObject
@property (nonatomic) NSInteger kind;                         // bit0 = NC, bit1 = CC (0 hoặc 3 = không lọc)
@property (nonatomic, strong) NSMutableSet<NSNumber *> *beds; // 1,2,3,4 (4 = 4+)
@property (nonatomic) BOOL pOn, aOn;
@property (nonatomic) double pMin, pMax, aMin, aMax;          // max >= 1e8 = không giới hạn
@property (nonatomic, strong) NSMutableArray<NSString *> *folders;
- (NSDictionary *)dict;
+ (instancetype)fromDict:(NSDictionary *)d;
- (BOOL)isEmpty;
- (void)prepare;                                              // gọi 1 lần trước khi so nhiều tin (mở rộng thư mục con)
- (BOOL)matches:(MVItem *)item query:(NSString *)foldedQuery; // query đã MVFold (nil = không tìm chữ)
@end

@class MVItem;
void MVParseListing(MVItem *i, double *price, double *area, NSInteger *floors);
NSInteger MVBeds(MVItem *i);
NSString *MVFold(NSString *s);

@interface MVFilterSheet : UIViewController
@property (nonatomic, strong) MVFilterState *st;
@property (nonatomic, copy) NSArray<NSArray *> *folderRows;   // [uid, tên hiển thị, cấp (0/1)]
@property (nonatomic, copy) NSUInteger (^apply)(MVFilterState *st);   // áp lọc, trả số căn
@property (nonatomic) BOOL inApp;   // trong app: nhập khoảng bằng bàn phím máy ngay tại chỗ
@property (nonatomic) BOOL showSearch;                // ô tìm chữ trên đầu bảng
@property (nonatomic, copy) NSString *query;          // chữ đang tìm (đọc trong apply / onClose)
@property (nonatomic, copy) void (^onClose)(void);   // có: bấm Xem / Xong gọi khối này (tự đóng bảng)
@property (nonatomic, copy) void (^askRange)(NSString *title, NSString *unit, void (^done)(double lo, double hi));
@end
