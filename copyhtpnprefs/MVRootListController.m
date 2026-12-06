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
