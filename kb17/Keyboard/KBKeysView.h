// Phần phím: vẽ phím tròn 3D, xử lý chạm (gõ, vuốt lên ra số, vuốt di con trỏ, giữ ⌫ kéo để xoá từ)
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, KBKeyKind) { KBKChar, KBKShift, KBKDel, KBKNum, KBKAbc, KBKSym, KBKGlobe, KBKSpace, KBKRet };

@protocol KBKeysDelegate <NSObject>
- (void)keysType:(NSString *)s;                 // ký tự (đã áp hoa/thường)
- (void)keysSpace;
- (void)keysReturn;
- (void)keysDeleteOnce;
- (void)keysDeleteWordOnce;                      // giữ ⌫ lâu: xoá theo từ
- (void)keysDeleteDragBegan;                     // bắt đầu kéo ⌫: trả lại ký tự vừa xoá lúc chạm
- (void)keysDeleteDragWords:(NSInteger)n;        // đang kéo: n từ sẽ xoá (0 = huỷ)
- (void)keysDeleteDragEnd:(NSInteger)n;
- (void)keysCursorX:(NSInteger)dx y:(NSInteger)dy;
- (void)keysCursorEnd;
- (void)keysShiftChanged;
- (void)keysPlaneChanged;
- (void)keysTap;                                 // rung / tiếng phím
@end

@interface KBKeysView : UIView
@property (nonatomic, weak) id<KBKeysDelegate> delegate;
@property (nonatomic) NSInteger plane;           // 0 chữ, 1 số, 2 ký hiệu
@property (nonatomic) NSInteger shift;           // 0 tắt, 1 một lần, 2 khoá
@property (nonatomic) BOOL showGlobe;
@property (nonatomic) BOOL swipeCursor;
@property (nonatomic) BOOL deleteDrag;
@property (nonatomic, copy) NSString *returnLabel;
@property (nonatomic, copy) NSString *spaceLabel;
@property (nonatomic, readonly) CGRect globeFrame;
- (void)rebuild;
+ (CGFloat)rowHeight;
+ (void)setRowHeight:(CGFloat)h;   // co giãn theo chỗ iOS cho (giống chiều cao phím gốc)
@end
