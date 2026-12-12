// Soạn hợp đồng thuê nhà: điền mẫu Word của bạn, Claude đọc tin căn + ảnh CCCD, xuất .docx
#import "MVHopDong.h"
#import "MVShared.h"
#import "MVStore.h"
#import "MVHopDongTemplate.h"
#import <PhotosUI/PhotosUI.h>
#import <QuickLook/QuickLook.h>
#import <zlib.h>

#pragma mark - Cài đặt + Claude

static id MVHDPref(NSString *k) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    id v = [NSDictionary dictionaryWithContentsOfFile:p][k];                   // trong app: bản SpringBoard chép sang
    if (v) return v;
    CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)kMVPrefsDomain);
    return r ? CFBridgingRelease(r) : nil;                                     // trong SpringBoard
}

static BOOL MVHDHasAI(void) { return [MVHDPref(@"fbmAIKey") length] > 10; }

// content: chuỗi hoặc mảng khối (ảnh + chữ). Trả về chữ Claude viết.
static void MVHDClaude(NSString *system, id content, void (^done)(NSString *out, NSString *err)) {
    NSString *key = MVHDPref(@"fbmAIKey");
    if (key.length < 10) { done(nil, @"Chưa có API key (Cài đặt → CopyHTPN → FBMagic · Claude AI)."); return; }
    NSString *model = [MVHDPref(@"fbmAIModel") integerValue] == 1 ? @"claude-haiku-5-5" : @"claude-sonnet-5-5";
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 90;
    [r setValue:key forHTTPHeaderField:@"x-api-key"];
    [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"model": model, @"max_tokens": @3000, @"system": system,
        @"messages": @[ @{ @"role": @"user", @"content": content } ] } options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSString *out = nil, *err = error.localizedDescription;
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class]) {
            if (j[@"error"]) err = [NSString stringWithFormat:@"%@", j[@"error"][@"message"] ?: j[@"error"]];
            NSMutableString *t = [NSMutableString string];
            for (NSDictionary *b in j[@"content"]) if ([b[@"type"] isEqualToString:@"text"]) [t appendString:b[@"text"] ?: @""];
            if (t.length) out = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(out, out ? nil : (err ?: @"Không rõ lỗi")); });
    }] resume];
}

static NSDictionary *MVHDJSON(NSString *s) {
    NSRange a = [s rangeOfString:@"{"], b = [s rangeOfString:@"}" options:NSBackwardsSearch];
    if (a.location == NSNotFound || b.location == NSNotFound || b.location < a.location) return nil;
    NSData *d = [[s substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)] dataUsingEncoding:NSUTF8StringEncoding];
    id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [j isKindOfClass:NSDictionary.class] ? j : nil;
}

#pragma mark - Số, chữ, ngày

static long long MVHDNumber(NSString *s) {                    // "10tr", "10.000.000", "9,5 triệu" -> đồng
    if (!s.length) return 0;
    NSString *t = [[s lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    double mult = 1;
    if ([t containsString:@"tr"]) mult = 1e6; else if ([t containsString:@"k"] || [t containsString:@"nghìn"] || [t containsString:@"ngàn"]) mult = 1e3;
    if (mult > 1) {
        NSScanner *sc = [NSScanner scannerWithString:[t stringByReplacingOccurrencesOfString:@"," withString:@"."]];
        double v = 0; [sc scanDouble:&v];
        return (long long)llround(v * mult);
    }
    NSString *digits = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    return digits.longLongValue;
}

static NSString *MVHDMoney(long long v) {                     // 10000000 -> "10.000.000"
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    f.groupingSeparator = @".";
    f.usesGroupingSeparator = YES;
    return [f stringFromNumber:@(v)];
}

static NSString *MVHDRead3(int n, BOOL full) {                // đọc 0..999
    NSArray *d = @[@"không", @"một", @"hai", @"ba", @"bốn", @"năm", @"sáu", @"bảy", @"tám", @"chín"];
    int tram = n / 100, chuc = (n / 10) % 10, dv = n % 10;
    NSMutableArray *w = [NSMutableArray array];
    if (full || tram) [w addObjectsFromArray:@[d[tram], @"trăm"]];
    if (chuc == 0) { if (dv && (full || tram)) [w addObject:@"lẻ"]; }
    else if (chuc == 1) [w addObject:@"mười"];
    else [w addObjectsFromArray:@[d[chuc], @"mươi"]];
    if (dv) {
        if (dv == 1 && chuc > 1) [w addObject:@"mốt"];
        else if (dv == 5 && chuc > 0) [w addObject:@"lăm"];
        else if (dv == 4 && chuc > 1) [w addObject:@"tư"];
        else [w addObject:d[dv]];
    }
    return [w componentsJoinedByString:@" "];
}

static NSString *MVHDWords(long long v) {                      // 10000000 -> "Mười triệu đồng"
    if (v <= 0) return @"";
    NSArray *units = @[@"", @"nghìn", @"triệu", @"tỷ", @"nghìn tỷ"];
    NSMutableArray *groups = [NSMutableArray array];
    long long x = v;
    while (x > 0) { [groups addObject:@(x % 1000)]; x /= 1000; }
    NSMutableArray *w = [NSMutableArray array];
    for (NSInteger i = groups.count - 1; i >= 0; i--) {
        int g = [groups[i] intValue];
        if (!g) continue;
        BOOL full = i < (NSInteger)groups.count - 1;          // nhóm sau nhóm đầu: đọc đủ "không trăm"
        [w addObject:MVHDRead3(g, full)];
        if ([units[MIN(i, 4)] length]) [w addObject:units[MIN(i, 4)]];
    }
    NSString *s = [[w componentsJoinedByString:@" "] stringByAppendingString:@" đồng"];
    return [[[s substringToIndex:1] uppercaseString] stringByAppendingString:[s substringFromIndex:1]];
}

static NSDateFormatter *MVHDDF(void) {
    static NSDateFormatter *f;
    if (!f) { f = [NSDateFormatter new]; f.dateFormat = @"dd/MM/yyyy"; f.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"]; }
    return f;
}

static NSString *MVHDThoiHan(NSInteger m) {
    if (m <= 0) return @"";
    NSInteger y = m / 12, r = m % 12;
    if (!y) return [NSString stringWithFormat:@"%02ld tháng", (long)m];
    NSString *head = r ? [NSString stringWithFormat:@"%02ld năm %02ld tháng", (long)y, (long)r] : [NSString stringWithFormat:@"%02ld năm", (long)y];
    return [NSString stringWithFormat:@"%@, ( %ld tháng)", head, (long)m];
}

#pragma mark - Ghi file .docx (zip)

static NSData *MVHDInflate(const uint8_t *src, uint32_t clen, uint32_t ulen) {
    NSMutableData *out = [NSMutableData dataWithLength:ulen];
    z_stream s = {0};
    if (inflateInit2(&s, -15) != Z_OK) return nil;
    s.next_in = (Bytef *)src; s.avail_in = clen;
    s.next_out = out.mutableBytes; s.avail_out = ulen;
    int rc = inflate(&s, Z_FINISH);
    inflateEnd(&s);
    return rc == Z_STREAM_END ? out : nil;
}

static NSData *MVHDDeflate(NSData *in) {
    z_stream s = {0};
    if (deflateInit2(&s, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:deflateBound(&s, (uLong)in.length)];
    s.next_in = (Bytef *)in.bytes; s.avail_in = (uInt)in.length;
    s.next_out = out.mutableBytes; s.avail_out = (uInt)out.length;
    int rc = deflate(&s, Z_FINISH);
    out.length = s.total_out;
    deflateEnd(&s);
    return rc == Z_STREAM_END ? out : nil;
}

static void MVHDPut16(NSMutableData *d, uint16_t v) { uint8_t b[2] = { v & 0xff, v >> 8 }; [d appendBytes:b length:2]; }
static void MVHDPut32(NSMutableData *d, uint32_t v) { uint8_t b[4] = { v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, v >> 24 }; [d appendBytes:b length:4]; }

// values: {{khoá}} -> giá trị (đã escape XML). Trả về dữ liệu file .docx.
static NSData *MVHDBuildDocx(NSDictionary<NSString *, NSString *> *values) {
    NSMutableData *zip = [NSMutableData data], *central = [NSMutableData data];
    uint16_t dosTime = 0, dosDate = (uint16_t)(((2026 - 1980) << 9) | (1 << 5) | 1);
    for (int i = 0; i < kHDPartCount; i++) {
        const MVHDPart *p = &kHDParts[i];
        NSData *comp = [NSData dataWithBytesNoCopy:(void *)p->data length:p->clen freeWhenDone:NO];
        uint32_t crc = p->crc, ulen = p->ulen;
        if (!strcmp(p->name, "word/document.xml")) {
            NSData *raw = MVHDInflate(p->data, p->clen, p->ulen);
            NSMutableString *xml = [[NSMutableString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
            [values enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
                [xml replaceOccurrencesOfString:[NSString stringWithFormat:@"{{%@}}", k] withString:v options:0 range:NSMakeRange(0, xml.length)];
            }];
            NSData *filled = [xml dataUsingEncoding:NSUTF8StringEncoding];
            comp = MVHDDeflate(filled);
            crc = (uint32_t)crc32(0, filled.bytes, (uInt)filled.length);
            ulen = (uint32_t)filled.length;
        }
        uint32_t offset = (uint32_t)zip.length;
        uint16_t nlen = (uint16_t)strlen(p->name);
        // phần đầu cục bộ
        MVHDPut32(zip, 0x04034b50); MVHDPut16(zip, 20); MVHDPut16(zip, 0x0800); MVHDPut16(zip, 8);
        MVHDPut16(zip, dosTime); MVHDPut16(zip, dosDate); MVHDPut32(zip, crc);
        MVHDPut32(zip, (uint32_t)comp.length); MVHDPut32(zip, ulen); MVHDPut16(zip, nlen); MVHDPut16(zip, 0);
        [zip appendBytes:p->name length:nlen];
        [zip appendData:comp];
        // mục lục
        MVHDPut32(central, 0x02014b50); MVHDPut16(central, 20); MVHDPut16(central, 20); MVHDPut16(central, 0x0800); MVHDPut16(central, 8);
        MVHDPut16(central, dosTime); MVHDPut16(central, dosDate); MVHDPut32(central, crc);
        MVHDPut32(central, (uint32_t)comp.length); MVHDPut32(central, ulen); MVHDPut16(central, nlen);
        MVHDPut16(central, 0); MVHDPut16(central, 0); MVHDPut16(central, 0); MVHDPut16(central, 0);
        MVHDPut32(central, 0); MVHDPut32(central, offset);
        [central appendBytes:p->name length:nlen];
    }
    uint32_t cdOffset = (uint32_t)zip.length;
    [zip appendData:central];
    MVHDPut32(zip, 0x06054b50); MVHDPut16(zip, 0); MVHDPut16(zip, 0);
    MVHDPut16(zip, (uint16_t)kHDPartCount); MVHDPut16(zip, (uint16_t)kHDPartCount);
    MVHDPut32(zip, (uint32_t)central.length); MVHDPut32(zip, cdOffset); MVHDPut16(zip, 0);
    return zip;
}

static NSString *MVHDEsc(NSString *s) {
    NSString *t = s ?: @"";
    t = [t stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    t = [t stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    t = [t stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    // xuống dòng trong cùng đoạn
    return [t stringByReplacingOccurrencesOfString:@"\n" withString:@"</w:t><w:br/><w:t xml:space=\"preserve\">"];
}

#pragma mark - Giá trị điền vào mẫu

static NSDictionary<NSString *, NSString *> *MVHDValues(NSDictionary<NSString *, NSString *> *vin) {
    NSString *dots = @"………………………";
    NSString *(^v)(NSString *) = ^NSString *(NSString *k) {
        NSString *s = [vin[k] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return s.length ? s : nil;
    };
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"ngay_ky", @"a_ten", @"a_ns", @"a_cccd", @"a_noicap", @"a_hktt", @"b_ten", @"b_ns", @"b_cccd", @"b_noicap",
                          @"b_hktt", @"dia_chi", @"dien_tich", @"muc_dich", @"ngay_giao", @"tu_ngay", @"chu_tk", @"ngan_hang", @"so_tk", @"chi_nhanh"])
        out[k] = v(k) ?: dots;

    NSInteger months = [v(@"so_thang") integerValue];
    out[@"thoi_han"] = months > 0 ? MVHDThoiHan(months) : dots;
    NSDate *from = v(@"tu_ngay") ? [MVHDDF() dateFromString:v(@"tu_ngay")] : nil;
    NSDate *to = (from && months > 0) ? [NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitMonth value:months toDate:from options:0] : nil;
    out[@"den_ngay"] = to ? [MVHDDF() stringFromDate:to] : dots;

    long long gia = MVHDNumber(v(@"gia")), thangCoc = MAX([v(@"thang_coc") integerValue], 0);
    long long coc = v(@"coc") ? MVHDNumber(v(@"coc")) : gia * (thangCoc ?: 1);
    long long bt = v(@"boi_thuong") ? MVHDNumber(v(@"boi_thuong")) : coc;
    out[@"gia"] = gia ? MVHDMoney(gia) : dots;            out[@"gia_chu"] = gia ? MVHDWords(gia) : dots;
    out[@"coc"] = coc ? MVHDMoney(coc) : dots;            out[@"coc_chu"] = coc ? MVHDWords(coc) : dots;
    out[@"boi_thuong"] = bt ? MVHDMoney(bt) : dots;       out[@"boi_thuong_chu"] = bt ? MVHDWords(bt) : dots;
    NSInteger dong = MAX([v(@"thang_dong") integerValue], 1);
    out[@"ky_tt"] = [NSString stringWithFormat:@"Đóng %02ld tháng/lần, cọc %lld tháng", (long)dong, thangCoc ?: 1];
    out[@"han_tt"] = v(@"han_tt") ?: @"10";

    NSInteger pay = [v(@"pay") integerValue];             // 0 tiền mặt, 1 chuyển khoản, 2 cả hai
    out[@"cb_tm"] = (pay == 0 || pay == 2) ? @"☒" : @"☐";
    out[@"cb_ck"] = (pay == 1 || pay == 2) ? @"☒" : @"☐";

    NSArray *lines = [v(@"noi_that") ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSInteger row = 0;
    for (NSString *line in lines) {
        NSString *L = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!L.length || row >= 11) continue;
        NSArray *parts = [L componentsSeparatedByString:@"|"];
        if (parts.count < 2) parts = [L componentsSeparatedByString:@" - "];
        NSString *ten = [parts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *sl = parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"1";
        NSString *tt = parts.count > 2 ? [parts[2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"Sử dụng bình thường";
        if (sl.integerValue > 0 && [sl rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound)
            sl = [NSString stringWithFormat:@"%02ld chiếc", (long)sl.integerValue];
        row++;
        out[[NSString stringWithFormat:@"tb%ld_ten", (long)row]] = ten;
        out[[NSString stringWithFormat:@"tb%ld_sl", (long)row]] = sl;
        out[[NSString stringWithFormat:@"tb%ld_tt", (long)row]] = tt;
    }
    for (NSInteger k = row + 1; k <= 11; k++)
        for (NSString *s in @[@"ten", @"sl", @"tt"]) out[[NSString stringWithFormat:@"tb%ld_%@", (long)k, s]] = @"";

    out[@"thoa_thuan"] = v(@"thoa_thuan") ?: @"……………………………………………………………………………………………………";

    NSMutableDictionary *esc = [NSMutableDictionary dictionary];
    [out enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *s, BOOL *stop) { esc[k] = MVHDEsc(s); }];
    return esc;
}


// Lưu bên A + tài khoản cho lần sau, ghi file .docx, trả về đường dẫn
static NSString *MVHDMakeFile(NSDictionary<NSString *, NSString *> *v) {
    NSMutableDictionary *keep = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"a_ten", @"a_ns", @"a_cccd", @"a_noicap", @"a_hktt", @"pay", @"chu_tk", @"ngan_hang", @"so_tk", @"chi_nhanh", @"muc_dich"])
        if ([v[k] length]) keep[k] = v[k];
    [NSUserDefaults.standardUserDefaults setObject:keep forKey:@"MVHDLastA"];
    NSData *docx = MVHDBuildDocx(MVHDValues(v));
    NSArray *bits = [(v[@"b_ten"] ?: @"") componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:"]];
    NSString *b = [bits componentsJoinedByString:@" "];
    NSString *name = [NSString stringWithFormat:@"Hop dong thue nha - %@ - %@.docx", b.length ? b : @"khach",
                      [[MVHDDF() stringFromDate:[NSDate date]] stringByReplacingOccurrencesOfString:@"/" withString:@"-"]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    return [docx writeToFile:path atomically:YES] ? path : nil;
}


#pragma mark - Lịch sử soạn + Xem / Chia sẻ / Lưu file

// Lịch sử lưu trong cài đặt chung của CopyHTPN (qua SpringBoard) nên mở ở app nào cũng thấy.
// Mỗi lần soạn: { id, date, title, v = giá trị đã điền }. File Word tạo lại từ v khi cần.
static NSMutableArray<NSDictionary *> *gHDLog;

static NSMutableArray<NSDictionary *> *MVHDLog(void) {
    if (!gHDLog) {
        id raw = MVHDPref(@"hopDongLog");
        if (!raw) {
            NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
            raw = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"hopDongLog"];
        }
        gHDLog = [NSMutableArray array];
        if ([raw isKindOfClass:NSArray.class])
            for (NSDictionary *e in raw) if ([e isKindOfClass:NSDictionary.class] && [e[@"v"] isKindOfClass:NSDictionary.class]) [gHDLog addObject:e];
    }
    return gHDLog;
}

static void MVHDLogSave(void) {
    while (MVHDLog().count > 60) [gHDLog removeLastObject];
    [[MVStore shared] setSharedPref:@"hopDongLog" value:[gHDLog copy]];
}

static NSString *MVHDTitle(NSDictionary *v) {
    NSString *b = [v[@"b_ten"] length] ? v[@"b_ten"] : @"(chưa có tên khách)";
    return [v[@"dia_chi"] length] ? [NSString stringWithFormat:@"%@ · %@", b, v[@"dia_chi"]] : b;
}

static void MVHDLogAdd(NSDictionary *v) {
    NSMutableDictionary *plain = [NSMutableDictionary dictionary];
    [v enumerateKeysAndObjectsUsingBlock:^(id k, id o, BOOL *stop) { if ([o isKindOfClass:NSString.class]) plain[k] = o; }];
    [MVHDLog() insertObject:@{ @"id": NSUUID.UUID.UUIDString, @"date": [NSDate date], @"title": MVHDTitle(plain), @"v": plain } atIndex:0];
    MVHDLogSave();
}

@interface MVHDFile : NSObject <QLPreviewControllerDataSource>
@property (nonatomic, copy) NSString *path;
@end
@implementation MVHDFile
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)c { return 1; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)c previewItemAtIndex:(NSInteger)i { return [NSURL fileURLWithPath:self.path]; }

static MVHDFile *gHDPreviewSource;    // giữ nguồn cho màn xem trước

+ (void)preview:(NSString *)path from:(UIViewController *)vc {
    gHDPreviewSource = [MVHDFile new];
    gHDPreviewSource.path = path;
    QLPreviewController *q = [QLPreviewController new];
    q.dataSource = gHDPreviewSource;
    [vc presentViewController:q animated:YES completion:nil];
}

+ (void)share:(NSString *)path from:(UIViewController *)vc {
    UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    sh.popoverPresentationController.sourceView = vc.view;
    sh.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMaxY(vc.view.bounds) - 60, 1, 1);
    [vc presentViewController:sh animated:YES completion:nil];
}

+ (void)saveToFiles:(NSString *)path from:(UIViewController *)vc {
    UIDocumentPickerViewController *d = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[[NSURL fileURLWithPath:path]] asCopy:YES];
    [vc presentViewController:d animated:YES completion:nil];
}

// Bảng việc với 1 file hợp đồng (vừa tạo hoặc mở lại từ lịch sử)
+ (void)actionsFor:(NSString *)path title:(NSString *)title from:(UIViewController *)vc extra:(NSArray<UIAlertAction *> *)extra {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:path.lastPathComponent preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"👁 Xem" style:UIAlertActionStyleDefault handler:^(id _) { [self preview:path from:vc]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📤 Chia sẻ (Zalo, Messenger…)" style:UIAlertActionStyleDefault handler:^(id _) { [self share:path from:vc]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"💾 Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(id _) { [self saveToFiles:path from:vc]; }]];
    for (UIAlertAction *x in extra) [a addAction:x];
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = vc.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMidY(vc.view.bounds), 1, 1);
    [vc presentViewController:a animated:YES completion:nil];
}
@end

// Tạo file + ghi lịch sử + mở bảng Xem / Chia sẻ / Lưu
static void MVHDFinish(NSDictionary *v, UIViewController *vc) {
    NSString *path = MVHDMakeFile(v);
    if (!path) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không lưu được file" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
        return;
    }
    MVHDLogAdd(v);
    [MVHDFile actionsFor:path title:@"✅ Đã tạo hợp đồng" from:vc extra:nil];
}

#pragma mark - Biểu mẫu

typedef NS_ENUM(NSInteger, MVHDKind) { MVHDText, MVHDMulti, MVHDNum, MVHDMoneyK, MVHDDate, MVHDPay };

@interface MVHDForm : UITableViewController <UITextFieldDelegate, UITextViewDelegate, PHPickerViewControllerDelegate,
                                            UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) MVItem *item;
@property (nonatomic, copy) NSDictionary *preset;      // giá trị Claude đã điền (từ màn nhanh)
@end

@implementation MVHDForm {
    NSArray<NSDictionary *> *_sections;           // { title, footer, rows: [ {key, label, kind, hint} ] , cccd: @"a"/@"b" }
    NSMutableDictionary<NSString *, NSString *> *_v;
    NSString *_cccdSide;                          // "a" / "b" đang đọc
    NSMutableArray<UIImage *> *_cccdImages;
    UIAlertController *_busy;
}

static NSDictionary *MVHDRow(NSString *key, NSString *label, MVHDKind kind, NSString *hint) {
    return @{ @"key": key, @"label": label, @"kind": @(kind), @"hint": hint ?: @"" };
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Soạn hợp đồng";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Tạo Word" style:UIBarButtonItemStyleDone target:self action:@selector(_make)];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    _sections = @[
        @{ @"title": @"Căn nhà", @"footer": @"Nội thất: mỗi dòng 1 món, dạng \"Điều hòa | 1\" hoặc \"Tủ lạnh - 01 chiếc\" (tối đa 11 dòng).", @"rows": @[
            MVHDRow(@"dia_chi", @"Địa chỉ", MVHDText, @"13 Ngô Gia Khảm, Yết Kiêu, Hà Đông"),
            MVHDRow(@"dien_tich", @"Diện tích", MVHDText, @"35m x 4.5 tầng"),
            MVHDRow(@"muc_dich", @"Mục đích", MVHDText, @"Ở gia đình"),
            MVHDRow(@"noi_that", @"Nội thất", MVHDMulti, @"Điều hòa | 1\nNóng lạnh | 3") ] },
        @{ @"title": @"Bên A · cho thuê", @"cccd": @"a", @"rows": @[
            MVHDRow(@"a_ten", @"Họ tên", MVHDText, @"PHÙNG BÁ TRUNG"),
            MVHDRow(@"a_ns", @"Sinh năm", MVHDText, @"01/10/1982"),
            MVHDRow(@"a_cccd", @"Số CCCD", MVHDNum, nil),
            MVHDRow(@"a_noicap", @"Nơi cấp", MVHDText, @"Cục cảnh sát"),
            MVHDRow(@"a_hktt", @"HKTT", MVHDText, nil) ] },
        @{ @"title": @"Bên B · thuê", @"cccd": @"b", @"rows": @[
            MVHDRow(@"b_ten", @"Họ tên", MVHDText, nil),
            MVHDRow(@"b_ns", @"Sinh năm", MVHDText, nil),
            MVHDRow(@"b_cccd", @"Số CCCD", MVHDNum, nil),
            MVHDRow(@"b_noicap", @"Nơi cấp", MVHDText, @"Cục cảnh sát"),
            MVHDRow(@"b_hktt", @"HKTT", MVHDText, nil) ] },
        @{ @"title": @"Thời hạn", @"footer": @"Ngày dạng dd/mm/yyyy. \"Đến ngày\" tự tính từ ngày tính tiền + số tháng.", @"rows": @[
            MVHDRow(@"ngay_ky", @"Ngày ký", MVHDDate, nil),
            MVHDRow(@"ngay_giao", @"Ngày giao nhà", MVHDDate, nil),
            MVHDRow(@"tu_ngay", @"Tính tiền từ", MVHDDate, nil),
            MVHDRow(@"so_thang", @"Số tháng thuê", MVHDNum, @"12") ] },
        @{ @"title": @"Tiền", @"footer": @"Gõ 10tr, 9.5tr hoặc 10.000.000 đều được. Cọc và bồi thường để trống = tự tính.", @"rows": @[
            MVHDRow(@"gia", @"Giá / tháng", MVHDMoneyK, @"10tr"),
            MVHDRow(@"thang_dong", @"Đóng mấy tháng/lần", MVHDNum, @"3"),
            MVHDRow(@"thang_coc", @"Cọc mấy tháng", MVHDNum, @"1"),
            MVHDRow(@"coc", @"Tiền cọc", MVHDMoneyK, @"tự tính"),
            MVHDRow(@"boi_thuong", @"Bồi thường (bên A huỷ)", MVHDMoneyK, @"= tiền cọc"),
            MVHDRow(@"han_tt", @"Hạn đóng trước (ngày)", MVHDNum, @"10") ] },
        @{ @"title": @"Thanh toán", @"rows": @[
            MVHDRow(@"pay", @"Hình thức", MVHDPay, nil),
            MVHDRow(@"chu_tk", @"Chủ tài khoản", MVHDText, nil),
            MVHDRow(@"ngan_hang", @"Ngân hàng", MVHDText, nil),
            MVHDRow(@"so_tk", @"Số tài khoản", MVHDNum, nil),
            MVHDRow(@"chi_nhanh", @"Chi nhánh", MVHDText, nil) ] },
        @{ @"title": @"Thoả thuận khác", @"ai": @YES, @"footer": @"Gõ bằng lời thường (vd: cho nuôi 1 mèo, không hút thuốc trong nhà). Bấm ✨ để Claude viết thành điều khoản.", @"rows": @[
            MVHDRow(@"thoa_thuan", @"", MVHDMulti, @"Không có thì để trống") ] },
    ];

    // điền sẵn: bên A + tài khoản lần trước, ngày hôm nay
    _v = [NSMutableDictionary dictionary];
    NSDictionary *last = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"MVHDLastA"];
    if (last) [_v addEntriesFromDictionary:last];
    NSString *today = [MVHDDF() stringFromDate:[NSDate date]];
    _v[@"ngay_ky"] = today; _v[@"ngay_giao"] = today; _v[@"tu_ngay"] = today;
    _v[@"so_thang"] = @"12"; _v[@"thang_dong"] = @"3"; _v[@"thang_coc"] = @"1"; _v[@"han_tt"] = @"10";
    _v[@"muc_dich"] = _v[@"muc_dich"] ?: @"Ở gia đình";
    _v[@"a_noicap"] = _v[@"a_noicap"] ?: @"Cục cảnh sát";
    _v[@"b_noicap"] = @"Cục cảnh sát";
    _v[@"pay"] = _v[@"pay"] ?: @"1";
    if (self.preset) [_v addEntriesFromDictionary:self.preset];
    else [self _prefillFromItem];
}

- (void)_close { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }

#pragma mark Bảng

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _sections.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return _sections[s][@"title"]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return _sections[s][@"footer"]; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    NSInteger n = [_sections[s][@"rows"] count];
    if (_sections[s][@"cccd"] || _sections[s][@"ai"]) n++;            // nút đọc CCCD / ✨ Claude viết
    return n;
}

- (NSDictionary *)_rowAt:(NSIndexPath *)ip {
    NSArray *rows = _sections[ip.section][@"rows"];
    return ip.row < (NSInteger)rows.count ? rows[ip.row] : nil;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = [self _rowAt:ip];
    return [r[@"kind"] integerValue] == MVHDMulti ? 120 : 48;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = [self _rowAt:ip];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!r) {                                                          // dòng nút
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        c.textLabel.textColor = c.tintColor ?: UIColor.systemBlueColor;
        c.textLabel.text = _sections[ip.section][@"cccd"] ? @"📷 Đọc CCCD bằng ảnh (Claude)" : @"✨ Claude viết thành điều khoản";
        return c;
    }
    NSString *key = r[@"key"];
    MVHDKind kind = [r[@"kind"] integerValue];
    if (kind == MVHDPay) {
        c.textLabel.text = r[@"label"];
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Tiền mặt", @"Chuyển khoản", @"Cả hai"]];
        seg.selectedSegmentIndex = [_v[@"pay"] integerValue];
        [seg addTarget:self action:@selector(_paySeg:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = seg;
        [seg sizeToFit];
        return c;
    }
    if (kind == MVHDMulti) {
        UITextView *t = [[UITextView alloc] initWithFrame:CGRectInset(c.contentView.bounds, 12, 6)];
        t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        t.font = [UIFont systemFontOfSize:16];
        t.backgroundColor = UIColor.clearColor;
        t.text = _v[key] ?: @"";
        t.accessibilityIdentifier = key;
        t.delegate = self;
        [c.contentView addSubview:t];
        if (!t.text.length) { t.text = r[@"hint"]; t.textColor = UIColor.placeholderTextColor; }
        return c;
    }
    UILabel *l = [UILabel new];
    l.text = r[@"label"];
    l.font = [UIFont systemFontOfSize:15];
    l.textColor = UIColor.secondaryLabelColor;
    l.frame = CGRectMake(16, 0, 130, 48);
    [c.contentView addSubview:l];
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(150, 0, c.contentView.bounds.size.width - 160, 48)];
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    f.font = [UIFont systemFontOfSize:16];
    f.text = _v[key];
    f.placeholder = [r[@"hint"] length] ? r[@"hint"] : r[@"label"];
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.accessibilityIdentifier = key;
    f.delegate = self;
    f.returnKeyType = UIReturnKeyDone;
    if (kind == MVHDNum) f.keyboardType = UIKeyboardTypeNumberPad;
    if (kind == MVHDDate) f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    if ([key hasSuffix:@"_ten"]) f.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    [f addTarget:self action:@selector(_fieldChanged:) forControlEvents:UIControlEventEditingChanged];
    [c.contentView addSubview:f];
    return c;
}

- (void)_paySeg:(UISegmentedControl *)s { _v[@"pay"] = [@(s.selectedSegmentIndex) stringValue]; }
- (void)_fieldChanged:(UITextField *)f { _v[f.accessibilityIdentifier] = f.text ?: @""; }
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }

- (void)textViewDidBeginEditing:(UITextView *)t {
    if (t.textColor == UIColor.placeholderTextColor) { t.text = @""; t.textColor = UIColor.labelColor; }
}
- (void)textViewDidChange:(UITextView *)t { _v[t.accessibilityIdentifier] = t.text ?: @""; }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if ([self _rowAt:ip]) return;
    [self.view endEditing:YES];
    if (_sections[ip.section][@"cccd"]) [self _askCCCD:_sections[ip.section][@"cccd"]];
    else [self _aiClauses];
}

#pragma mark Bận / báo

- (void)_busy:(NSString *)msg {
    _busy = [UIAlertController alertControllerWithTitle:msg message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spin.translatesAutoresizingMaskIntoConstraints = NO;
    [spin startAnimating];
    [_busy.view addSubview:spin];
    [spin.centerXAnchor constraintEqualToAnchor:_busy.view.centerXAnchor].active = YES;
    [spin.bottomAnchor constraintEqualToAnchor:_busy.view.bottomAnchor constant:-18].active = YES;
    [self presentViewController:_busy animated:YES completion:nil];
}

- (void)_done:(void (^)(void))then {
    UIAlertController *b = _busy; _busy = nil;
    // hộp "đang đọc" có thể chưa kịp hiện (đang đóng màn chọn ảnh) -> vẫn chạy tiếp
    if (b.presentingViewController) [b dismissViewControllerAnimated:YES completion:then];
    else if (then) then();
}

- (void)_say:(NSString *)title msg:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Claude: đọc tin căn

- (void)_prefillFromItem {
    NSString *text = self.item.text;
    if (!text.length || !MVHDHasAI()) return;
    NSString *sys = @"Bạn đọc tin đăng cho thuê nhà tiếng Việt và trả về DUY NHẤT một JSON:\n"
        @"{\"dia_chi\": địa chỉ/vị trí căn (càng cụ thể càng tốt, không bịa số nhà), \"dien_tich\": vd \"70m²\" hoặc \"35m x 4 tầng\","
        @" \"gia\": giá thuê/tháng bằng số đồng (vd 10500000), \"noi_that\": [{\"ten\": tên thiết bị, \"sl\": số lượng (số, mặc định 1)}]}\n"
        @"Thông tin nào tin không có thì để chuỗi rỗng hoặc mảng rỗng. Không giải thích.";
    [self _busy:@"Claude đang đọc tin căn…"];
    MVHDClaude(sys, text, ^(NSString *out, NSString *err) {
        [self _done:^{
            NSDictionary *j = out ? MVHDJSON(out) : nil;
            if (!j) { if (err) [self _say:@"Không đọc được tin" msg:err]; return; }
            if ([j[@"dia_chi"] length]) self->_v[@"dia_chi"] = j[@"dia_chi"];
            if ([j[@"dien_tich"] length]) self->_v[@"dien_tich"] = j[@"dien_tich"];
            long long g = [j[@"gia"] longLongValue];
            if (g > 0) self->_v[@"gia"] = MVHDMoney(g);
            NSMutableArray *lines = [NSMutableArray array];
            for (NSDictionary *t in j[@"noi_that"]) {
                if (![t isKindOfClass:NSDictionary.class] || ![t[@"ten"] length]) continue;
                [lines addObject:[NSString stringWithFormat:@"%@ | %ld", t[@"ten"], (long)MAX([t[@"sl"] integerValue], 1)]];
            }
            if (lines.count) self->_v[@"noi_that"] = [lines componentsJoinedByString:@"\n"];
            [self.tableView reloadData];
        }];
    });
}

#pragma mark Claude: đọc CCCD

- (void)_askCCCD:(NSString *)side {
    if (!MVHDHasAI()) { [self _say:@"Chưa có API key" msg:@"Nhập key ở Cài đặt → CopyHTPN → FBMagic · Claude AI viết lại tin."]; return; }
    _cccdSide = side;
    _cccdImages = [NSMutableArray array];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[@"CCCD bên " stringByAppendingString:[side uppercaseString]]
        message:@"Chụp hoặc chọn ảnh mặt trước, thêm mặt sau để đọc ngày cấp / nơi cấp." preferredStyle:UIAlertControllerStyleActionSheet];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        [a addAction:[UIAlertAction actionWithTitle:@"📷 Chụp ảnh" style:UIAlertActionStyleDefault handler:^(id _) { [self _camera]; }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"🖼 Chọn từ Ảnh" style:UIAlertActionStyleDefault handler:^(id _) { [self _library]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_camera {
    UIImagePickerController *p = [UIImagePickerController new];
    p.sourceType = UIImagePickerControllerSourceTypeCamera;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [p dismissViewControllerAnimated:YES completion:^{
        if (img) [self->_cccdImages addObject:img];
        if (self->_cccdImages.count == 1) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thêm mặt sau?" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Không, đọc luôn" style:UIAlertActionStyleCancel handler:^(id _) { [self _readCCCD]; }]];
            BOOL cam = p.sourceType == UIImagePickerControllerSourceTypeCamera;
            [a addAction:[UIAlertAction actionWithTitle:cam ? @"Chụp mặt sau" : @"Chọn mặt sau" style:UIAlertActionStyleDefault
                                                handler:^(id _) { if (cam) [self _camera]; else [self _library]; }]];
            [self presentViewController:a animated:YES completion:nil];
        } else [self _readCCCD];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
    [p dismissViewControllerAnimated:YES completion:^{ if (self->_cccdImages.count) [self _readCCCD]; }];
}

- (void)_library {
    UIImagePickerController *p = [UIImagePickerController new];   // bộ chọn kiểu cũ: mở được trong bảng trên bàn phím
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:^{ [self _loadPicked:results]; }];
}

- (void)_loadPicked:(NSArray<PHPickerResult *> *)results {
    if (!results.count) return;
    dispatch_group_t g = dispatch_group_create();
    NSMutableArray *imgs = [NSMutableArray array];
    for (PHPickerResult *r in results) {
        if (![r.itemProvider canLoadObjectOfClass:UIImage.class]) continue;
        dispatch_group_enter(g);
        [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id obj, NSError *e) {
            if ([obj isKindOfClass:UIImage.class]) @synchronized (imgs) { [imgs addObject:obj]; }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        [self->_cccdImages addObjectsFromArray:imgs];
        [self _readCCCD];
    });
}

static NSString *MVHDJPEG64(UIImage *img) {
    CGFloat maxSide = 1600, s = MIN(1, maxSide / MAX(img.size.width, img.size.height));
    CGSize sz = CGSizeMake(floor(img.size.width * s), floor(img.size.height * s));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
    }];
    return [UIImageJPEGRepresentation(small, 0.85) base64EncodedStringWithOptions:0];
}

- (void)_readCCCD {
    if (!_cccdImages.count) return;
    NSMutableArray *content = [NSMutableArray array];
    for (UIImage *img in _cccdImages)
        [content addObject:@{ @"type": @"image", @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg", @"data": MVHDJPEG64(img) } }];
    [content addObject:@{ @"type": @"text", @"text": @"Đọc căn cước công dân / CMND Việt Nam trong ảnh." }];
    NSString *sys = @"Bạn đọc ảnh căn cước công dân (CCCD) / CMND Việt Nam. Trả về DUY NHẤT một JSON:\n"
        @"{\"ho_ten\": IN HOA có dấu, \"ngay_sinh\": dd/mm/yyyy, \"so\": số CCCD/CMND (chỉ chữ số),"
        @" \"noi_cap\": nơi cấp ghi trên thẻ (thường ở mặt sau, vd \"Cục Cảnh sát QLHC về TTXH\"), \"ngay_cap\": dd/mm/yyyy,"
        @" \"thuong_tru\": nơi thường trú / nơi cư trú}\n"
        @"Chỉ ghi đúng chữ trên thẻ, chỗ nào không đọc được thì để chuỗi rỗng. Không giải thích.";
    NSString *side = _cccdSide;
    [self _busy:@"Claude đang đọc CCCD…"];
    MVHDClaude(sys, content, ^(NSString *out, NSString *err) {
        [self _done:^{
            NSDictionary *j = out ? MVHDJSON(out) : nil;
            if (!j) { [self _say:@"Không đọc được CCCD" msg:err ?: @"Thử chụp rõ hơn, đủ sáng, không loá."]; return; }
            NSString *(^s)(NSString *) = ^NSString *(NSString *k) { id v = j[k]; return [v isKindOfClass:NSString.class] ? v : @""; };
            if (s(@"ho_ten").length) self->_v[[side stringByAppendingString:@"_ten"]] = [s(@"ho_ten") uppercaseString];
            if (s(@"ngay_sinh").length) self->_v[[side stringByAppendingString:@"_ns"]] = s(@"ngay_sinh");
            if (s(@"so").length) self->_v[[side stringByAppendingString:@"_cccd"]] = s(@"so");
            if (s(@"noi_cap").length) {
                NSString *nc = s(@"ngay_cap").length ? [NSString stringWithFormat:@"%@, ngày cấp %@", s(@"noi_cap"), s(@"ngay_cap")] : s(@"noi_cap");
                self->_v[[side stringByAppendingString:@"_noicap"]] = nc;
            }
            if (s(@"thuong_tru").length) self->_v[[side stringByAppendingString:@"_hktt"]] = s(@"thuong_tru");
            [self.tableView reloadData];
            [self _say:@"Đã đọc CCCD" msg:@"Kiểm tra lại từng ô trước khi tạo hợp đồng."];
        }];
    });
}

#pragma mark Claude: thoả thuận khác

- (void)_aiClauses {
    NSString *raw = [_v[@"thoa_thuan"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!raw.length) { [self _say:@"Chưa có nội dung" msg:@"Gõ thoả thuận bằng lời thường trước, vd: cho nuôi 1 mèo, không hút thuốc."]; return; }
    NSString *sys = @"Bạn viết lại các thoả thuận thêm giữa bên cho thuê (Bên A) và bên thuê (Bên B) thành điều khoản hợp đồng thuê nhà tiếng Việt.\n"
        @"- Mỗi ý một dòng, đánh số 1. 2. 3., văn phong hợp đồng, ngắn gọn, rõ ai làm gì.\n"
        @"- Giữ đúng ý và đúng mọi con số; KHÔNG thêm nghĩa vụ, khoản phạt hay quyền lợi nào mà người dùng không nêu.\n"
        @"- Chỉ trả về các dòng điều khoản, không tiêu đề, không giải thích, không markdown.";
    [self _busy:@"Claude đang viết điều khoản…"];
    MVHDClaude(sys, raw, ^(NSString *out, NSString *err) {
        [self _done:^{
            if (!out) { [self _say:@"Không viết được" msg:err]; return; }
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Điều khoản Claude viết" message:out preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Giữ bản của tôi" style:UIAlertActionStyleCancel handler:nil]];
            [a addAction:[UIAlertAction actionWithTitle:@"Dùng bản này" style:UIAlertActionStyleDefault handler:^(id _) {
                self->_v[@"thoa_thuan"] = out;
                [self.tableView reloadData];
            }]];
            [self presentViewController:a animated:YES completion:nil];
        }];
    });
}

#pragma mark Tạo file Word

- (NSDictionary<NSString *, NSString *> *)_values { return MVHDValues(_v); }

- (void)_make {
    [self.view endEditing:YES];
    if (![_v[@"b_ten"] length]) { [self _say:@"Thiếu tên bên thuê" msg:@"Điền tên bên B (hoặc đọc CCCD) trước."]; return; }
    MVHDFinish(_v, self);
}

@end



#pragma mark - Hợp đồng đã soạn

@interface MVHDHistory : UITableViewController
@end

@implementation MVHDHistory
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Hợp đồng đã soạn"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return MAX((NSInteger)MVHDLog().count, 1); }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (!MVHDLog().count) { c.textLabel.text = @"Chưa soạn hợp đồng nào"; c.textLabel.textColor = UIColor.secondaryLabelColor; return c; }
    NSDictionary *e = MVHDLog()[ip.row];
    NSDictionary *v = e[@"v"];
    c.textLabel.text = e[@"title"];
    c.textLabel.numberOfLines = 2;
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm dd/MM/yyyy";
    NSString *gia = [v[@"gia"] length] ? [NSString stringWithFormat:@" · %@ đ/tháng", v[@"gia"]] : @"";
    c.detailTextLabel.text = [NSString stringWithFormat:@"Soạn %@%@", [e[@"date"] isKindOfClass:NSDate.class] ? [f stringFromDate:e[@"date"]] : @"", gia];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!MVHDLog().count) return;
    NSDictionary *e = MVHDLog()[ip.row];
    NSString *path = MVHDMakeFile(e[@"v"]);
    if (!path) return;
    __weak typeof(self) ws = self;
    UIAlertAction *edit = [UIAlertAction actionWithTitle:@"✏️ Sửa lại" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDForm *f = [MVHDForm new];
        f.preset = e[@"v"];
        [ws.navigationController pushViewController:f animated:YES];
    }];
    UIAlertAction *del = [UIAlertAction actionWithTitle:@"🗑 Xoá khỏi lịch sử" style:UIAlertActionStyleDestructive handler:^(id _) {
        [MVHDLog() removeObject:e];
        MVHDLogSave();
        [ws.tableView reloadData];
    }];
    [MVHDFile actionsFor:path title:e[@"title"] from:self extra:@[edit, del]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!MVHDLog().count) return nil;
    UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [MVHDLog() removeObjectAtIndex:ip.row];
            MVHDLogSave();
            [tv reloadData];
            done(YES);
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[d]];
}
@end

#pragma mark - Chọn ảnh từ lịch sử CopyHTPN (ảnh vừa chép, vd CCCD khách gửi qua Zalo)

@interface MVHDRecent : UICollectionViewController
@property (nonatomic, copy) void (^onPick)(NSArray<UIImage *> *images);
@end

@implementation MVHDRecent {
    NSArray<MVItem *> *_items;
    NSMutableOrderedSet<MVItem *> *_sel;
}

- (instancetype)init {
    UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
    CGFloat w = floor((UIScreen.mainScreen.bounds.size.width - 4 * 6) / 3);
    l.itemSize = CGSizeMake(w, w);
    l.minimumInteritemSpacing = 6; l.minimumLineSpacing = 6;
    l.sectionInset = UIEdgeInsetsMake(6, 6, 6, 6);
    return [super initWithCollectionViewLayout:l];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ảnh đã chép";
    self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
    [self.collectionView registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"c"];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Thêm" style:UIBarButtonItemStyleDone target:self action:@selector(_add)];
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) {
        if (!i.imageCount) continue;
        [a addObject:i];
        if (a.count >= 60) break;
    }
    _items = a;
    _sel = [NSMutableOrderedSet orderedSet];
    if (!a.count) {
        UILabel *l = [UILabel new];
        l.text = @"Chưa có ảnh nào trong lịch sử CopyHTPN.\nVào Zalo nhấn giữ ảnh CCCD → Sao chép, rồi quay lại.";
        l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor;
        self.collectionView.backgroundView = l;
    }
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return _items.count; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:ip];
    for (UIView *v in c.contentView.subviews) [v removeFromSuperview];
    MVItem *it = _items[ip.item];
    UIImageView *iv = [[UIImageView alloc] initWithFrame:c.contentView.bounds];
    iv.image = it.image;
    iv.contentMode = UIViewContentModeScaleAspectFill;
    iv.clipsToBounds = YES;
    iv.layer.cornerRadius = 6;
    [c.contentView addSubview:iv];
    NSUInteger k = [_sel indexOfObject:it];
    if (k != NSNotFound) {
        iv.layer.borderWidth = 4; iv.layer.borderColor = UIColor.systemBlueColor.CGColor;
        UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(6, 6, 26, 26)];
        n.text = [@(k + 1) stringValue]; n.textAlignment = NSTextAlignmentCenter; n.textColor = UIColor.whiteColor;
        n.backgroundColor = UIColor.systemBlueColor; n.layer.cornerRadius = 13; n.clipsToBounds = YES;
        [c.contentView addSubview:n];
    }
    if (it.imageCount > 1) {
        UILabel *m = [[UILabel alloc] initWithFrame:CGRectMake(c.contentView.bounds.size.width - 40, c.contentView.bounds.size.height - 24, 34, 18)];
        m.text = [NSString stringWithFormat:@"×%lu", (unsigned long)it.imageCount];
        m.font = [UIFont boldSystemFontOfSize:12]; m.textColor = UIColor.whiteColor; m.textAlignment = NSTextAlignmentCenter;
        m.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6]; m.layer.cornerRadius = 9; m.clipsToBounds = YES;
        [c.contentView addSubview:m];
    }
    return c;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
    MVItem *it = _items[ip.item];
    if ([_sel containsObject:it]) [_sel removeObject:it]; else [_sel addObject:it];
    [cv reloadData];
}

- (void)_add {
    if (!_sel.count) { [self.navigationController popViewControllerAnimated:YES]; return; }
    MVStore *st = [MVStore shared];
    for (MVItem *it in _sel) [st requestFullImagesForItem:it];               // trong app: xin ảnh gốc từ SpringBoard
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.title = @"Đang lấy ảnh…";
    [self _collect:0];
}

- (void)_collect:(int)tries {
    MVStore *st = [MVStore shared];
    NSMutableArray *out = [NSMutableArray array];
    BOOL ready = YES;
    for (MVItem *it in _sel) {
        for (NSUInteger k = 0; k < it.imageCount; k++) {
            UIImage *im = [st fullImageForItem:it index:k];
            if (!im) { ready = NO; im = [it imageAtIndex:k]; }               // chưa có ảnh gốc: tạm dùng ảnh nhỏ
            if (im) [out addObject:im];
        }
    }
    if (!ready && tries < 24) {                                              // chờ tối đa ~6 giây
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self _collect:tries + 1]; });
        return;
    }
    if (self.onPick) self.onPick(out);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Màn nhanh: ảnh + nội dung đã copy -> Claude tự điền cả hợp đồng

@interface MVHDQuick : UIViewController <PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) MVItem *item;
@end

// 2 ô nhập: 0 = chủ nhà (Bên A), 1 = khách thuê (Bên B). Mỗi ô: nội dung dán + ảnh CCCD riêng.
@implementation MVHDQuick {
    UITextView *_text[2];
    UILabel *_imgLabel[2];
    UIStackView *_thumbs[2];
    NSMutableArray<UIImage *> *_images[2];
    NSInteger _pickSide;
    UIAlertController *_busy;
    NSMutableDictionary<NSString *, UITextField *> *_main;    // thông tin chính bạn tự nhập (ưu tiên hơn Claude)
    UIDatePicker *_ngay;
}

static UIButton *MVHDBtn(NSString *title, id target, SEL action, BOOL primary, NSInteger tag) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:primary ? 18 : 13 weight:primary ? UIFontWeightSemibold : UIFontWeightRegular];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.7;
    b.backgroundColor = primary ? UIColor.systemBlueColor : UIColor.tertiarySystemFillColor;
    [b setTitleColor:primary ? UIColor.whiteColor : UIColor.labelColor forState:UIControlStateNormal];
    b.layer.cornerRadius = 10;
    b.tag = tag;
    [b.heightAnchor constraintEqualToConstant:primary ? 50 : 38].active = YES;
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UIView *)_mainBox {
    UILabel *h = [UILabel new];
    h.text = @"📋 Thông tin chính";
    h.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    UILabel *sub = [UILabel new];
    sub.text = @"Ô nào để trống thì Claude lấy từ nội dung bên dưới.";
    sub.numberOfLines = 0;
    sub.font = [UIFont systemFontOfSize:13];
    sub.textColor = UIColor.secondaryLabelColor;
    NSMutableArray *rows = [NSMutableArray arrayWithObjects:h, sub, nil];
    _main = [NSMutableDictionary dictionary];
    NSArray *spec = @[ @[@"dia_chi", @"Địa chỉ nhà", @"số nhà, đường, phường, quận", @0],
                       @[@"dt", @"Diện tích (m²)", @"vd 35", @1],
                       @[@"tang", @"Số tầng", @"vd 4.5", @2],
                       @[@"gia", @"Giá thuê / tháng", @"vd 10tr", @0],
                       @[@"so_thang", @"Thuê bao lâu (tháng)", @"12", @1],
                       @[@"thang_dong", @"Đóng mấy tháng/lần", @"3", @1],
                       @[@"thang_coc", @"Cọc mấy tháng", @"1", @1] ];
    for (NSArray *r in spec) {
        UILabel *l = [UILabel new];
        l.text = r[1];
        l.font = [UIFont systemFontOfSize:15];
        [l.widthAnchor constraintEqualToConstant:150].active = YES;
        UITextField *f = [UITextField new];
        f.placeholder = r[2];
        f.font = [UIFont systemFontOfSize:15];
        f.borderStyle = UITextBorderStyleRoundedRect;
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        NSInteger kb = [r[3] integerValue];
        f.keyboardType = kb == 1 ? UIKeyboardTypeNumberPad : kb == 2 ? UIKeyboardTypeDecimalPad : UIKeyboardTypeDefault;
        _main[r[0]] = f;
        UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[l, f]];
        line.spacing = 8;
        line.alignment = UIStackViewAlignmentCenter;
        [rows addObject:line];
    }
    UILabel *dl = [UILabel new];
    dl.text = @"Tính tiền từ ngày";
    dl.font = [UIFont systemFontOfSize:15];
    _ngay = [UIDatePicker new];
    _ngay.datePickerMode = UIDatePickerModeDate;
    _ngay.preferredDatePickerStyle = UIDatePickerStyleCompact;
    _ngay.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    UIStackView *dline = [[UIStackView alloc] initWithArrangedSubviews:@[dl, [UIView new], _ngay]];
    dline.alignment = UIStackViewAlignmentCenter;
    [rows addObject:dline];

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:rows];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 8;
    st.layoutMargins = UIEdgeInsetsMake(12, 12, 12, 12);
    st.layoutMarginsRelativeArrangement = YES;
    st.backgroundColor = UIColor.secondarySystemBackgroundColor;
    st.layer.cornerRadius = 12;
    return st;
}

// Thông tin chính đã nhập -> khoá giống biểu mẫu
- (NSDictionary *)_mainValues {
    NSString *(^t)(NSString *) = ^NSString *(NSString *k) {
        return [self->_main[k].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
    };
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    if (t(@"dia_chi").length) m[@"dia_chi"] = t(@"dia_chi");
    NSString *dt = t(@"dt"), *tang = t(@"tang");
    if (dt.length || tang.length) {
        NSString *a = dt.length ? ([dt rangeOfString:@"m"].location == NSNotFound ? [dt stringByAppendingString:@"m²"] : dt) : @"";
        m[@"dien_tich"] = tang.length ? (a.length ? [NSString stringWithFormat:@"%@ x %@ tầng", a, tang] : [tang stringByAppendingString:@" tầng"]) : a;
    }
    if (t(@"gia").length) m[@"gia"] = t(@"gia");
    for (NSString *k in @[@"so_thang", @"thang_dong", @"thang_coc"]) if (t(k).length) m[k] = t(k);
    m[@"tu_ngay"] = [MVHDDF() stringFromDate:_ngay.date];
    return m;
}

- (UIView *)_box:(NSInteger)side title:(NSString *)title hint:(NSString *)hint {
    UILabel *h = [UILabel new];
    h.text = title;
    h.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    UILabel *sub = [UILabel new];
    sub.text = hint;
    sub.numberOfLines = 0;
    sub.font = [UIFont systemFontOfSize:13];
    sub.textColor = UIColor.secondaryLabelColor;

    UITextView *t = [UITextView new];
    t.font = [UIFont systemFontOfSize:15];
    t.layer.cornerRadius = 8;
    t.backgroundColor = UIColor.tertiarySystemFillColor;
    t.textContainerInset = UIEdgeInsetsMake(8, 6, 8, 6);
    [t.heightAnchor constraintEqualToConstant:140].active = YES;
    _text[side] = t;

    _imgLabel[side] = [UILabel new];
    _imgLabel[side].font = [UIFont systemFontOfSize:13];
    _imgLabel[side].textColor = UIColor.secondaryLabelColor;
    _thumbs[side] = [UIStackView new];
    _thumbs[side].spacing = 6;
    [_thumbs[side].heightAnchor constraintEqualToConstant:50].active = YES;
    UIStackView *thumbRow = [[UIStackView alloc] initWithArrangedSubviews:@[_thumbs[side], [UIView new]]];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[
        MVHDBtn(@"📋 Dán", self, @selector(_paste:), NO, side),
        MVHDBtn(@"🕘 Đã chép", self, @selector(_recent:), NO, side),
        MVHDBtn(@"📷 Chụp", self, @selector(_camera:), NO, side),
        MVHDBtn(@"🖼 Ảnh", self, @selector(_library:), NO, side),
        MVHDBtn(@"Xoá", self, @selector(_clear:), NO, side) ]];
    row.distribution = UIStackViewDistributionFillEqually;
    row.spacing = 6;

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[h, sub, t, row, _imgLabel[side], thumbRow]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 8;
    st.layoutMargins = UIEdgeInsetsMake(12, 12, 12, 12);
    st.layoutMarginsRelativeArrangement = YES;
    st.backgroundColor = UIColor.secondarySystemBackgroundColor;
    st.layer.cornerRadius = 12;
    return st;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Soạn hợp đồng";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Điền tay" style:UIBarButtonItemStylePlain target:self action:@selector(_manual)];
    _images[0] = [NSMutableArray array];
    _images[1] = [NSMutableArray array];

    UIView *boxA = [self _box:0 title:@"🏠 Chủ nhà · Bên A"
        hint:@"Dán tin căn / thông tin chủ nhà / tài khoản nhận tiền, thêm ảnh CCCD chủ nhà (để trống = dùng thông tin lần trước)."];
    UIView *boxB = [self _box:1 title:@"👤 Khách thuê · Bên B"
        hint:@"Dán tin nhắn chốt với khách (giá, cọc, ngày vào, thời hạn, thoả thuận thêm…) và thêm ảnh CCCD khách."];
    if (self.item.text.length) _text[0].text = self.item.text;

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[[self _mainBox], boxA, boxB,
        MVHDBtn(@"✨ Claude tạo hợp đồng", self, @selector(_go), YES, 0),
        MVHDBtn(@"🗂 Hợp đồng đã soạn", self, @selector(_history), NO, 0)]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 14;
    st.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.alwaysBounceVertical = YES;
    [self.view addSubview:sc];
    [sc addSubview:st];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-20],
        [st.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [st.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
    if (@available(iOS 15.0, *)) [sc.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor].active = YES;
    else [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor].active = YES;
    [self _refresh];
}

- (void)_close { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_history { [self.navigationController pushViewController:[MVHDHistory new] animated:YES]; }

- (void)_manual {
    MVHDForm *f = [MVHDForm new];
    f.item = self.item;
    [self.navigationController pushViewController:f animated:YES];
}

- (void)_refresh {
    for (NSInteger side = 0; side < 2; side++) {
        _imgLabel[side].text = _images[side].count ? [NSString stringWithFormat:@"Ảnh CCCD: %lu ảnh", (unsigned long)_images[side].count] : @"Chưa có ảnh CCCD";
        for (UIView *v in _thumbs[side].arrangedSubviews) [v removeFromSuperview];
        for (UIImage *img in _images[side]) {
            UIImageView *iv = [[UIImageView alloc] initWithImage:img];
            iv.contentMode = UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            iv.layer.cornerRadius = 6;
            [iv.widthAnchor constraintEqualToConstant:72].active = YES;
            [_thumbs[side] addArrangedSubview:iv];
        }
    }
}

// Dán từ bộ nhớ tạm: chữ vào ô, ảnh vào ảnh CCCD của bên đó
- (void)_paste:(UIButton *)b {
    NSInteger side = b.tag;
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    BOOL got = NO;
    if (pb.hasImages) { [_images[side] addObjectsFromArray:pb.images ?: @[]]; got = YES; }
    NSString *str = pb.hasStrings ? pb.string : nil;
    if (str.length && ![_text[side].text containsString:str]) {
        _text[side].text = _text[side].text.length ? [NSString stringWithFormat:@"%@\n\n%@", _text[side].text, str] : str;
        got = YES;
    }
    if (!got) [self _say:@"Bộ nhớ tạm trống" msg:@"Copy nội dung hoặc ảnh CCCD trước rồi bấm Dán."];
    [self _refresh];
}

- (void)_recent:(UIButton *)b {
    NSInteger side = b.tag;
    MVHDRecent *r = [MVHDRecent new];
    __weak typeof(self) ws = self;
    r.onPick = ^(NSArray<UIImage *> *imgs) {
        __strong typeof(ws) s2 = ws;
        if (!s2) return;
        [s2->_images[side] addObjectsFromArray:imgs];
        [s2 _refresh];
    };
    [self.navigationController pushViewController:r animated:YES];
}

- (void)_clear:(UIButton *)b { _text[b.tag].text = @""; [_images[b.tag] removeAllObjects]; [self _refresh]; }

- (void)_camera:(UIButton *)b {
    _pickSide = b.tag;
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) { [self _library:b]; return; }
    UIImagePickerController *p = [UIImagePickerController new];
    p.sourceType = UIImagePickerControllerSourceTypeCamera;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    if (img) [_images[_pickSide] addObject:img];
    [p dismissViewControllerAnimated:YES completion:^{ [self _refresh]; }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p { [p dismissViewControllerAnimated:YES completion:nil]; }

- (void)_library:(UIButton *)b {
    _pickSide = b.tag;
    // dùng bộ chọn ảnh kiểu cũ (giống nút Chụp) vì bộ chọn mới của iOS không mở được trong bảng trên bàn phím
    UIImagePickerController *p = [UIImagePickerController new];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)_say:(NSString *)title msg:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_go {
    [self.view endEditing:YES];
    if (!MVHDHasAI()) { [self _say:@"Chưa có API key" msg:@"Nhập key ở Cài đặt → CopyHTPN → FBMagic · Claude AI viết lại tin."]; return; }
    NSString *ta = [_text[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *tb = [_text[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!tb.length && !_images[1].count) { [self _say:@"Thiếu thông tin khách" msg:@"Dán nội dung hoặc thêm ảnh CCCD (📋 Dán / 🕘 Đã chép) vào ô Khách thuê."]; return; }

    NSDictionary *lastA = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"MVHDLastA"] ?: @{};
    NSData *lastJ = [NSJSONSerialization dataWithJSONObject:lastA options:0 error:nil];
    NSString *today = [MVHDDF() stringFromDate:[NSDate date]];
    NSString *sys = [NSString stringWithFormat:
        @"Bạn điền hợp đồng thuê nhà ở Việt Nam. Hôm nay là %@.\n"
        @"Người dùng gửi 2 phần: PHẦN CHỦ NHÀ (Bên A = bên cho thuê) và PHẦN KHÁCH THUÊ (Bên B = bên thuê). Mỗi phần có thể có ảnh căn cước "
        @"(CCCD/CMND, mặt trước/sau) và nội dung dán (tin đăng căn, tin nhắn thoả thuận giá, cọc, ngày vào, thời hạn…). Ảnh trong phần nào là của bên đó.\n"
        @"Thông tin bên A + tài khoản đã lưu lần trước (dùng khi phần chủ nhà không có): %@\n"
        @"Trả về DUY NHẤT một JSON, mọi giá trị là chuỗi (trừ noi_that):\n"
        @"{\"a_ten\",\"a_ns\",\"a_cccd\",\"a_noicap\",\"a_hktt\",\"b_ten\",\"b_ns\",\"b_cccd\",\"b_noicap\",\"b_hktt\","
        @"\"dia_chi\",\"dien_tich\",\"muc_dich\",\"noi_that\":[{\"ten\",\"sl\"}],\"ngay_ky\",\"ngay_giao\",\"tu_ngay\",\"so_thang\","
        @"\"gia\",\"thang_dong\",\"thang_coc\",\"coc\",\"boi_thuong\",\"han_tt\",\"pay\",\"chu_tk\",\"ngan_hang\",\"so_tk\",\"chi_nhanh\",\"thoa_thuan\"}\n"
        @"Quy tắc: họ tên IN HOA có dấu; ngày dd/mm/yyyy; số CCCD chỉ chữ số; a_noicap/b_noicap = nơi cấp ghi trên thẻ (kèm \", ngày cấp dd/mm/yyyy\" nếu đọc được); "
        @"*_hktt = nơi thường trú; gia/coc/boi_thuong = số đồng chỉ chữ số (vd 10500000); so_thang/thang_dong/thang_coc/han_tt = số; "
        @"pay = \"0\" tiền mặt, \"1\" chuyển khoản, \"2\" cả hai; thoa_thuan = các thoả thuận thêm trong nội dung, viết thành điều khoản đánh số 1. 2. "
        @"(không thêm điều gì người dùng không nêu). Ngày ký mặc định hôm nay. Thông tin nào không có thì để chuỗi rỗng, TUYỆT ĐỐI không bịa.",
        today, [[NSString alloc] initWithData:lastJ encoding:NSUTF8StringEncoding] ?: @"{}"];

    NSDictionary *mainV = [self _mainValues];
    NSData *mainJ = [NSJSONSerialization dataWithJSONObject:mainV options:0 error:nil];
    NSMutableArray *content = [NSMutableArray array];
    [content addObject:@{ @"type": @"text", @"text": [@"=== THÔNG TIN CHÍNH DO NGƯỜI DÙNG NHẬP (đúng, ưu tiên hơn nội dung) ===\n"
        stringByAppendingString:[[NSString alloc] initWithData:mainJ encoding:NSUTF8StringEncoding] ?: @"{}"] }];
    NSArray *titles = @[@"PHẦN CHỦ NHÀ (Bên A)", @"PHẦN KHÁCH THUÊ (Bên B)"];
    NSString *texts[2] = { ta, tb };
    for (NSInteger side = 0; side < 2; side++) {
        [content addObject:@{ @"type": @"text", @"text": [NSString stringWithFormat:@"=== %@ ===\nNội dung:\n%@\nẢnh CCCD của phần này: %lu ảnh (ngay sau đây).",
                                                          titles[side], texts[side].length ? texts[side] : @"(trống)", (unsigned long)_images[side].count] }];
        for (UIImage *img in _images[side])
            [content addObject:@{ @"type": @"image", @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg", @"data": MVHDJPEG64(img) } }];
    }

    _busy = [UIAlertController alertControllerWithTitle:@"Claude đang điền hợp đồng…" message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spin.translatesAutoresizingMaskIntoConstraints = NO;
    [spin startAnimating];
    [_busy.view addSubview:spin];
    [spin.centerXAnchor constraintEqualToAnchor:_busy.view.centerXAnchor].active = YES;
    [spin.bottomAnchor constraintEqualToAnchor:_busy.view.bottomAnchor constant:-18].active = YES;
    [self presentViewController:_busy animated:YES completion:nil];

    MVHDClaude(sys, content, ^(NSString *out, NSString *err) {
        UIAlertController *b = self->_busy; self->_busy = nil;
        void (^then)(void) = ^{
            NSDictionary *j = out ? MVHDJSON(out) : nil;
            if (!j) { [self _say:@"Claude chưa điền được" msg:err ?: @"Thử lại, hoặc chụp CCCD rõ hơn."]; return; }
            NSMutableDictionary *v = [self _flatten:j lastA:lastA];
            [v addEntriesFromDictionary:mainV];                                // bạn nhập thì lấy của bạn
            if (![j[@"ngay_giao"] isKindOfClass:NSString.class] || ![j[@"ngay_giao"] length]) v[@"ngay_giao"] = v[@"tu_ngay"];
            long long g = MVHDNumber(v[@"gia"]);
            if (g > 0) v[@"gia"] = MVHDMoney(g);
            [self _review:v];
        };
        if (b.presentingViewController) [b dismissViewControllerAnimated:YES completion:then]; else then();
    });
}

// JSON của Claude -> giá trị dạng chuỗi như biểu mẫu
- (NSMutableDictionary *)_flatten:(NSDictionary *)j lastA:(NSDictionary *)lastA {
    NSMutableDictionary *v = [lastA mutableCopy];
    [j enumerateKeysAndObjectsUsingBlock:^(NSString *k, id obj, BOOL *stop) {
        if ([obj isKindOfClass:NSString.class] && [obj length]) v[k] = obj;
        else if ([obj isKindOfClass:NSNumber.class]) v[k] = [obj stringValue];
    }];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSDictionary *t in [j[@"noi_that"] isKindOfClass:NSArray.class] ? j[@"noi_that"] : @[]) {
        if (![t isKindOfClass:NSDictionary.class] || ![t[@"ten"] length]) continue;
        [lines addObject:[NSString stringWithFormat:@"%@ | %@", t[@"ten"], [t[@"sl"] description].length ? [t[@"sl"] description] : @"1"]];
    }
    if (lines.count) v[@"noi_that"] = [lines componentsJoinedByString:@"\n"];
    NSString *today = [MVHDDF() stringFromDate:[NSDate date]];
    if (![v[@"ngay_ky"] length]) v[@"ngay_ky"] = today;
    if (![v[@"tu_ngay"] length]) v[@"tu_ngay"] = [v[@"ngay_giao"] length] ? v[@"ngay_giao"] : today;
    if (![v[@"ngay_giao"] length]) v[@"ngay_giao"] = v[@"tu_ngay"];
    if (![v[@"so_thang"] length]) v[@"so_thang"] = @"12";
    if (![v[@"thang_dong"] length]) v[@"thang_dong"] = @"3";
    if (![v[@"thang_coc"] length]) v[@"thang_coc"] = @"1";
    if (![v[@"muc_dich"] length]) v[@"muc_dich"] = @"Ở gia đình";
    if (![v[@"pay"] length]) v[@"pay"] = @"1";
    for (NSString *k in @[@"gia", @"coc", @"boi_thuong"]) {                     // hiện dạng 10.000.000 cho dễ đọc
        long long n = MVHDNumber(v[k]);
        if (n > 0) v[k] = MVHDMoney(n);
    }
    return v;
}

// Tóm tắt để kiểm tra nhanh, rồi tạo file ngay
- (void)_review:(NSMutableDictionary *)v {
    NSDictionary *full = MVHDValues(v);                                         // đã tính đến ngày, cọc… (có escape XML)
    NSString *(^plain)(NSString *) = ^NSString *(NSString *k) {
        NSString *s = full[k] ?: @"";
        s = [s stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        return s;
    };
    NSString *msg = [NSString stringWithFormat:
        @"Bên A: %@ · %@\nBên B: %@ · %@\nNhà: %@\nGiá: %@ đ/tháng · Cọc: %@ đ\nTừ %@ đến %@ (%@)\n%@\n\nKiểm tra kỹ số CCCD, ngày, tiền trước khi ký.",
        plain(@"a_ten"), plain(@"a_cccd"), plain(@"b_ten"), plain(@"b_cccd"), plain(@"dia_chi"),
        plain(@"gia"), plain(@"coc"), plain(@"tu_ngay"), plain(@"den_ngay"), plain(@"thoi_han"), plain(@"ky_tt")];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Claude đã điền" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Sửa chi tiết" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDForm *f = [MVHDForm new];
        f.item = self.item;
        f.preset = v;
        [self.navigationController pushViewController:f animated:YES];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tạo file Word" style:UIAlertActionStyleDefault handler:^(id _) { MVHDFinish(v, self); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.preferredAction = a.actions[1];
    [self presentViewController:a animated:YES completion:nil];
}

@end

@implementation MVHopDong
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)vc {
    MVHDQuick *q = [MVHDQuick new];                                  // mặc định: màn nhanh (ảnh + nội dung -> Claude điền)
    q.item = (item.type == MVItemTypeImage) ? nil : item;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:q];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    UIViewController *top = vc;
    while (top.presentedViewController) top = top.presentedViewController;
    [top presentViewController:nav animated:YES completion:nil];
}
@end
