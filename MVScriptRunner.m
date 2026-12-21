#import "MVScriptRunner.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVSnapshot.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <CommonCrypto/CommonDigest.h>

static NSString *const kRecentFile = @".recent.plist";
static const NSUInteger kRecentKeep = 10;

@implementation MVScriptRunner

+ (NSString *)scriptsDirectory {
    MVStore *s = [MVStore shared];
    if (s.isClient) return [[MVStore clientRoot] stringByAppendingPathComponent:@"scripts"];
    return [[MVStore dataDirectory] stringByAppendingPathComponent:@"Scripts"];
}

+ (NSArray<NSString *> *)availableScripts {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self scriptsDirectory] error:nil])
        if ([f.pathExtension.lowercaseString isEqualToString:@"js"] || [f.pathExtension.lowercaseString isEqualToString:@"txt"])
            [out addObject:f];
    return [out sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (NSString *)scriptForFolder:(MVFolder *)folder {
    MVStore *s = [MVStore shared];
    for (MVFolder *f = folder; f; f = [s folderWithID:f.parentID]) {
        if (f.scriptName.length) return f.scriptName;
        if (!f.parentID) break;
    }
    return nil;
}

+ (NSString *)scriptForItem:(MVItem *)item {
    if (!item.folderID || item.type == MVItemTypeImage) return nil;
    NSString *name = [self scriptForFolder:[[MVStore shared] folderWithID:item.folderID]];
    if (!name) return nil;
    NSString *path = [[self scriptsDirectory] stringByAppendingPathComponent:name];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? name : nil;
}

#pragma mark Running

// One JS context per script file (re-made when the file changes)
static NSMutableDictionary<NSString *, NSDictionary *> *MVContexts(void) {
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

+ (JSContext *)_contextFor:(NSString *)name error:(NSString **)error {
    NSString *path = [[self scriptsDirectory] stringByAppendingPathComponent:name];
    NSDate *mod = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileModificationDate;
    NSDictionary *cached = MVContexts()[name];
    if (cached && [cached[@"mod"] isEqual:mod]) return cached[@"ctx"];

    NSString *src = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!src.length) { if (error) *error = @"Không đọc được file script."; return nil; }
    JSContext *ctx = [JSContext new];
    __block NSString *jsError = nil;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *e) { jsError = [e toString]; };
    // what SquidExtender scripts expect
    [ctx evaluateScript:@"var console = { log: function(){}, warn: function(){}, error: function(){} };"
                         "var $pb = { _s: '', readString: function(){ return this._s; }, writeString: function(s){ this._s = String(s); } };"];
    [ctx evaluateScript:src withSourceURL:[NSURL fileURLWithPath:path]];
    if (jsError) { if (error) *error = [@"Script lỗi: " stringByAppendingString:jsError]; return nil; }
    if ([ctx[@"main"] isUndefined]) { if (error) *error = @"Script không có hàm main(text)."; return nil; }
    MVContexts()[name] = @{ @"ctx": ctx, @"mod": mod ?: [NSDate date] };
    return ctx;
}

+ (void)preload:(NSString *)name {
    if (!name.length) return;
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    BOOL had = MVContexts()[name] != nil;
    [self _contextFor:name error:NULL];
    if (!had && MVContexts()[name]) [MVStore log:@"nạp sẵn script %@: %.0f ms", name, (CFAbsoluteTimeGetCurrent() - t0) * 1000];
}

+ (NSString *)run:(NSString *)name input:(NSString *)text error:(NSString **)error {
    if (!name.length || !text.length) return nil;
    JSContext *ctx = [self _contextFor:name error:error];
    if (!ctx) return nil;
    __block NSString *jsError = nil;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *e) { jsError = [e toString]; };
    ctx[@"$pb"][@"_s"] = text;

    JSValue *ret = [ctx[@"main"] callWithArguments:@[text]];
    __block NSString *out = nil;
    if (ret.isObject && [ret hasProperty:@"then"]) {
        // async main(): the promise settles when JavaScriptCore drains its job queue,
        // which happens before this API call returns
        void (^ok)(JSValue *) = ^(JSValue *v) { out = v.isString ? [v toString] : nil; };
        void (^fail)(JSValue *) = ^(JSValue *v) { jsError = [v toString]; };
        [ret invokeMethod:@"then" withArguments:@[ok, fail]];
    } else if (ret.isString) {
        out = [ret toString];
    }
    if (jsError || !out.length || [out hasPrefix:@"❌"] || [out hasPrefix:@"⚠️"]) {
        if (error) *error = jsError ? [@"Script lỗi: " stringByAppendingString:jsError] : (out.length ? out : @"Script không trả về nội dung.");
        return nil;
    }
    return MVApplyStreetAreas(out, ctx);
}

#pragma mark Recent outputs (no repeats)

static NSString *MVHash(NSString *s) {
    // ignore spacing so "same text, other line breaks" still counts as the same
    NSString *k = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    NSData *d = [k dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char h[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *x = [NSMutableString string];
    for (int i = 0; i < 8; i++) [x appendFormat:@"%02x", h[i]];
    return x;
}

+ (NSMutableDictionary *)_recent {
    NSString *p = [[self scriptsDirectory] stringByAppendingPathComponent:kRecentFile];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
    return d ? [d mutableCopy] : [NSMutableDictionary dictionary];
}

+ (NSString *)freshOutputForItem:(MVItem *)item error:(NSString **)error {
    NSString *name = [self scriptForItem:item];
    if (!name) return nil;
    NSArray *seen = [self _recent][item.uid] ?: @[];
    NSString *out = nil;
    for (int tries = 0; tries < 8; tries++) {
        out = [self run:name input:item.text error:error];
        if (!out) return nil;
        if (![seen containsObject:MVHash(out)]) break;
    }
    return out;
}

+ (void)recordOutput:(NSString *)text forItemUID:(NSString *)uid {
    if (!text.length || !uid) return;
    MVStore *s = [MVStore shared];
    if (s.isClient) { [s sendCommand:@{ @"op": @"scriptUsed", @"uid": uid, @"text": text }]; return; }
    NSString *dir = [self scriptsDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableDictionary *all = [self _recent];
    NSMutableArray *list = [all[uid] mutableCopy] ?: [NSMutableArray array];
    [list addObject:MVHash(text)];
    while (list.count > kRecentKeep) [list removeObjectAtIndex:0];
    all[uid] = list;
    // forget items that no longer exist
    for (NSString *k in all.allKeys) if (![s itemWithUID:k]) [all removeObjectForKey:k];
    [all writeToFile:[dir stringByAppendingPathComponent:kRecentFile] atomically:YES];
}

#pragma mark Import / export (SpringBoard)

+ (NSString *)_safeName:(NSString *)name {
    NSString *n = name.lastPathComponent;
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
    n = [[n componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    if (!n.length || [n hasPrefix:@"."]) n = [@"script" stringByAppendingString:n ?: @""];
    if (![n.pathExtension.lowercaseString isEqualToString:@"js"]) n = [[n stringByDeletingPathExtension] stringByAppendingPathExtension:@"js"];
    return n;
}

static NSString *MVNutPath(void) { return [[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:@"_nut.plist"]; }

// "CC11.js" → "cc": tên bỏ số / dấu cách / đuôi, để nhận ra bản mới của cùng một script
static NSString *MVScriptBase(NSString *name) {
    NSString *n = name.stringByDeletingPathExtension.lowercaseString;
    NSCharacterSet *drop = [NSCharacterSet characterSetWithCharactersInString:@"0123456789 _-.()vV"];
    return [[n componentsSeparatedByCharactersInSet:drop] componentsJoinedByString:@""];
}

// Thêm bản mới (CC11) thì nút CC / NC và các thư mục đang dùng bản cũ (CC10…) chuyển sang bản mới luôn
+ (void)_takeOverFrom:(NSString *)name {
    NSString *base = MVScriptBase(name);
    if (!base.length) return;
    NSMutableSet *olds = [NSMutableSet set];
    for (NSString *f in [self availableScripts])
        if (![f isEqualToString:name] && [MVScriptBase(f) isEqualToString:base]) [olds addObject:f];
    MVStore *st = [MVStore shared];
    for (MVFolder *f in [st.folders copy]) if (f.scriptName && [olds containsObject:f.scriptName]) [st setScript:name forFolder:f];
    for (NSNumber *cc in @[@YES, @NO]) {
        NSString *cur = [NSDictionary dictionaryWithContentsOfFile:MVNutPath()][cc.boolValue ? @"cc" : @"nc"];
        BOOL mine = [base isEqualToString:cc.boolValue ? @"cc" : @"nc"];
        if ((cur && [olds containsObject:cur]) || (mine && ![self buttonScript:cc.boolValue]))
            [self setButtonScript:name cc:cc.boolValue];
    }
}

+ (NSString *)importScriptText:(NSString *)text name:(NSString *)name error:(NSString **)error {
    if (!text.length) { if (error) *error = @"File rỗng."; return nil; }
    NSString *dir = [self scriptsDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *safe = [self _safeName:name];
    NSString *cur = [dir stringByAppendingPathComponent:safe];                 // giữ bản cũ để ↩ lấy lại
    if ([[NSFileManager defaultManager] fileExistsAtPath:cur]) {
        NSString *bak = [cur stringByAppendingString:@".bak"];
        [[NSFileManager defaultManager] removeItemAtPath:bak error:nil];
        [[NSFileManager defaultManager] copyItemAtPath:cur toPath:bak error:nil];
    }
    if (![text writeToFile:[dir stringByAppendingPathComponent:safe] atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        if (error) *error = @"Không lưu được script.";
        return nil;
    }
    [MVContexts() removeObjectForKey:safe];
    if (![MVStore shared].isClient) [self _takeOverFrom:safe];
    // check it loads
    NSString *err = nil;
    if (![self _contextFor:safe error:&err]) { if (error) *error = err; }
    return safe;
}

+ (BOOL)hasBackup:(NSString *)name {
    return name.length && [[NSFileManager defaultManager] fileExistsAtPath:[[[self scriptsDirectory] stringByAppendingPathComponent:name] stringByAppendingString:@".bak"]];
}

+ (BOOL)restoreBackup:(NSString *)name {
    if ([MVStore shared].isClient) {
        [[MVStore shared] sendCommand:@{ @"op": @"restoreScript", @"name": name ?: @"" }];
        NSString *p = [[self scriptsDirectory] stringByAppendingPathComponent:name];   // bản trong app đổi ngay
        NSString *old = [NSString stringWithContentsOfFile:[p stringByAppendingString:@".bak"] encoding:NSUTF8StringEncoding error:nil];
        if (old.length) [old writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return old.length > 0;
    }
    NSString *p = [[self scriptsDirectory] stringByAppendingPathComponent:name];
    NSString *old = [NSString stringWithContentsOfFile:[p stringByAppendingString:@".bak"] encoding:NSUTF8StringEncoding error:nil];
    if (!old.length) return NO;
    NSString *err = nil;
    [self importScriptText:old name:name error:&err];      // bản đang dùng thành .bak (bấm lần nữa là đổi lại)
    [self publishList];
    return YES;
}

+ (NSString *)runSource:(NSString *)src input:(NSString *)text error:(NSString **)error {
    if (!src.length || !text.length) return nil;
    JSContext *ctx = [JSContext new];
    __block NSString *jsError = nil;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *e) { jsError = [e toString]; };
    [ctx evaluateScript:@"var console = { log: function(){}, warn: function(){}, error: function(){} };"
                         "var $pb = { _s: '', readString: function(){ return this._s; }, writeString: function(s){ this._s = String(s); } };"];
    [ctx evaluateScript:src];
    if (jsError) { if (error) *error = [@"Script lỗi: " stringByAppendingString:jsError]; return nil; }
    if ([ctx[@"main"] isUndefined]) { if (error) *error = @"Script không có hàm main(text)."; return nil; }
    ctx[@"$pb"][@"_s"] = text;
    JSValue *ret = [ctx[@"main"] callWithArguments:@[ text ]];
    __block NSString *out = nil;
    if (ret.isObject && [ret hasProperty:@"then"]) {
        void (^ok)(JSValue *) = ^(JSValue *v) { out = v.isString ? [v toString] : nil; };
        void (^fail)(JSValue *) = ^(JSValue *v) { jsError = [v toString]; };
        [ret invokeMethod:@"then" withArguments:@[ ok, fail ]];
    } else if (ret.isString) out = [ret toString];
    if (jsError || !out.length || [out hasPrefix:@"❌"]) {
        if (error) *error = jsError ? [@"Script lỗi: " stringByAppendingString:jsError] : (out.length ? out : @"Script không trả về nội dung.");
        return nil;
    }
    return out;
}

+ (NSString *)importScriptAtPath:(NSString *)path name:(NSString *)name error:(NSString **)error {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text) { if (error) *error = @"Không đọc được file (cần file văn bản UTF-8)."; return nil; }
    return [self importScriptText:text name:name ?: path.lastPathComponent error:error];
}


+ (NSString *)buttonScript:(BOOL)cc {
    NSString *n = [NSDictionary dictionaryWithContentsOfFile:MVNutPath()][cc ? @"cc" : @"nc"];
    if (![n isKindOfClass:NSString.class] || !n.length) return nil;
    return [[NSFileManager defaultManager] fileExistsAtPath:[[self scriptsDirectory] stringByAppendingPathComponent:n]] ? n : nil;
}

+ (void)setButtonScript:(NSString *)name cc:(BOOL)cc {
    NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:MVNutPath()] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *k = cc ? @"cc" : @"nc", *other = cc ? @"nc" : @"cc";
    if (name.length) { d[k] = name; if ([d[other] isEqual:name]) [d removeObjectForKey:other]; }   // 1 script chỉ cho 1 nút
    else [d removeObjectForKey:k];
    [[NSFileManager defaultManager] createDirectoryAtPath:[self scriptsDirectory] withIntermediateDirectories:YES attributes:nil error:nil];
    [d writeToFile:MVNutPath() atomically:YES];
    if ([MVStore shared].isClient) [[MVStore shared] sendCommand:@{ @"op": @"setButtonScript", @"name": name ?: @"", @"cc": @(cc) }];
    else [self publishList];
}

+ (void)publishList {
    if ([MVStore shared].isClient) return;
    CFPreferencesSetAppValue(CFSTR("scriptList"), (__bridge CFArrayRef)[self availableScripts], (__bridge CFStringRef)kMVPrefsDomain);
    NSDictionary *nut = @{ @"cc": [self buttonScript:YES] ?: @"", @"nc": [self buttonScript:NO] ?: @"" };
    CFPreferencesSetAppValue(CFSTR("scriptButtons"), (__bridge CFDictionaryRef)nut, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    [MVSnapshot syncScriptsToAllApps];          // app đang mở (Facebook…) có ngay script mới, script đã xoá mất luôn
}

+ (BOOL)deleteScript:(NSString *)name {
    if (!name.length || [name containsString:@"/"] || [name hasPrefix:@"."] || [MVStore shared].isClient) return NO;
    NSString *path = [[self scriptsDirectory] stringByAppendingPathComponent:name];
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[path stringByAppendingString:@".bak"] error:nil];
    [MVContexts() removeObjectForKey:name];
    MVStore *st = [MVStore shared];
    for (MVFolder *f in [st.folders copy]) if ([f.scriptName isEqualToString:name]) [st setScript:nil forFolder:f];
    for (NSNumber *cc in @[@YES, @NO]) {
        NSString *n = [NSDictionary dictionaryWithContentsOfFile:MVNutPath()][cc.boolValue ? @"cc" : @"nc"];
        if ([n isEqual:name]) [self setButtonScript:nil cc:cc.boolValue];
    }
    [self publishList];
    return ok;
}

+ (void)exportToClientRoot:(NSString *)root {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *src = [[MVStore dataDirectory] stringByAppendingPathComponent:@"Scripts"];
    NSString *dst = [root stringByAppendingPathComponent:@"scripts"];
    [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *have = [fm contentsOfDirectoryAtPath:src error:nil] ?: @[];
    for (NSString *old in [fm contentsOfDirectoryAtPath:dst error:nil])
        if (![have containsObject:old]) [fm removeItemAtPath:[dst stringByAppendingPathComponent:old] error:nil];
    for (NSString *f in have) {
        NSString *a = [src stringByAppendingPathComponent:f], *b = [dst stringByAppendingPathComponent:f];
        NSDate *ma = [fm attributesOfItemAtPath:a error:nil].fileModificationDate;
        NSDate *mb = [fm attributesOfItemAtPath:b error:nil].fileModificationDate;
        if (mb && ma && [mb compare:ma] != NSOrderedAscending && ![f isEqualToString:kRecentFile]) continue;
        [fm removeItemAtPath:b error:nil];
        [fm copyItemAtPath:a toPath:b error:nil];
    }
}


#pragma mark - Sửa nhanh khu vực / tên chung cư

+ (NSString *)readScriptText:(NSString *)name {
    if (!name.length) return nil;
    return [NSString stringWithContentsOfFile:[[self scriptsDirectory] stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
}

static NSRange MVDictRange(NSString *text, NSString *dict) {
    NSRange d = [text rangeOfString:[NSString stringWithFormat:@"const %@", dict]];
    if (d.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    NSRange open = [text rangeOfString:@"{" options:0 range:NSMakeRange(d.location, text.length - d.location)];
    if (open.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    NSRange close = [text rangeOfString:@"\n};" options:0 range:NSMakeRange(open.location, text.length - open.location)];
    if (close.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(open.location, NSMaxRange(close) - open.location);   // từ "{" đến "\n};"
}

+ (NSArray<NSString *> *)keysInText:(NSString *)text dict:(NSString *)dict {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return @[];
    NSString *block = [text substringWithRange:r];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\"([^\"]+)\"\\s*:" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:block options:0 range:NSMakeRange(0, block.length)])
        [out addObject:[block substringWithRange:[m rangeAtIndex:1]]];
    return out;
}

static NSString *MVNoDia(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"D"];
    s = [[s stringByApplyingTransform:NSStringTransformStripCombiningMarks reverse:NO] lowercaseString];
    return [s stringByReplacingOccurrencesOfString:@"  " withString:@" "];
}

+ (NSString *)text:(NSString *)text addKey:(NSString *)name dict:(NSString *)dict cc:(BOOL)cc {
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length) return nil;
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    for (NSString *k in [self keysInText:text dict:dict])
        if ([MVNoDia(k) isEqualToString:MVNoDia(name)]) return nil;              // đã có
    NSString *nd = MVNoDia(name);
    NSMutableArray *syn = [NSMutableArray array];
    [syn addObject:nd];
    if (![nd isEqualToString:name.lowercaseString]) [syn addObject:name.lowercaseString];
    if (cc) { [syn addObject:[@"chung cu " stringByAppendingString:nd]]; [syn addObject:[@"cc " stringByAppendingString:nd]]; [syn addObject:[@"toa " stringByAppendingString:nd]]; }
    else    { [syn addObject:[@"pho " stringByAppendingString:nd]]; [syn addObject:[@"ngo " stringByAppendingString:nd]]; [syn addObject:[@"duong " stringByAppendingString:nd]]; }
    return [self text:text insertKey:name dict:dict syn:syn];
}

+ (NSString *)text:(NSString *)text insertKey:(NSString *)name dict:(NSString *)dict syn:(NSArray<NSString *> *)syn {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    for (NSString *k in [self keysInText:text dict:dict])
        if ([MVNoDia(k) isEqualToString:MVNoDia(name)]) return nil;
    NSMutableArray *q = [NSMutableArray array];
    for (NSString *s in (syn.count ? syn : @[ MVNoDia(name) ]))
        [q addObject:[NSString stringWithFormat:@"\"%@\"", [s stringByReplacingOccurrencesOfString:@"\"" withString:@""]]];
    NSString *line = [NSString stringWithFormat:@"\n    \"%@\": [%@],", [name stringByReplacingOccurrencesOfString:@"\"" withString:@""], [q componentsJoinedByString:@", "]];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:line];
}

+ (NSString *)titleAreaFor:(NSString *)name inText:(NSString *)text {
    NSRange r = MVDictRange(text, @"PROJECT_TITLE_AREAS");
    if (r.location == NSNotFound) return nil;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\"%@\"\\s*:\\s*\"([^\"]*)\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    return mm ? [text substringWithRange:[mm rangeAtIndex:1]] : nil;
}

+ (NSString *)text:(NSString *)text setTitleArea:(NSString *)area forKey:(NSString *)name {
    NSRange r = MVDictRange(text, @"PROJECT_TITLE_AREAS");
    if (r.location == NSNotFound || !area.length) return text;
    NSString *cleanName = [name stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *cleanArea = [area stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    // đã có key -> thay giá trị
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"(\"%@\"\\s*:\\s*)\"[^\"]*\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    if (mm) return [text stringByReplacingCharactersInRange:mm.range withString:[NSString stringWithFormat:@"%@\"%@\"", [text substringWithRange:[mm rangeAtIndex:1]], cleanArea]];
    NSString *line = [NSString stringWithFormat:@"\n    \"%@\": \"%@\",", cleanName, cleanArea];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:line];
}

// từ điển "tên": "khu vực" (STREET_AREAS cho NC). Chưa có thì tạo ở đầu file
+ (NSString *)mapValueFor:(NSString *)name dict:(NSString *)dict inText:(NSString *)text {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\"%@\"\\s*:\\s*\"([^\"]*)\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    return mm ? [text substringWithRange:[mm rangeAtIndex:1]] : nil;
}
+ (NSString *)text:(NSString *)text setMapValue:(NSString *)value forKey:(NSString *)name dict:(NSString *)dict {
    if (!value.length || !name.length) return text;
    if (MVDictRange(text, dict).location == NSNotFound)
        text = [NSString stringWithFormat:@"const %@ = {\n};\n\n%@", dict, text];
    NSRange r = MVDictRange(text, dict);
    NSString *cn = [name stringByReplacingOccurrencesOfString:@"\"" withString:@""], *cv = [value stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"(\"%@\"\\s*:\\s*)\"[^\"]*\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    if (mm) return [text stringByReplacingCharactersInRange:mm.range withString:[NSString stringWithFormat:@"%@\"%@\"", [text substringWithRange:[mm rangeAtIndex:1]], cv]];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:[NSString stringWithFormat:@"\n    \"%@\": \"%@\",", cn, cv]];
}

// Sau khi script chạy: mọi chỗ có tên trong STREET_AREAS (không nằm trong hashtag, chưa có khu vực ngay sau) → thêm khu vực
static NSString *MVApplyStreetAreas(NSString *out, JSContext *ctx) {
    JSValue *v = [ctx evaluateScript:@"(typeof STREET_AREAS === 'object' && STREET_AREAS) ? JSON.stringify(STREET_AREAS) : ''"];
    NSString *js = v.isString ? [v toString] : nil;
    if (!js.length) return out;
    NSDictionary *map = [NSJSONSerialization JSONObjectWithData:[js dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![map isKindOfClass:NSDictionary.class] || !map.count) return out;
    NSMutableString *m = [out mutableCopy];
    NSStringCompareOptions opt = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSCharacterSet *word = NSCharacterSet.alphanumericCharacterSet;
    for (NSString *key in map) {
        NSString *area = [map[key] isKindOfClass:NSString.class] ? [map[key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : nil;
        if (!area.length || !key.length) continue;
        NSRange search = NSMakeRange(0, m.length);
        while (search.length) {
            NSRange f = [m rangeOfString:key options:opt range:search];
            if (f.location == NSNotFound) break;
            NSUInteger end = NSMaxRange(f);
            search = NSMakeRange(end, m.length - end);
            if (f.location > 0 && [word characterIsMember:[m characterAtIndex:f.location - 1]]) continue;   // giữa 1 từ khác
            if (end < m.length && [word characterIsMember:[m characterAtIndex:end]]) continue;
            NSUInteger w = f.location;                                                                  // trong hashtag: bỏ qua
            while (w > 0 && ![NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[m characterAtIndex:w - 1]]) w--;
            if ([m characterAtIndex:w] == '#') continue;
            NSUInteger a = end;                                                                         // đã có khu vực ngay sau
            while (a < m.length && [@" ,-–|" containsString:[m substringWithRange:NSMakeRange(a, 1)]]) a++;
            if (a + area.length <= m.length && [[m substringWithRange:NSMakeRange(a, area.length)] compare:area options:opt] == NSOrderedSame) continue;
            NSString *ins = [@" " stringByAppendingString:area];
            [m insertString:ins atIndex:end];
            search = NSMakeRange(end + ins.length, m.length - end - ins.length);
        }
    }
    return m;
}

+ (NSString *)ensureHighlightHook:(NSString *)text {
    if (![text containsString:@"function buildContent(rawInput)"]) return nil;
    NSString *t = text;
    BOOL cc = [t containsString:@"if (hasCarSlot) {"];                 // script CC
    BOOL nc = !cc && [t containsString:@"function ncBuildTitle"];      // script NC
    if (!cc && !nc) return nil;
    if (![t containsString:@"const HL_EXTRA"]) {
        NSRange f = [t rangeOfString:@"function buildContent(rawInput) {"];
        if (f.location == NSNotFound) return nil;
        NSString *decl = nc ? @"const HL_EXTRA = {\n};\nvar NC_HL_ACTIVE = [];\n\n" : @"const HL_EXTRA = {\n};\n\n";
        t = [t stringByReplacingCharactersInRange:NSMakeRange(f.location, 0) withString:decl];
    }
    if ([t containsString:@"/*HLSCAN*/"]) return t;
    if (cc) {
        NSString *anchor = @"const normClean = removeVietnamese(strippedInput);";
        if (![t containsString:anchor]) return nil;
        t = [t stringByReplacingOccurrencesOfString:anchor
                withString:[anchor stringByAppendingString:@"\n    /*HLSCAN*/ if (typeof HL_EXTRA === \"object\") { for (const k in HL_EXTRA) { for (const s of HL_EXTRA[k]) { if (normClean.includes(removeVietnamese(s))) { highlightTag = k; break; } } if (highlightTag) break; } }"]];
        t = [t stringByReplacingOccurrencesOfString:@"    if (hasCarSlot) {\n        highlightTag = \"Có Slot Oto\";"
                withString:@"    if (highlightTag) {\n        /* uu tien cum noi bat nguoi dung them */\n    } else if (hasCarSlot) {\n        highlightTag = \"Có Slot Oto\";"];
        return t;
    }
    // NC: quét rawInput -> NC_HL_ACTIVE, đẩy vào details tiêu đề (tránh lặp nếu đã có trong tên)
    NSString *scanAnchor = @"const strippedInput = stripIconsAndEmojis(rawInput);";
    NSString *pushAnchor = @"if (isElevator) details.push(\"Có Thang Máy\");";
    if (![t containsString:scanAnchor] || ![t containsString:pushAnchor]) return nil;
    t = [t stringByReplacingOccurrencesOfString:scanAnchor
            withString:[scanAnchor stringByAppendingString:@"\n    /*HLSCAN*/ NC_HL_ACTIVE = []; if (typeof HL_EXTRA === \"object\") { var _nhl = removeVietnamese(String(rawInput||\"\")); for (var _k in HL_EXTRA) { for (var _i=0;_i<HL_EXTRA[_k].length;_i++){ if(_nhl.includes(removeVietnamese(HL_EXTRA[_k][_i]))){ NC_HL_ACTIVE.push(_k); break; } } } }"]];
    t = [t stringByReplacingOccurrencesOfString:pushAnchor
            withString:[pushAnchor stringByAppendingString:@"\n    /*HLPUSH*/ (typeof NC_HL_ACTIVE!==\"undefined\"?NC_HL_ACTIVE:[]).forEach(function(h){ if(h && base.indexOf(h)===-1) details.push(h); });"]];
    return t;
}

+ (NSString *)text:(NSString *)text removeKey:(NSString *)name dict:(NSString *)dict {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return text;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\\n[ \\t]*\"%@\"\\s*:\\s*(?:\\[[^\\]]*\\]|\"[^\"]*\")\\s*,?", esc] options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:r];
    if (!m) return text;
    return [text stringByReplacingCharactersInRange:m.range withString:@""];
}

@end
