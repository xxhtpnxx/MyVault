#import <UIKit/UIKit.h>
@class MVItem, MVFolder;

// Kho hàng: tin gốc từ nguồn + danh bạ đầu chủ (tên, SĐT), tự nhận diện số trong tin.
@interface MVKho : NSObject
+ (void)setOwners:(NSArray<NSDictionary *> *)owners;           // từ cài đặt (khoOwners)
+ (NSArray<NSDictionary *> *)owners;                            // {name, phones[], role 0 môi giới / 1 chủ nhà}
+ (void)saveOwners:(NSArray<NSDictionary *> *)owners;
+ (NSArray<NSString *> *)phonesInText:(NSString *)text;         // dạng 0xxxxxxxxx, không trùng
+ (NSString *)nameInText:(NSString *)text;                      // "Nguồn: Tuấn Anh", "– Tuấn Anh", "LH chị Hà"
+ (NSDictionary *)ownerForPhone:(NSString *)phone;
+ (BOOL)registerItems:(NSArray<MVItem *> *)items;               // thêm đầu chủ mới; YES nếu có thay đổi
+ (NSString *)formatPhone:(NSString *)p;                        // 0395 123 886
+ (NSString *)firstLine:(NSString *)text;
+ (NSAttributedString *)pillsForLine:(NSString *)line fontSize:(CGFloat)size;
+ (BOOL)item:(MVItem *)item matchesQuery:(NSString *)q;         // tên, chữ, vài số cuối SĐT, tên đầu chủ
+ (void)call:(NSString *)phone;
+ (void)zalo:(NSString *)phone;                // Zalo chính (không phải bản nhân bản)
+ (void)openZaloInSpringBoard:(NSString *)phone;
@end

@interface MVKhoCell : UITableViewCell
@property (nonatomic, copy) void (^onCall)(void);
@property (nonatomic, copy) void (^onZalo)(void);
- (void)configureWithItem:(MVItem *)item photos:(NSUInteger)photos expanded:(BOOL)expanded;
@end

@interface MVKhoDetailController : UIViewController
- (instancetype)initWithItem:(MVItem *)item photoItems:(NSArray<MVItem *> *)photoItems;
@end

@interface MVKhoOwnersController : UITableViewController
@property (nonatomic, copy) NSArray<MVItem *> *khoItems;
@property (nonatomic, copy) void (^onShowItemsOfPhone)(NSString *phone);
@end
