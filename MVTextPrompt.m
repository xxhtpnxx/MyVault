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
    d[(__bridge NSString *)kTitles] = @[placeholder ?: @""];
    d[(__bridge NSString *)kValues] = @[text ?: @""];

    // Hide our overlay so the system alert is not covered by it
    BOOL wasHidden = window.hidden;
    window.hidden = YES;

    CFDictionaryRef dict = (__bridge_retained CFDictionaryRef)[d copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SInt32 err = 0;
        CFTypeRef note = create(kCFAllocatorDefault, 0, 0 /* plain alert */, &err, dict);
        CFRelease(dict);
        NSInteger button = 1;
        NSString *result = nil;
        if (note && err == 0) {
            CFOptionFlags flags = 0;
            receive(note, 0, &flags); // blocks this background thread until a button is tapped
            button = (NSInteger)(flags & 0x3);
            if (button == 3) button = 1; // kCFUserNotificationCancelResponse -> Huỷ
            CFStringRef v = value(note, kValues, 0);
            if (v) result = [(__bridge NSString *)v copy];
        }
        if (note) CFRelease(note);
        dispatch_async(dispatch_get_main_queue(), ^{
            window.hidden = wasHidden;
            if (completion) completion(button, result);
        });
    });
}

@end
