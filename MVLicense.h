#import <Foundation/Foundation.h>

// Offline, per-device activation (SpringBoard side).
//  - Device code: 16 characters derived from the device UDID (XXXX-XXXX-XXXX-XXXX).
//  - Key: ECDSA P-256 signature of "CopyHTPN|<code>" made with the developer's
//    private key (GitHub Actions "Tạo key"); checked here with the embedded public key.
//  - Without a valid key: 3-day trial, then recording and the panel are locked.
typedef NS_ENUM(NSInteger, MVLicenseState) {
    MVLicenseActivated = 0,
    MVLicenseTrial,
    MVLicenseExpired,
};

@interface MVLicense : NSObject
+ (NSString *)deviceCode;
+ (MVLicenseState)state;            // re-evaluates trial / key
+ (NSInteger)trialDaysLeft;
+ (BOOL)isUsable;                   // activated or still in trial
+ (BOOL)verifyKey:(NSString *)key;
// Re-check and publish status + device code to preferences (shown in Settings)
+ (void)refreshWithKey:(NSString *)key;
@end
