#import "MVEditSession.h"
#import "MVEditorController.h"
#import "MVTextPrompt.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVPanelController.h"
#import <notify.h>

static MVItem *gItem;            // item being edited in an app
static __weak UIWindow *gHost;   // CopyHTPN overlay, hidden while the app shows its editor
static BOOL gAcked;

@implementation MVEditSession

+ (void)editItem:(MVItem *)item hostWindow:(UIWindow *)window presenter:(UIViewController *)presenter {
    if (item.type == MVItemTypeImage || gItem) return;
    MVStore *store = [MVStore shared];
    NSString *bid = [MVStore frontmostBundleID];

    // In-app panel, or home screen: the keyboard works here, edit in place
    // Bảng trong app (Facebook, Zalo…): đóng bảng, mở ô sửa ở cửa sổ riêng — đang sửa vẫn bấm L.Sử / Thích
    // trên thanh nút được (bảng mở đè lên, chọn tin là dán vào chỗ con trỏ, đóng bảng quay lại ô sửa)
    if (store.isClient && ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        NSString *text = item.text ?: @"";
        __block BOOL shown = NO;
        __block id obs = nil;
        void (^open)(void) = ^{
            if (shown) return;
            shown = YES;
            if (obs) { [[NSNotificationCenter defaultCenter] removeObserver:obs]; obs = nil; }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [MVEditorController presentInOwnWindowWithText:text
                    onSave:^(NSString *t) { [[MVStore shared] updateItem:item text:t]; }
                    onCancel:nil];
            });
        };
        obs = [[NSNotificationCenter defaultCenter] addObserverForName:@"MVAppHostDidClose" object:nil
                                                                queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) { open(); }];
        UIViewController *root = [presenter isKindOfClass:UINavigationController.class]
            ? ((UINavigationController *)presenter).viewControllers.firstObject : presenter;
        if ([root isKindOfClass:MVPanelController.class]) [(MVPanelController *)root closePanel];
        else open();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), open);   // phòng hờ
        return;
    }
    if (store.isClient || !bid || [bid isEqualToString:@"com.apple.springboard"]) {
        MVEditorController *ed = [[MVEditorController alloc] initWithText:item.text];
        ed.onSave = ^(NSString *t) { [store updateItem:item text:t]; };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [presenter presentViewController:nav animated:YES completion:nil];
        return;
    }

    // An app is in front: let it host the editor
    gItem = item;
    gHost = window;
    gAcked = NO;
    store.captureSuspended = YES;          // the clipboard hand-off must not create history entries
    [store copyItemToPasteboard:item];     // text travels to the app through the clipboard
    window.hidden = YES;
    NSString *name = [NSString stringWithFormat:@"%s/%@", kMVNotifyEditRequestPrefix, bid];
    notify_post(name.UTF8String);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!gAcked && gItem == item) [self _fallback];
    });
}

+ (void)appAcknowledged { gAcked = YES; }

+ (void)appFinished:(BOOL)saved {
    if (!gItem) return;
    MVStore *store = [MVStore shared];
    if (saved) {
        NSString *t = [UIPasteboard generalPasteboard].string;
        if (t) [store updateItem:gItem text:t];
    }
    [store syncChangeCount];
    store.captureSuspended = NO;
    gItem = nil;
    gHost.hidden = NO;
}

// App never answered: one-line system prompt, "⏎" marks line breaks
+ (void)_fallback {
    MVItem *item = gItem;
    UIWindow *host = gHost;
    gItem = nil;
    MVStore *store = [MVStore shared];
    [store syncChangeCount];
    store.captureSuspended = NO;

    host.hidden = NO; // the prompt hides/restores it itself
    NSString *flat = [item.text stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "];
    [MVTextPrompt showWithTitle:@"Sửa nội dung" message:@"Dấu ⏎ là xuống dòng" placeholder:@"Nội dung"
                           text:flat okButton:@"Lưu" otherButton:nil hideWindow:host
                     completion:^(NSInteger button, NSString *text) {
        if (button != 0 || !text) return;
        NSString *t = [text stringByReplacingOccurrencesOfString:@" ⏎ " withString:@"\n"];
        t = [t stringByReplacingOccurrencesOfString:@"⏎" withString:@"\n"];
        [store updateItem:item text:t];
    }];
}

@end
