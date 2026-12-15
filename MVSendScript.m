#import "MVSendScript.h"
#import "MVShared.h"

static NSString *const kSendScriptKey = @"MVSendScript";

BOOL MVSendScriptApp(void) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    return [bid isEqualToString:@"com.facebook.Messenger"] || [bid isEqualToString:@"vn.com.vng.zingalo"]
        || [bid isEqualToString:@"com.facebook.Facebook"];
}

BOOL MVSendScriptOn(void) {
    return MVSendScriptApp() && [NSUserDefaults.standardUserDefaults boolForKey:kSendScriptKey];
}

// mọi nút "Gửi căn" đang hiện (thanh trên + chân bàn phím)
static NSHashTable<UIButton *> *MVSendButtons(void) {
    static NSHashTable *t;
    if (!t) t = [NSHashTable weakObjectsHashTable];
    return t;
}

// Đổi icon theo công tắc: bật = cuộn giấy (script), tắt = máy bay giấy. Giữ nguyên cỡ / nét / màu đang có.
void MVSendScriptBadge(UIButton *b) {
    if (!b) return;
    if (MVSendScriptApp()) [MVSendButtons() addObject:b];
    NSString *name = MVSendIcon();
    UIImageView *iv = [b viewWithTag:7701];   // chân bàn phím, nút tròn: icon là lớp riêng
    if ([iv isKindOfClass:UIImageView.class] && iv.image) {
        UIImage *img = [UIImage systemImageNamed:name withConfiguration:iv.image.symbolConfiguration];
        if (img) iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        return;
    }
    UIImage *cur = [b imageForState:UIControlStateNormal];
    if (!cur) return;                          // kiểu chỉ có chữ: không có icon để đổi
    UIImage *img = [UIImage systemImageNamed:name withConfiguration:cur.symbolConfiguration];
    if (img) [b setImage:img forState:UIControlStateNormal];
}

static void MVSendToast(NSString *msg) {
    UIWindow *w = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *x in ((UIWindowScene *)s).windows) if (x.isKeyWindow) { w = x; break; }
        if (w) break;
    }
    if (!w) return;
    UILabel *l = [UILabel new];
    l.text = msg;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.88];
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 2;
    l.layer.cornerRadius = 10;
    l.clipsToBounds = YES;
    CGFloat lw = MIN(w.bounds.size.width - 40, 320);
    l.frame = CGRectMake((w.bounds.size.width - lw) / 2, w.safeAreaInsets.top + 60, lw, 44);
    [w addSubview:l];
    [UIView animateWithDuration:0.3 delay:1.8 options:0 animations:^{ l.alpha = 0; } completion:^(__unused BOOL f) { [l removeFromSuperview]; }];
}

void MVSendScriptToggle(void) {
    if (!MVSendScriptApp()) { MVSendToast(@"Script khi gửi chỉ dùng trong Messenger / Zalo / Facebook"); return; }
    BOOL on = !MVSendScriptOn();
    [NSUserDefaults.standardUserDefaults setBool:on forKey:kSendScriptKey];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    MVSendToast(on ? @"Script khi gửi: BẬT\nmỗi căn chạy script của thư mục" : @"Script khi gửi: TẮT · gửi bản gốc");
    for (UIButton *b in MVSendButtons().allObjects) MVSendScriptBadge(b);
}

@interface MVSendScriptHold : NSObject
@end
@implementation MVSendScriptHold
+ (void)hold:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) MVSendScriptToggle();
}
@end

void MVSendScriptAttach(UIButton *b) {
    if (!b) return;
    for (UIGestureRecognizer *g in b.gestureRecognizers)
        if ([g isKindOfClass:UILongPressGestureRecognizer.class] && [g.name isEqualToString:@"MVSendScript"]) { MVSendScriptBadge(b); return; }
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:MVSendScriptHold.class action:@selector(hold:)];
    lp.name = @"MVSendScript";
    lp.minimumPressDuration = 0.5;   // nhấn giữ: không chạy chạm thường (mở bảng)
    [b addGestureRecognizer:lp];
    MVSendScriptBadge(b);
}
