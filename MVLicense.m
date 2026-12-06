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

+ (BOOL)verifyKey:(NSString *)key {
    NSString *code = [[self deviceCode] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    if (!code) return NO;
    // base64url -> DER signature
    NSString *b64 = [[[key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                      stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                     stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    b64 = [[b64 componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    while (b64.length % 4) b64 = [b64 stringByAppendingString:@"="];
    NSData *sig = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    NSData *pub = [[NSData alloc] initWithBase64EncodedString:kMVPublicKey options:0];
    if (sig.length < 8 || !pub) return NO;

    NSDictionary *attrs = @{ (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                             (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic,
                             (id)kSecAttrKeySizeInBits: @256 };
    SecKeyRef pk = SecKeyCreateWithData((__bridge CFDataRef)pub, (__bridge CFDictionaryRef)attrs, NULL);
    if (!pk) return NO;
    NSData *msg = [[@"CopyHTPN|" stringByAppendingString:code] dataUsingEncoding:NSUTF8StringEncoding];
    BOOL ok = SecKeyVerifySignature(pk, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                    (__bridge CFDataRef)msg, (__bridge CFDataRef)sig, NULL);
    CFRelease(pk);
    return ok;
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
    NSTimeInterval left = kTrialSeconds - [[NSDate date] timeIntervalSinceDate:MVTrialStart()];
    return left <= 0 ? 0 : (NSInteger)ceil(left / 86400.0);
}

+ (MVLicenseState)state {
    static NSString *verifiedKey;   // avoid re-verifying the same key every time
    if (gLicenseKey.length && ([gLicenseKey isEqualToString:verifiedKey] || [self verifyKey:gLicenseKey])) {
        verifiedKey = gLicenseKey;
        return MVLicenseActivated;
    }
    return [self trialDaysLeft] > 0 ? MVLicenseTrial : MVLicenseExpired;
}

+ (BOOL)isUsable { return [self state] != MVLicenseExpired; }

+ (void)refreshWithKey:(NSString *)key {
    gLicenseKey = [key copy];
    NSString *status;
    switch ([self state]) {
        case MVLicenseActivated: status = @"Đã kích hoạt ✅"; break;
        case MVLicenseTrial:
            status = key.length ? [NSString stringWithFormat:@"Key không đúng ❌ · dùng thử còn %ld ngày", (long)[self trialDaysLeft]]
                                : [NSString stringWithFormat:@"Dùng thử: còn %ld ngày", (long)[self trialDaysLeft]];
            break;
        default:                 status = key.length ? @"Key không đúng ❌" : @"Hết hạn dùng thử 🔒"; break;
    }
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    CFPreferencesSetAppValue(CFSTR("licenseStatus"), (__bridge CFStringRef)status, domain);
    NSString *code = [self deviceCode];
    if (code) CFPreferencesSetAppValue(CFSTR("deviceCode"), (__bridge CFStringRef)code, domain);
    CFPreferencesAppSynchronize(domain);
}

@end
