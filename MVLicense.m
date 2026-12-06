#import "MVLicense.h"
#import "MVShared.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>

// Developer public key (P-256, uncompressed X9.63). The matching private key
// stays with the developer (GitHub secret LICENSE_PRIVATE_KEY).
static NSString *const kMVPublicKey =
    @"BBC2X3dMyeI+V163gc+GrIVxxr5DXEjO3auWEpXIlm316iD/VvrJ3d/1nD1qf4C+XK4mZ3GO1MOJxj1WPAHO7p0=";

static const NSTimeInterval kTrialSeconds = 3 * 24 * 3600;   // 3 days
static NSString *const kTrialFile = @"/var/mobile/Library/CopyHTPN/.trial";

static NSString *gLicenseKey;

@implementation MVLicense

#pragma mark Device code

static NSString *MVUDID(void) {
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    CFTypeRef (*copyAnswer)(CFStringRef) = mg ? (CFTypeRef (*)(CFStringRef))dlsym(mg, "MGCopyAnswer") : NULL;
    NSString *udid = copyAnswer ? CFBridgingRelease(copyAnswer(CFSTR("UniqueDeviceID"))) : nil;
    if (![udid isKindOfClass:NSString.class] || !udid.length)
        udid = copyAnswer ? CFBridgingRelease(copyAnswer(CFSTR("SerialNumber"))) : nil;
    return [udid isKindOfClass:NSString.class] ? udid : nil;
}

+ (NSString *)deviceCode {
    static NSString *code;
    if (code) return code;
    NSString *udid = MVUDID();
    if (!udid) return nil;
    NSData *in = [[@"CopyHTPN-device|" stringByAppendingString:udid] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(in.bytes, (CC_LONG)in.length, h);
    // 80 bits -> 16 characters, no look-alike letters (no I, L, O, U)
    static const char *alpha = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    NSMutableString *s = [NSMutableString string];
    uint64_t acc = 0; int bits = 0, byte = 0;
    while (s.length < 16) {
        if (bits < 5) { acc = (acc << 8) | h[byte++]; bits += 8; }
        [s appendFormat:@"%c", alpha[(acc >> (bits - 5)) & 31]];
        bits -= 5;
    }
    code = [NSString stringWithFormat:@"%@-%@-%@-%@", [s substringWithRange:NSMakeRange(0, 4)],
            [s substringWithRange:NSMakeRange(4, 4)], [s substringWithRange:NSMakeRange(8, 4)],
            [s substringWithRange:NSMakeRange(12, 4)]];
    return code;
}

#pragma mark Key check

// Splits "YYYYMMDD.<sig>" (timed) or "<sig>" (lifetime)
static void MVSplitKey(NSString *key, NSString **expiry, NSString **sig) {
    key = [[key componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    NSRange dot = [key rangeOfString:@"."];
    if (dot.location == 8) { *expiry = [key substringToIndex:8]; *sig = [key substringFromIndex:9]; }
    else { *expiry = nil; *sig = key; }
}

+ (BOOL)verifyKey:(NSString *)key {
    NSString *code = [[self deviceCode] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    if (!code || !key.length) return NO;
    NSString *expiry = nil, *sigText = nil;
    MVSplitKey(key, &expiry, &sigText);
    if (expiry && [expiry rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) return NO;

    // base64url -> DER signature
    NSString *b64 = [[sigText stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                     stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (b64.length % 4) b64 = [b64 stringByAppendingString:@"="];
    NSData *sig = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    NSData *pub = [[NSData alloc] initWithBase64EncodedString:kMVPublicKey options:0];
    if (sig.length < 8 || !pub) return NO;

    NSDictionary *attrs = @{ (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                             (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic,
                             (id)kSecAttrKeySizeInBits: @256 };
    SecKeyRef pk = SecKeyCreateWithData((__bridge CFDataRef)pub, (__bridge CFDictionaryRef)attrs, NULL);
    if (!pk) return NO;
    NSString *message = expiry ? [NSString stringWithFormat:@"CopyHTPN|%@|%@", code, expiry]
                               : [NSString stringWithFormat:@"CopyHTPN|%@", code];
    NSData *msg = [message dataUsingEncoding:NSUTF8StringEncoding];
    BOOL ok = SecKeyVerifySignature(pk, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                    (__bridge CFDataRef)msg, (__bridge CFDataRef)sig, NULL);
    CFRelease(pk);
    return ok;
}

// End of the expiry day (23:59:59 local time), nil for lifetime keys
+ (NSDate *)expiryOfKey:(NSString *)key {
    NSString *expiry = nil, *sig = nil;
    MVSplitKey(key, &expiry, &sig);
    if (!expiry) return nil;
    NSDateComponents *c = [NSDateComponents new];
    c.year = [[expiry substringToIndex:4] integerValue];
    c.month = [[expiry substringWithRange:NSMakeRange(4, 2)] integerValue];
    c.day = [[expiry substringWithRange:NSMakeRange(6, 2)] integerValue];
    c.hour = 23; c.minute = 59; c.second = 59;
    return [NSCalendar.currentCalendar dateFromComponents:c];
}

#pragma mark Clock guard

static NSString *const kSeenFile = @"/var/mobile/Library/CopyHTPN/.seen";

// "Now", but never earlier than the latest time already seen (kept in prefs and
// a hidden file): turning the phone's clock back doesn't extend a trial or a key.
static NSDate *MVNow(void) {
    NSDate *now = [NSDate date];
    NSDate *seen = nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("lastSeen"), (__bridge CFStringRef)kMVPrefsDomain);
    if (v) { id o = CFBridgingRelease(v); if ([o isKindOfClass:NSDate.class]) seen = o; }
    NSString *f = [NSString stringWithContentsOfFile:kSeenFile encoding:NSUTF8StringEncoding error:nil];
    if (f.doubleValue > 0) {
        NSDate *fs = [NSDate dateWithTimeIntervalSince1970:f.doubleValue];
        seen = seen ? [seen laterDate:fs] : fs;
    }
    NSDate *effective = seen ? [now laterDate:seen] : now;
    if (!seen || [effective timeIntervalSinceDate:seen] > 60) {
        CFPreferencesSetAppValue(CFSTR("lastSeen"), (__bridge CFDateRef)effective, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        [[NSFileManager defaultManager] createDirectoryAtPath:kSeenFile.stringByDeletingLastPathComponent
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSString stringWithFormat:@"%.0f", effective.timeIntervalSince1970] writeToFile:kSeenFile atomically:YES
                                                                                  encoding:NSUTF8StringEncoding error:nil];
    }
    return effective;
}

#pragma mark Trial

// Trial start is kept in two places; the earliest wins (deleting one doesn't reset it)
static NSDate *MVTrialStart(void) {
    NSDate *a = nil, *b = nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("trialStart"), (__bridge CFStringRef)kMVPrefsDomain);
    if (v) { id o = CFBridgingRelease(v); if ([o isKindOfClass:NSDate.class]) a = o; }
    NSString *f = [NSString stringWithContentsOfFile:kTrialFile encoding:NSUTF8StringEncoding error:nil];
    if (f.doubleValue > 0) b = [NSDate dateWithTimeIntervalSince1970:f.doubleValue];
    NSDate *start = a && b ? [a earlierDate:b] : (a ?: b);
    if (!start) start = [NSDate date];
    if (!a || ![a isEqualToDate:start]) {
        CFPreferencesSetAppValue(CFSTR("trialStart"), (__bridge CFDateRef)start, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    }
    if (!b || fabs(b.timeIntervalSince1970 - start.timeIntervalSince1970) > 1) {
        [[NSFileManager defaultManager] createDirectoryAtPath:kTrialFile.stringByDeletingLastPathComponent
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSString stringWithFormat:@"%.0f", start.timeIntervalSince1970] writeToFile:kTrialFile atomically:YES
                                                                              encoding:NSUTF8StringEncoding error:nil];
    }
    return start;
}

+ (NSInteger)trialDaysLeft {
    NSTimeInterval left = kTrialSeconds - [MVNow() timeIntervalSinceDate:MVTrialStart()];
    return left <= 0 ? 0 : (NSInteger)ceil(left / 86400.0);
}

static BOOL gKeyExpired = NO;     // valid key for this device, but past its date

+ (MVLicenseState)state {
    static NSString *verifiedKey;   // avoid re-verifying the same key every time
    gKeyExpired = NO;
    if (gLicenseKey.length && ([gLicenseKey isEqualToString:verifiedKey] || [self verifyKey:gLicenseKey])) {
        verifiedKey = gLicenseKey;
        NSDate *end = [self expiryOfKey:gLicenseKey];
        if (!end || [end timeIntervalSinceDate:MVNow()] >= 0) return MVLicenseActivated;
        gKeyExpired = YES;          // monthly key ran out
        return MVLicenseExpired;
    }
    return [self trialDaysLeft] > 0 ? MVLicenseTrial : MVLicenseExpired;
}

+ (BOOL)isUsable { return [self state] != MVLicenseExpired; }

+ (void)refreshWithKey:(NSString *)key {
    gLicenseKey = [key copy];
    NSString *status;
    switch ([self state]) {
        case MVLicenseActivated: {
            NSDate *end = [self expiryOfKey:key];
            if (!end) { status = @"Đã kích hoạt vĩnh viễn ✅"; break; }
            NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"dd/MM/yyyy";
            NSInteger days = (NSInteger)ceil([end timeIntervalSinceDate:MVNow()] / 86400.0);
            status = [NSString stringWithFormat:@"Kích hoạt đến %@ (còn %ld ngày) ✅", [f stringFromDate:end], (long)days];
            break;
        }
        case MVLicenseTrial:
            status = key.length ? [NSString stringWithFormat:@"Key không đúng ❌ · dùng thử còn %ld ngày", (long)[self trialDaysLeft]]
                                : [NSString stringWithFormat:@"Dùng thử: còn %ld ngày", (long)[self trialDaysLeft]];
            break;
        default:
            if (gKeyExpired) {
                NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"dd/MM/yyyy";
                status = [NSString stringWithFormat:@"Key đã hết hạn ngày %@ 🔒", [f stringFromDate:[self expiryOfKey:key]]];
            } else status = key.length ? @"Key không đúng ❌" : @"Hết hạn dùng thử 🔒";
            break;
    }
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    CFPreferencesSetAppValue(CFSTR("licenseStatus"), (__bridge CFStringRef)status, domain);
    NSString *code = [self deviceCode];
    if (code) CFPreferencesSetAppValue(CFSTR("deviceCode"), (__bridge CFStringRef)code, domain);
    CFPreferencesAppSynchronize(domain);
}

@end
