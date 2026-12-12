#import "MVTextPrompt.h"
#import <dlfcn.h>

// CFUserNotification exists on iOS but its header is marked macOS-only, so the
// functions and keys are looked up at runtime.
typedef CFTypeRef (*MVCreateFn)(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *, CFDictionaryRef);
typedef SInt32 (*MVReceiveFn)(CFTypeRef, CFTimeInterval, CFOptionFlags *);
typedef CFStringRef (*MVGetValueFn)(CFTypeRef, CFStringRef, CFIndex);

static CFStringRef MVKey(const char *symbol, CFStringRef fallback) {
    CFStringRef *p = (CFStringRef *)dlsym(RTLD_DEFAULT, symbol);
    return (p && *p) ? *p : fallback;
}

@implementation MVTextPrompt

+ (void)showWithTitle:(NSString *)title message:(NSString *)message placeholder:(NSString *)placeholder
                 text:(NSString *)text okButton:(NSString *)ok otherButton:(NSString *)other
           hideWindow:(UIWindow *)window completion:(void (^)(NSInteger, NSString *))completion {
    [self _showWithTitle:title message:message placeholder:placeholder text:text okButton:ok
             otherButton:other window:window hide:YES completion:completion];
}

+ (void)showWithTitle:(NSString *)title message:(NSString *)message placeholder:(NSString *)placeholder
                 text:(NSString *)text okButton:(NSString *)ok otherButton:(NSString *)other
          lowerWindow:(UIWindow *)window completion:(void (^)(NSInteger, NSString *))completion {
    [self _showWithTitle:title message:message placeholder:placeholder text:text okButton:ok
             otherButton:other window:window hide:NO completion:completion];
}

+ (void)_showWithTitle:(NSString *)title message:(NSString *)message placeholder:(NSString *)placeholder
                  text:(NSString *)text okButton:(NSString *)ok otherButton:(NSString *)other
                window:(UIWindow *)window hide:(BOOL)hide completion:(void (^)(NSInteger, NSString *))completion {
    [self _showWithTitle:title message:message fields:@[placeholder ?: @""] values:@[text ?: @""] secure:NO
                okButton:ok otherButton:other window:window hide:hide
              completion:^(NSInteger b, NSArray *texts) { if (completion) completion(b, texts.firstObject); }];
}

+ (void)showWithTitle:(NSString *)title message:(NSString *)message fields:(NSArray<NSString *> *)placeholders
               values:(NSArray<NSString *> *)values secure:(BOOL)secure okButton:(NSString *)ok
           hideWindow:(UIWindow *)window completion:(void (^)(NSInteger, NSArray<NSString *> *))completion {
    [self _showWithTitle:title message:message fields:placeholders values:values secure:secure
                okButton:ok otherButton:nil window:window hide:YES completion:completion];
}

volatile NSInteger gMVPromptOpen = 0;

+ (void)_showWithTitle:(NSString *)title message:(NSString *)message fields:(NSArray *)placeholders
                values:(NSArray *)values secure:(BOOL)secure okButton:(NSString *)ok otherButton:(NSString *)other
                window:(UIWindow *)window hide:(BOOL)hide completion:(void (^)(NSInteger, NSArray *))completion {

    MVCreateFn create   = (MVCreateFn)dlsym(RTLD_DEFAULT, "CFUserNotificationCreate");
    MVReceiveFn receive = (MVReceiveFn)dlsym(RTLD_DEFAULT, "CFUserNotificationReceiveResponse");
    MVGetValueFn value  = (MVGetValueFn)dlsym(RTLD_DEFAULT, "CFUserNotificationGetResponseValue");
    if (!create || !receive || !value) { if (completion) completion(1, nil); return; }

    CFStringRef kHeader = MVKey("kCFUserNotificationAlertHeaderKey", CFSTR("AlertHeader"));
    CFStringRef kMsg    = MVKey("kCFUserNotificationAlertMessageKey", CFSTR("AlertMessage"));
    CFStringRef kOK     = MVKey("kCFUserNotificationDefaultButtonTitleKey", CFSTR("DefaultButtonTitle"));
    CFStringRef kCancel = MVKey("kCFUserNotificationAlternateButtonTitleKey", CFSTR("AlternateButtonTitle"));
    CFStringRef kOther  = MVKey("kCFUserNotificationOtherButtonTitleKey", CFSTR("OtherButtonTitle"));
    CFStringRef kTitles = MVKey("kCFUserNotificationTextFieldTitlesKey", CFSTR("TextFieldTitles"));
    CFStringRef kValues = MVKey("kCFUserNotificationTextFieldValuesKey", CFSTR("TextFieldValues"));

    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[(__bridge NSString *)kHeader] = title ?: @"";
    if (message.length) d[(__bridge NSString *)kMsg] = message;
    d[(__bridge NSString *)kOK] = ok ?: @"OK";
    d[(__bridge NSString *)kCancel] = @"Huỷ";
    if (other.length) d[(__bridge NSString *)kOther] = other;
    NSUInteger count = MAX(placeholders.count, (NSUInteger)1);
    NSMutableArray *vals = [NSMutableArray array];
    for (NSUInteger k = 0; k < count; k++) [vals addObject:(k < values.count ? values[k] : @"")];
    d[(__bridge NSString *)kTitles] = placeholders.count ? placeholders : @[@""];
    d[(__bridge NSString *)kValues] = vals;
    CFOptionFlags createFlags = 0;
    if (secure) for (NSUInteger k = 0; k < count && k < 8; k++) createFlags |= (1UL << (16 + k)); // CFUserNotificationSecureTextField(k)

    // Make sure our overlay doesn't cover the system alert: either hide it, or drop it
    // just above the app (level 1) but below SpringBoard's alert windows.
    BOOL wasHidden = window.hidden;
    UIWindowLevel oldLevel = window.windowLevel;
    if (hide) window.hidden = YES;
    else window.windowLevel = UIWindowLevelNormal + 1;

    CFDictionaryRef dict = (__bridge_retained CFDictionaryRef)[d copy];
    gMVPromptOpen++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SInt32 err = 0;
        CFTypeRef note = create(kCFAllocatorDefault, 0, createFlags, &err, dict);
        CFRelease(dict);
        NSInteger button = 1;
        NSMutableArray *result = [NSMutableArray array];
        if (note && err == 0) {
            CFOptionFlags flags = 0;
            receive(note, 0, &flags); // blocks this background thread until a button is tapped
            button = (NSInteger)(flags & 0x3);
            if (button == 3) button = 1; // kCFUserNotificationCancelResponse -> Huỷ
            for (NSUInteger k = 0; k < count; k++) {
                CFStringRef v = value(note, kValues, (CFIndex)k);
                [result addObject:v ? [(__bridge NSString *)v copy] : @""];
            }
        }
        if (note) CFRelease(note);
        dispatch_async(dispatch_get_main_queue(), ^{
            gMVPromptOpen = MAX(0, gMVPromptOpen - 1);
            window.hidden = wasHidden;
            window.windowLevel = oldLevel;
            if (completion) completion(button, result);
        });
    });
}

@end
