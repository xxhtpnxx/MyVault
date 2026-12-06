#import "MVRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>
#import "MVShared.h"

@implementation MVRootListController

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"CopyHTPN";
}

#pragma mark Activation

static id MVPrefValue(NSString *key) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kMVPrefsDomain);
    return v ? CFBridgingRelease(v) : nil;
}

- (id)deviceCode:(PSSpecifier *)spec { return MVPrefValue(@"deviceCode") ?: @"Respring để lấy mã"; }
- (id)licenseStatus:(PSSpecifier *)spec { return MVPrefValue(@"licenseStatus") ?: @"—"; }

- (void)_toast:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)copyDeviceCode:(PSSpecifier *)spec {
    NSString *code = MVPrefValue(@"deviceCode");
    if (!code) { [self _toast:@"Chưa có mã máy" message:@"Hãy respring một lần rồi mở lại trang này."]; return; }
    [UIPasteboard generalPasteboard].string = code;
    [self _toast:@"Đã sao chép mã máy" message:[NSString stringWithFormat:@"%@\nGửi mã này cho người bán để nhận key.", code]];
}

- (void)activate:(PSSpecifier *)spec {
    [self.view endEditing:YES]; // saves the key field
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        notify_post(kMVNotifyPrefs); // SpringBoard checks the key
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self reloadSpecifiers];
            [self _toast:@"Kích hoạt" message:MVPrefValue(@"licenseStatus") ?: @"Chưa nhận được kết quả, thử lại."];
        });
    });
}

// PSButtonCell action from Root.plist
- (void)clearHistory:(PSSpecifier *)spec {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lịch sử?"
        message:@"Mục đã ghim và nội dung trong thư mục sẽ được giữ lại."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        notify_post(kMVNotifyClear);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
