// Soạn hợp đồng thuê nhà: điền mẫu Word của bạn, Claude đọc tin căn + ảnh CCCD, xuất .docx
#import "MVHopDong.h"
#import "MVShared.h"
#import "MVStore.h"
#import "MVHopDongTemplate.h"
#import <PhotosUI/PhotosUI.h>
#import <QuickLook/QuickLook.h>
#import <zlib.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#pragma mark - Cài đặt + Claude

static id MVHDPref(NSString *k) {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    id v = [NSDictionary dictionaryWithContentsOfFile:p][k];                   // trong app: bản SpringBoard chép sang
    if (v) return v;
    CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)kMVPrefsDomain);
    return r ? CFBridgingRelease(r) : nil;                                     // trong SpringBoard
}

static BOOL MVHDHasAI(void) { return [MVHDPref(@"fbmAIKey") length] > 10; }

// Công tắc AI của Hợp đồng (Cài đặt › CopyHTPN, hoặc ngay trong màn hợp đồng). Đổi trong màn hợp đồng có hiệu lực ngay ở app này.
static NSNumber *gHDAIOverride;
static BOOL MVHDAISwitch(void) {
    if (gHDAIOverride) return gHDAIOverride.boolValue;
    id v = MVHDPref(@"hdAI");
    return v ? [v boolValue] : YES;
}
static BOOL MVHDAIOn(void) { return MVHDAISwitch() && MVHDHasAI(); }
static void MVHDSetAI(BOOL on) {
    gHDAIOverride = @(on);
    [[MVStore shared] setSharedPref:@"hdAI" value:@(on)];
}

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
static void MVHDTransform(NSMutableString *xml, NSDictionary *raw, BOOL mark);
static void MVHDApplyManual(NSMutableString *xml, NSDictionary *raw, BOOL mark);

// document.xml của mẫu (chưa điền)
static NSString *MVHDTemplateXML(void) {
    for (int i = 0; i < kHDPartCount; i++) {
        const MVHDPart *p = &kHDParts[i];
        if (strcmp(p->name, "word/document.xml")) continue;
        NSData *raw = MVHDInflate(p->data, p->clen, p->ulen);
        return [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
    }
    return @"";
}

// Đóng gói .docx: mọi phần của mẫu, document.xml thay bằng nội dung đã soạn
static NSData *MVHDZipDocument(NSString *documentXML) {
    NSMutableData *zip = [NSMutableData data], *central = [NSMutableData data];
    uint16_t dosTime = 0, dosDate = (uint16_t)(((2026 - 1980) << 9) | (1 << 5) | 1);
    for (int i = 0; i < kHDPartCount; i++) {
        const MVHDPart *p = &kHDParts[i];
        NSData *comp = [NSData dataWithBytesNoCopy:(void *)p->data length:p->clen freeWhenDone:NO];
        uint32_t crc = p->crc, ulen = p->ulen;
        if (!strcmp(p->name, "word/document.xml")) {
            NSData *filled = [documentXML dataUsingEncoding:NSUTF8StringEncoding];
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

static NSData *MVHDBuildDocx(NSDictionary<NSString *, NSString *> *values, NSDictionary *rawValues) {
    NSMutableString *xml = [MVHDTemplateXML() mutableCopy];
    MVHDTransform(xml, rawValues, NO);                    // giá nhiều giai đoạn, thêm dòng đồ, nội dung thêm từng điều
    [values enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        [xml replaceOccurrencesOfString:[NSString stringWithFormat:@"{{%@}}", k] withString:v options:0 range:NSMakeRange(0, xml.length)];
    }];
    MVHDApplyManual(xml, rawValues, NO);                  // sửa tay riêng hợp đồng này
    return MVHDZipDocument(xml);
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

// Giá theo giai đoạn: mỗi dòng "từ | đến | giá | kiểu | % | ghi tối đa"
// kiểu: 0 giá cố định · 1 tăng không quá % · 2 tăng / giảm không quá % · 3 hai bên thoả thuận lại
// → [[từ, đến, @giá, @kiểu, %, @ghiTốiĐa, @giáThamChiếu (giá cố định / mức tối đa, 0 = không biết)]]
static NSArray<NSArray *> *MVHDPeriods(NSDictionary *vin) {
    NSMutableArray *out = [NSMutableArray array];
    long long ref = 0;
    for (NSString *line in [vin[@"gia_gd"] ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray *p = [line componentsSeparatedByString:@"|"];
        if (p.count < 3) continue;
        NSString *(^f)(NSUInteger) = ^NSString *(NSUInteger i) { return i < p.count ? [p[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @""; };
        NSString *a = f(0), *b = f(1);
        long long g = MVHDNumber(f(2));
        NSInteger mode = [f(3) integerValue];
        NSString *pct = f(4).length ? f(4) : @"10";
        BOOL showMax = f(5).length ? [f(5) boolValue] : YES;
        if (!a.length && !b.length && !g && !mode) continue;
        long long mine = 0;
        if (mode == 0) mine = g;
        else if ((mode == 1 || mode == 2) && ref > 0) {
            double pv = [[pct stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
            mine = llround(ref * (1 + pv / 100.0) / 1000.0) * 1000;            // mức tối đa
        }
        [out addObject:@[ a, b, @(g), @(mode), pct, @(showMax), @(mine) ]];
        ref = mine;
    }
    return out;
}

static NSDictionary<NSString *, NSString *> *MVHDValues(NSDictionary<NSString *, NSString *> *vin) {
    NSString *dots = @"………………………";
    NSString *(^v)(NSString *) = ^NSString *(NSString *k) {
        NSString *s = [vin[k] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return s.length ? s : nil;
    };
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"ngay_ky", @"a_ten", @"a_ns", @"a_cccd", @"a_noicap", @"a_hktt", @"a_sdt", @"b_sdt", @"b_ten", @"b_ns", @"b_cccd", @"b_noicap",
                          @"b_hktt", @"dia_chi", @"dien_tich", @"muc_dich", @"ngay_giao", @"tu_ngay", @"chu_tk", @"ngan_hang", @"so_tk", @"chi_nhanh"])
        out[k] = v(k) ?: dots;

    NSInteger months = [v(@"so_thang") integerValue];
    out[@"thoi_han"] = months > 0 ? MVHDThoiHan(months) : dots;
    NSDate *from = v(@"tu_ngay") ? [MVHDDF() dateFromString:v(@"tu_ngay")] : nil;
    NSDate *to = (from && months > 0) ? [NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitMonth value:months toDate:from options:0] : nil;
    out[@"den_ngay"] = to ? [MVHDDF() stringFromDate:to] : dots;

    NSArray<NSArray *> *periods = MVHDPeriods(vin);
    if (periods.count) {                                   // giá nhiều giai đoạn: thời gian tính tiền = từ đầu giai đoạn 1 đến hết giai đoạn cuối
        if ([periods.firstObject[0] length]) out[@"tu_ngay"] = periods.firstObject[0];
        if ([periods.lastObject[1] length]) out[@"den_ngay"] = periods.lastObject[1];
        if (months <= 0) {
            NSDate *a = [MVHDDF() dateFromString:periods.firstObject[0]], *b = [MVHDDF() dateFromString:periods.lastObject[1]];
            if (a && b) {
                NSDateComponents *d = [NSCalendar.currentCalendar components:NSCalendarUnitMonth fromDate:a
                                                                     toDate:[b dateByAddingTimeInterval:86400 * 2] options:0];
                if (d.month > 0) out[@"thoi_han"] = MVHDThoiHan(d.month);
            }
        }
    }
    long long gia = MVHDNumber(v(@"gia")), thangCoc = MAX([v(@"thang_coc") integerValue], 0);
    if (periods.count && [periods.firstObject[3] integerValue] == 0 && [periods.firstObject[2] longLongValue] > 0) gia = [periods.firstObject[2] longLongValue];   // cọc tính theo giá giai đoạn đầu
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
        if (!L.length || row >= 40) continue;   // quá 11 dòng: thêm dòng bảng (MVHDTransform)
        NSArray *parts = [L componentsSeparatedByString:@"|"];
        if (parts.count < 2) parts = [L componentsSeparatedByString:@" - "];
        NSString *ten = [parts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *sl = parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"1";
        NSString *tt = parts.count > 2 ? [parts[2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";
        if (!tt.length) tt = @"Sử dụng bình thường";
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


#pragma mark - Biến mẫu: giá nhiều giai đoạn, thêm dòng đồ, thêm nội dung từng điều, xem trước

// Đánh dấu chỗ điền (chỉ dùng khi xem trước): khoánội dung
static NSString *MVHDMark(NSString *key, NSString *text, BOOL mark) {
    return mark ? [NSString stringWithFormat:@"%@%@", key, text ?: @""] : (text ?: @"");
}

// Các đoạn <w:p> (cả trong bảng): vị trí trong xml
static NSArray<NSValue *> *MVHDParagraphs(NSString *xml) {
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"<w:p(?=[ >])[\\s\\S]*?</w:p>" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:xml options:0 range:NSMakeRange(0, xml.length)]) [out addObject:[NSValue valueWithRange:m.range]];
    return out;
}

static NSString *MVHDPlain(NSString *pxml) {
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"<w:t(?: [^>]*)?>([^<]*)</w:t>" options:0 error:nil];
    NSMutableString *s = [NSMutableString string];
    for (NSTextCheckingResult *m in [re matchesInString:pxml options:0 range:NSMakeRange(0, pxml.length)]) [s appendString:[pxml substringWithRange:[m rangeAtIndex:1]]];
    NSArray *bits = [s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return [[bits filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
}

// Đoạn mới cùng định dạng với đoạn mẫu (bỏ đánh số đầu dòng, bỏ chữ đậm)
static NSString *MVHDParaLike(NSString *pxml, NSString *escapedText) {
    NSString *(^grab)(NSString *, NSString *) = ^NSString *(NSString *src, NSString *pat) {
        NSRange r = [src rangeOfString:pat options:NSRegularExpressionSearch];
        return r.location == NSNotFound ? @"" : [src substringWithRange:r];
    };
    NSString *ppr = grab(pxml, @"<w:pPr>[\\s\\S]*?</w:pPr>");
    ppr = [ppr stringByReplacingOccurrencesOfString:@"<w:numPr>[\\s\\S]*?</w:numPr>" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, ppr.length)];
    ppr = [ppr stringByReplacingOccurrencesOfString:@"<w:jc w:val=\"center\"/>" withString:@""];
    NSString *rpr = grab(pxml, @"<w:rPr>[\\s\\S]*?</w:rPr>");
    for (NSString *b in @[ @"<w:b/>", @"<w:bCs/>", @"<w:i/>", @"<w:iCs/>", @"<w:u w:val=\"single\"/>" ]) rpr = [rpr stringByReplacingOccurrencesOfString:b withString:@""];
    return [NSString stringWithFormat:@"<w:p>%@<w:r>%@<w:t xml:space=\"preserve\">%@</w:t></w:r></w:p>", ppr, rpr, escapedText];
}

// Tiêu đề các điều trong mẫu (so khớp đầu đoạn, đã gộp dấu cách)
static NSArray<NSString *> *MVHDArticleHeads(void) {
    return @[ @"Điều I:", @"Điều II:", @"Điều III:", @"Điều IV:", @"Điều V.", @"VI.", @"VII.", @"VIII.", @"Hai bên đã hiểu rõ" ];
}
NSArray<NSString *> *MVHDArticleNames(void) {
    return @[ @"Điều I · Nhà ở & trang thiết bị", @"Điều II · Giao nhà & thời hạn", @"Điều III · Giá thuê & thanh toán",
              @"Điều IV · Quyền & nghĩa vụ bên A", @"Điều V · Quyền & nghĩa vụ bên B", @"Điều VI · Chấm dứt hợp đồng",
              @"Điều VII · Thoả thuận khác", @"Điều VIII · Cam kết" ];
}

// Điều chỉnh giá: 0 không ghi · 1 chỉ tăng · 2 tăng / giảm · 3 tự ghi
NSString *MVHDAdjustClause(NSDictionary *raw) {
    NSInteger mode = [raw[@"dc_mode"] integerValue];
    if (mode == 3) {
        NSString *t = [raw[@"dc_text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return t.length ? ([t hasPrefix:@"-"] ? t : [@"- " stringByAppendingString:t]) : nil;
    }
    if (mode != 1 && mode != 2) return nil;
    NSString *pct = [raw[@"dc_pct"] length] ? raw[@"dc_pct"] : @"10";
    NSString *how = mode == 1 ? @"mức tăng không quá" : @"mức tăng hoặc giảm không quá";
    NSInteger ky = [raw[@"dc_ky"] integerValue];
    if (ky == 2) return [NSString stringWithFormat:@"- Khi gia hạn hợp đồng, giá thuê được hai bên điều chỉnh, %@ %@%% so với giá thuê liền trước.", how, pct];
    return [NSString stringWithFormat:@"- Giá thuê được điều chỉnh %@ một lần, %@ %@%% so với giá thuê của %@ liền trước.",
            ky == 1 ? @"6 tháng" : @"mỗi năm", how, pct, ky == 1 ? @"kỳ 6 tháng" : @"năm"];
}

// Chữ thuần của 1 đoạn đã điền (bỏ dấu đánh dấu xem trước) — làm khoá cho phần "sửa tay"
static NSString *MVHDPlainKey(NSString *pxml) {
    NSString *p = MVHDPlain(pxml);
    p = [p stringByReplacingOccurrencesOfString:@"\uE000[a-z0-9_]+\uE001" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, p.length)];
    return [p stringByReplacingOccurrencesOfString:@"\uE002" withString:@""];
}

// Sửa tay: thay đoạn (khoá = chữ gốc của đoạn) và chèn đoạn mới sau đoạn đó. Chạy sau khi đã điền.
static void MVHDApplyManual(NSMutableString *xml, NSDictionary *raw, BOOL mark) {
    NSDictionary *ov = [raw[@"_ov"] isKindOfClass:NSDictionary.class] ? raw[@"_ov"] : nil;
    NSDictionary *ins = [raw[@"_ins"] isKindOfClass:NSDictionary.class] ? raw[@"_ins"] : nil;
    if (!ov.count && !ins.count) return;
    NSArray<NSValue *> *paras = MVHDParagraphs(xml);
    for (NSInteger i = (NSInteger)paras.count - 1; i >= 0; i--) {
        NSRange r = paras[i].rangeValue;
        NSString *p = [xml substringWithRange:r];
        NSString *key = MVHDPlainKey(p);
        if (!key.length) continue;
        NSMutableString *after = [NSMutableString string];
        for (NSString *t in [ins[key] isKindOfClass:NSArray.class] ? ins[key] : @[])
            if ([t isKindOfClass:NSString.class] && t.length) [after appendString:MVHDParaLike(p, MVHDMark(@"ov", MVHDEsc(t), mark))];
        if (after.length) [xml insertString:after atIndex:NSMaxRange(r)];
        NSString *nv = [ov[key] isKindOfClass:NSString.class] ? ov[key] : nil;
        if (nv) {
            BOOL bold = [p containsString:@"<w:b/>"];
            NSString *np = MVHDParaLike(p, MVHDMark(@"ov", MVHDEsc(nv), mark));
            if (bold) np = [np stringByReplacingOccurrencesOfString:@"<w:r><w:rPr>" withString:@"<w:r><w:rPr><w:b/>"];
            [xml replaceCharactersInRange:r withString:np];
        }
    }
}

static void MVHDTransform(NSMutableString *xml, NSDictionary *raw, BOOL mark) {
    // 0. Số điện thoại bên A / B: đoạn mới ngay sau dòng HKTT của mỗi bên
    for (NSString *side in @[ @"a", @"b" ]) {
        NSString *ph = [NSString stringWithFormat:@"{{%@_hktt}}", side];
        for (NSValue *rv in MVHDParagraphs(xml)) {
            NSString *p = [xml substringWithRange:rv.rangeValue];
            if (![p containsString:ph]) continue;
            NSString *v = [raw[[side stringByAppendingString:@"_sdt"]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSString *line = [@"Số điện thoại: " stringByAppendingString:MVHDMark([side stringByAppendingString:@"_sdt"], MVHDEsc(v.length ? v : @"………………………"), mark)];
            [xml insertString:MVHDParaLike(p, line) atIndex:NSMaxRange(rv.rangeValue)];
            break;
        }
    }
    // 1. Giá nhiều giai đoạn: nhân đoạn "Từ ngày … đến … giá thuê là …" thành mỗi giai đoạn 1 đoạn
    NSArray<NSArray *> *periods = MVHDPeriods(raw);
    if (periods.count) {
        for (NSValue *rv in MVHDParagraphs(xml)) {
            NSString *p = [xml substringWithRange:rv.rangeValue];
            if ([p rangeOfString:@"{{gia}}"].location == NSNotFound) continue;
            NSMutableString *all = [NSMutableString string];
            NSString *dots = @"…………";
            for (NSArray *pd in periods) {
                long long g = [pd[2] longLongValue];
                NSInteger mode = [pd[3] integerValue];
                if (mode != 0) {                                   // tăng / giảm theo % hoặc thoả thuận lại: câu riêng cùng định dạng
                    NSString *from = MVHDMark(@"gia_gd", MVHDEsc([pd[0] length] ? pd[0] : dots), mark);
                    NSString *to = MVHDMark(@"gia_gd", MVHDEsc([pd[1] length] ? pd[1] : dots), mark);
                    NSString *t;
                    if (mode == 3) t = [NSString stringWithFormat:@"Từ ngày %@ đến %@ giá thuê do hai bên thoả thuận lại trước khi bắt đầu giai đoạn này.", from, to];
                    else {
                        long long mx = [pd[6] longLongValue];
                        NSString *cap = ([pd[5] boolValue] && mx > 0) ? [NSString stringWithFormat:@" (tối đa %@ VNĐ/Tháng)", MVHDMark(@"gia_gd", MVHDMoney(mx), mark)] : @"";
                        t = [NSString stringWithFormat:@"Từ ngày %@ đến %@ giá thuê %@ không quá %@ so với giá giai đoạn trước%@.", from, to,
                             mode == 1 ? @"tăng" : @"tăng hoặc giảm", MVHDMark(@"gia_gd", MVHDEsc([pd[4] stringByAppendingString:@"%"]), mark), cap];
                    }
                    [all appendString:MVHDParaLike(p, t)];
                    continue;
                }
                NSString *c = p;
                c = [c stringByReplacingOccurrencesOfString:@"{{tu_ngay}}" withString:MVHDMark(@"gia_gd", MVHDEsc([pd[0] length] ? pd[0] : dots), mark)];
                c = [c stringByReplacingOccurrencesOfString:@"{{den_ngay}}" withString:MVHDMark(@"gia_gd", MVHDEsc([pd[1] length] ? pd[1] : dots), mark)];
                c = [c stringByReplacingOccurrencesOfString:@"{{gia}}" withString:MVHDMark(@"gia_gd", g ? MVHDMoney(g) : dots, mark)];
                c = [c stringByReplacingOccurrencesOfString:@"{{gia_chu}}" withString:MVHDMark(@"gia_gd", g ? MVHDEsc(MVHDWords(g)) : dots, mark)];
                [all appendString:c];
            }
            [xml replaceCharactersInRange:rv.rangeValue withString:all];
            break;
        }
    }
    // 2. Đồ trong nhà quá 11 món: thêm dòng bảng theo dòng 11
    NSUInteger items = 0;
    for (NSString *line in [raw[@"noi_that"] ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
        if ([line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) items++;
    if (items > 11) {
        NSRange k = [xml rangeOfString:@"{{tb11_ten}}"];
        if (k.location != NSNotFound) {
            NSRange a1 = [xml rangeOfString:@"<w:tr " options:NSBackwardsSearch range:NSMakeRange(0, k.location)];
            NSRange a2 = [xml rangeOfString:@"<w:tr>" options:NSBackwardsSearch range:NSMakeRange(0, k.location)];
            NSUInteger start = MAX(a1.location == NSNotFound ? 0 : a1.location, a2.location == NSNotFound ? 0 : a2.location);
            NSRange e = [xml rangeOfString:@"</w:tr>" options:0 range:NSMakeRange(k.location, xml.length - k.location)];
            if (start > 0 && e.location != NSNotFound) {
                NSString *row = [xml substringWithRange:NSMakeRange(start, NSMaxRange(e) - start)];
                NSMutableString *more = [NSMutableString string];
                for (NSUInteger n = 12; n <= MIN(items, (NSUInteger)40); n++) {
                    NSString *r = [row stringByReplacingOccurrencesOfString:@"{{tb11_" withString:[NSString stringWithFormat:@"{{tb%lu_", (unsigned long)n]];
                    r = [r stringByReplacingOccurrencesOfString:@">11<" withString:[NSString stringWithFormat:@">%lu<", (unsigned long)n]];
                    [more appendString:r];
                }
                [xml insertString:more atIndex:NSMaxRange(e)];
            }
        }
    }
    // 3. Nội dung thêm cho từng điều: chèn cuối điều (ngay trước tiêu đề điều sau), cùng định dạng đoạn cuối của điều
    NSArray *heads = MVHDArticleHeads();
    NSArray<NSValue *> *paras = MVHDParagraphs(xml);
    NSMutableArray<NSNumber *> *headIdx = [NSMutableArray array];
    for (NSString *h in heads) {
        NSInteger found = -1;
        for (NSUInteger i = 0; i < paras.count; i++)
            if ([MVHDPlain([xml substringWithRange:paras[i].rangeValue]) hasPrefix:h]) { found = (NSInteger)i; break; }
        [headIdx addObject:@(found)];
    }
    for (NSInteger art = 7; art >= 0; art--) {             // từ cuối lên: vị trí phía trước không đổi
        NSString *add = raw[[NSString stringWithFormat:@"them_%ld", (long)art + 1]];
        NSMutableArray *lines = [NSMutableArray array];
        NSMutableArray *keys = [NSMutableArray array];
        NSString *dc = art == 2 ? MVHDAdjustClause(raw) : nil;    // Điều III: câu điều chỉnh giá đứng trước
        if (dc) { [lines addObject:dc]; [keys addObject:@"dc"]; }
        for (NSString *l in [add ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *t = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (t.length) { [lines addObject:t]; [keys addObject:[NSString stringWithFormat:@"them_%ld", (long)art + 1]]; }
        }
        NSInteger next = [headIdx[art + 1] integerValue];
        if (!lines.count || next <= 0 || [headIdx[art] integerValue] < 0) continue;
        NSInteger head = [headIdx[art] integerValue];
        NSString *model = [xml substringWithRange:paras[MIN(head + 1, next - 1)].rangeValue];   // đoạn thường đầu tiên của điều (đoạn cuối có thể nằm trong bảng)
        NSMutableString *ins = [NSMutableString string];
        for (NSUInteger li = 0; li < lines.count; li++) [ins appendString:MVHDParaLike(model, MVHDMark(keys[li], MVHDEsc(lines[li]), mark))];
        [xml insertString:ins atIndex:paras[next].rangeValue.location];
    }
}

// Mẫu đã điền đủ (giai đoạn giá, đồ, nội dung thêm, sửa tay). mark: đánh dấu chỗ điền cho xem trước
static NSString *MVHDFilledXML(NSDictionary *raw, BOOL mark, BOOL manual) {
    NSMutableString *xml = [MVHDTemplateXML() mutableCopy];
    MVHDTransform(xml, raw, mark);
    [MVHDValues(raw) enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        NSString *key = [k hasPrefix:@"tb"] ? @"noi_that" : k;
        [xml replaceOccurrencesOfString:[NSString stringWithFormat:@"{{%@}}", k] withString:(mark && v.length ? MVHDMark(key, v, YES) : v)
                                options:0 range:NSMakeRange(0, xml.length)];
    }];
    if (manual) MVHDApplyManual(xml, raw, mark);
    return xml;
}

static NSString *MVHDUnescape(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    s = [s stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    s = [s stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    s = [s stringByReplacingOccurrencesOfString:@"&apos;" withString:@"'"];
    return [s stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
}

// Các khối thân văn bản: { "p": xml đoạn } hoặc { "tbl": xml bảng }
static NSArray<NSDictionary *> *MVHDBodyBlocks(NSString *xml) {
    NSRange b0 = [xml rangeOfString:@"<w:body>"], b1 = [xml rangeOfString:@"</w:body>"];
    NSString *body = (b0.location != NSNotFound && b1.location != NSNotFound) ? [xml substringWithRange:NSMakeRange(NSMaxRange(b0), b1.location - NSMaxRange(b0))] : xml;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"<w:tbl>[\\s\\S]*?</w:tbl>|<w:p(?=[ >])[\\s\\S]*?</w:p>" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:body options:0 range:NSMakeRange(0, body.length)]) {
        NSString *blk = [body substringWithRange:m.range];
        [out addObject:[blk hasPrefix:@"<w:tbl>"] ? @{ @"tbl": blk } : @{ @"p": blk }];
    }
    return out;
}

// Xem trước: chữ có định dạng (không dùng trình xem web: trang trắng trong 1 số app). Chỗ điền xanh dương, nội dung thêm xanh lá, sửa tay vàng
NSAttributedString *MVHDPreviewText(NSDictionary *raw) {
    NSString *xml = MVHDFilledXML(raw, YES, YES);
    UIFont *f = [UIFont fontWithName:@"TimesNewRomanPSMT" size:14] ?: [UIFont systemFontOfSize:14];
    UIFont *fb = [UIFont fontWithName:@"TimesNewRomanPS-BoldMT" size:14] ?: [UIFont boldSystemFontOfSize:14];
    NSRegularExpression *runRe = [NSRegularExpression regularExpressionWithPattern:@"<w:r(?=[ >])[\\s\\S]*?</w:r>" options:0 error:nil];
    NSRegularExpression *bitRe = [NSRegularExpression regularExpressionWithPattern:@"<w:t(?: [^>]*)?>([^<]*)</w:t>|<w:br/>|<w:tab/>" options:0 error:nil];
    NSMutableAttributedString *doc = [NSMutableAttributedString new];
    NSAttributedString *(^para)(NSString *, BOOL) = ^NSAttributedString *(NSString *p, BOOL cell) {
        NSMutableAttributedString *a = [NSMutableAttributedString new];
        for (NSTextCheckingResult *rm in [runRe matchesInString:p options:0 range:NSMakeRange(0, p.length)]) {
            NSString *r = [p substringWithRange:rm.range];
            NSMutableString *t = [NSMutableString string];
            for (NSTextCheckingResult *bm in [bitRe matchesInString:r options:0 range:NSMakeRange(0, r.length)]) {
                NSString *whole = [r substringWithRange:bm.range];
                if ([whole hasPrefix:@"<w:br"]) [t appendString:@" "];
                else if ([whole hasPrefix:@"<w:tab"]) [t appendString:@"  "];
                else [t appendString:MVHDUnescape([r substringWithRange:[bm rangeAtIndex:1]])];
            }
            if (t.length) [a appendAttributedString:[[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: [r containsString:@"<w:b/>"] ? fb : f }]];
        }
        if (!cell) {
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.alignment = [p containsString:@"<w:jc w:val=\"center\"/>"] ? NSTextAlignmentCenter : NSTextAlignmentNatural;
            ps.paragraphSpacing = 3;
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{ NSFontAttributeName: f }]];
            [a addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, a.length)];
        }
        return a;
    };
    for (NSDictionary *blk in MVHDBodyBlocks(xml)) {
        if (blk[@"p"]) { [doc appendAttributedString:para(blk[@"p"], NO)]; continue; }
        for (NSString *tr in [blk[@"tbl"] componentsSeparatedByString:@"<w:tr"]) {   // bảng: mỗi hàng 1 dòng, ô cách nhau │
            if (![tr containsString:@"<w:tc"]) continue;
            NSMutableAttributedString *line = [NSMutableAttributedString new];
            NSArray *tcs = [tr componentsSeparatedByString:@"<w:tc>"];
            for (NSUInteger i = 1; i < tcs.count; i++) {
                NSMutableAttributedString *cell = [NSMutableAttributedString new];
                for (NSValue *pv in MVHDParagraphs(tcs[i])) [cell appendAttributedString:para([tcs[i] substringWithRange:pv.rangeValue], YES)];
                if (!cell.length) continue;
                if (line.length) [line appendAttributedString:[[NSAttributedString alloc] initWithString:@"  │  " attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: UIColor.grayColor }]];
                [line appendAttributedString:cell];
            }
            if (!line.length) continue;
            [line appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{ NSFontAttributeName: f }]];
            [doc appendAttributedString:line];
        }
    }
    [doc addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.07 alpha:1] range:NSMakeRange(0, doc.length)];
    // chỗ đánh dấu → tô màu + chạm để sửa (từ cuối lên để vị trí không lệch)
    NSRegularExpression *mk = [NSRegularExpression regularExpressionWithPattern:@"([a-z0-9_]+)([\\s\\S]*?)" options:0 error:nil];
    NSArray *ms = [mk matchesInString:doc.string options:0 range:NSMakeRange(0, doc.length)];
    for (NSTextCheckingResult *m in ms.reverseObjectEnumerator) {
        NSString *key = [doc.string substringWithRange:[m rangeAtIndex:1]];
        NSRange body = [m rangeAtIndex:2];
        BOOL added = [key hasPrefix:@"them_"] || [key isEqualToString:@"dc"], manual = [key isEqualToString:@"ov"];
        UIColor *bg = manual ? [UIColor colorWithRed:1 green:0.93 blue:0.70 alpha:1] : added ? [UIColor colorWithRed:0.89 green:0.97 blue:0.91 alpha:1] : [UIColor colorWithRed:0.86 green:0.92 blue:1 alpha:1];
        UIColor *fg = manual ? [UIColor colorWithRed:0.45 green:0.28 blue:0 alpha:1] : added ? [UIColor colorWithRed:0.08 green:0.33 blue:0.18 alpha:1] : [UIColor colorWithRed:0.04 green:0.24 blue:0.57 alpha:1];
        [doc addAttributes:@{ NSBackgroundColorAttributeName: bg, NSForegroundColorAttributeName: fg,
                              NSLinkAttributeName: [NSURL URLWithString:[@"mvhd://k/" stringByAppendingString:key]] } range:body];
        [doc deleteCharactersInRange:NSMakeRange(NSMaxRange(body), 1)];                       // 
        [doc deleteCharactersInRange:NSMakeRange(m.range.location, body.location - m.range.location)];   // khoá
    }
    for (NSString *x in @[ @"", @"", @"" ]) [doc.mutableString replaceOccurrencesOfString:x withString:@"" options:0 range:NSMakeRange(0, doc.length)];
    return doc;
}

// Sửa tay: các đoạn chính (không tính ô bảng) của hợp đồng đã điền, chưa áp sửa tay → [{ key: khoá, text: chữ, bold }]
NSArray<NSDictionary *> *MVHDManualParagraphs(NSDictionary *raw) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *blk in MVHDBodyBlocks(MVHDFilledXML(raw, NO, NO))) {
        if (!blk[@"p"]) continue;
        NSString *k = MVHDPlainKey(blk[@"p"]);
        if (k.length) [out addObject:@{ @"key": k, @"text": MVHDUnescape(k), @"bold": @([blk[@"p"] containsString:@"<w:b/>"]) }];
    }
    return out;
}

#pragma mark - Hợp đồng do Claude soạn (toàn văn): định dạng chữ → Word / xem trước

// Quy ước chữ: mỗi dòng 1 đoạn · **đậm** · dòng bắt đầu "^^" căn giữa · \t chia cột (dòng chữ ký)
static NSArray<NSArray *> *MVHDLineRuns(NSString *line, BOOL *center) {
    NSString *l = line;
    *center = [l hasPrefix:@"^^"];
    if (*center) l = [[l substringFromIndex:2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray *runs = [NSMutableArray array];                  // [chữ, @đậm]
    NSArray *bits = [l componentsSeparatedByString:@"**"];
    for (NSUInteger i = 0; i < bits.count; i++) if ([bits[i] length]) [runs addObject:@[ bits[i], @(i % 2 == 1) ]];
    return runs;
}

static NSString *MVHDXMLText(NSString *t) {
    NSString *x = [[[t stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]
                   stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    return [x stringByReplacingOccurrencesOfString:@"\t" withString:@"</w:t><w:tab/><w:t xml:space=\"preserve\">"];
}

static NSString *MVHDDocXMLFromText(NSString *text) {
    NSString *tpl = MVHDTemplateXML();
    NSRange b0 = [tpl rangeOfString:@"<w:body>"], b1 = [tpl rangeOfString:@"</w:body>"];
    NSString *head = b0.location != NSNotFound ? [tpl substringToIndex:NSMaxRange(b0)] : @"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>";
    NSString *tail = b1.location != NSNotFound ? [tpl substringFromIndex:b1.location] : @"</w:body></w:document>";
    NSString *sect = @"";
    NSRange sr = [tpl rangeOfString:@"<w:sectPr[\\s\\S]*?</w:sectPr>" options:NSRegularExpressionSearch | NSBackwardsSearch];
    if (sr.location != NSNotFound) sect = [tpl substringWithRange:sr];
    NSMutableString *body = [NSMutableString string];
    NSString *font = @"<w:rFonts w:ascii=\"Times New Roman\" w:hAnsi=\"Times New Roman\" w:cs=\"Times New Roman\"/>";
    for (NSString *raw in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" "]];
        BOOL center = NO;
        NSArray *runs = MVHDLineRuns(line, &center);
        BOOL tabs = [line containsString:@"\t"];
        NSString *ppr = [NSString stringWithFormat:@"<w:pPr>%@<w:spacing w:after=\"60\" w:line=\"288\" w:lineRule=\"auto\"/><w:jc w:val=\"%@\"/></w:pPr>",
                         tabs ? @"<w:tabs><w:tab w:val=\"center\" w:pos=\"2268\"/><w:tab w:val=\"center\" w:pos=\"7088\"/></w:tabs>" : @"",
                         center ? @"center" : (tabs ? @"left" : @"both")];
        [body appendFormat:@"<w:p>%@", ppr];
        for (NSArray *r in runs)
            [body appendFormat:@"<w:r><w:rPr>%@%@<w:sz w:val=\"26\"/><w:szCs w:val=\"26\"/></w:rPr><w:t xml:space=\"preserve\">%@</w:t></w:r>",
                               font, [r[1] boolValue] ? @"<w:b/><w:bCs/>" : @"", MVHDXMLText(r[0])];
        [body appendString:@"</w:p>"];
    }
    [body appendString:sect];
    return [NSString stringWithFormat:@"%@%@%@", head, body, tail];
}

NSAttributedString *MVHDTextAttr(NSString *text) {
    UIFont *f = [UIFont fontWithName:@"TimesNewRomanPSMT" size:14] ?: [UIFont systemFontOfSize:14];
    UIFont *fb = [UIFont fontWithName:@"TimesNewRomanPS-BoldMT" size:14] ?: [UIFont boldSystemFontOfSize:14];
    NSMutableAttributedString *doc = [NSMutableAttributedString new];
    for (NSString *line in [text ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        BOOL center = NO;
        NSMutableAttributedString *a = [NSMutableAttributedString new];
        for (NSArray *r in MVHDLineRuns(line, &center))
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:[r[0] stringByReplacingOccurrencesOfString:@"\t" withString:@"        "]
                                                                      attributes:@{ NSFontAttributeName: [r[1] boolValue] ? fb : f }]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{ NSFontAttributeName: f }]];
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.alignment = center ? NSTextAlignmentCenter : NSTextAlignmentJustified;
        ps.paragraphSpacing = 3;
        [a addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, a.length)];
        [doc appendAttributedString:a];
    }
    [doc addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.07 alpha:1] range:NSMakeRange(0, doc.length)];
    NSRegularExpression *dots = [NSRegularExpression regularExpressionWithPattern:@"[….]{4,}" options:0 error:nil];   // chỗ còn trống: tô vàng
    for (NSTextCheckingResult *m in [dots matchesInString:doc.string options:0 range:NSMakeRange(0, doc.length)])
        [doc addAttribute:NSBackgroundColorAttributeName value:[UIColor colorWithRed:1 green:0.9 blue:0.55 alpha:1] range:m.range];
    return doc;
}

#pragma mark - Mẫu của tôi: đọc file Word / PDF / ảnh, lưu mẫu

// Đọc 1 phần trong file zip (.docx)
static NSData *MVHDUnzip(NSData *zip, NSString *want) {
    const uint8_t *b = zip.bytes; NSUInteger n = zip.length;
    if (n < 22) return nil;
    uint16_t (^u16)(NSUInteger) = ^uint16_t(NSUInteger o) { return o + 2 <= n ? (uint16_t)(b[o] | b[o + 1] << 8) : 0; };
    uint32_t (^u32)(NSUInteger) = ^uint32_t(NSUInteger o) { return o + 4 <= n ? (uint32_t)(b[o] | b[o + 1] << 8 | b[o + 2] << 16 | (uint32_t)b[o + 3] << 24) : 0; };
    NSInteger eocd = -1;
    for (NSInteger o = (NSInteger)n - 22; o >= 0 && o >= (NSInteger)n - 66000; o--) if (u32(o) == 0x06054b50) { eocd = o; break; }
    if (eocd < 0) return nil;
    NSUInteger cd = u32(eocd + 16), count = u16(eocd + 10);
    for (NSUInteger i = 0, o = cd; i < count && o + 46 <= n; i++) {
        if (u32(o) != 0x02014b50) break;
        uint16_t method = u16(o + 10), nl = u16(o + 28), xl = u16(o + 30), cl = u16(o + 32);
        uint32_t csize = u32(o + 20), usize = u32(o + 24), local = u32(o + 42);
        NSString *name = [[NSString alloc] initWithBytes:b + o + 46 length:MIN(nl, n - o - 46) encoding:NSUTF8StringEncoding];
        if ([name isEqualToString:want] && local + 30 <= n) {
            NSUInteger data = local + 30 + u16(local + 26) + u16(local + 28);
            if (data + csize > n) return nil;
            if (method == 0) return [zip subdataWithRange:NSMakeRange(data, csize)];
            if (method == 8) return MVHDInflate(b + data, csize, usize);
            return nil;
        }
        o += 46 + nl + xl + cl;
    }
    return nil;
}

// Chữ của 1 file Word: mỗi đoạn 1 dòng, đoạn in đậm cả đoạn bọc **, căn giữa thêm ^^, bảng: ô cách " | "
static NSString *MVHDDocxText(NSData *docx) {
    NSData *x = MVHDUnzip(docx, @"word/document.xml");
    NSString *xml = x ? [[NSString alloc] initWithData:x encoding:NSUTF8StringEncoding] : nil;
    if (!xml.length) return nil;
    NSMutableArray *lines = [NSMutableArray array];
    NSString *(^para)(NSString *) = ^NSString *(NSString *p) {
        NSString *t = MVHDUnescape(MVHDPlain([p stringByReplacingOccurrencesOfString:@"<w:tab/>" withString:@"<w:t> </w:t>"]));
        if (!t.length) return @"";
        NSArray *runs = [p componentsSeparatedByString:@"<w:r>"];
        BOOL allBold = runs.count > 1;
        for (NSUInteger i = 1; i < runs.count; i++) if ([runs[i] containsString:@"<w:t"] && ![runs[i] containsString:@"<w:b/>"]) { allBold = NO; break; }
        if (allBold) t = [NSString stringWithFormat:@"**%@**", t];
        if ([p containsString:@"<w:jc w:val=\"center\"/>"]) t = [@"^^" stringByAppendingString:t];
        return t;
    };
    for (NSDictionary *blk in MVHDBodyBlocks(xml)) {
        if (blk[@"p"]) { [lines addObject:para(blk[@"p"])]; continue; }
        for (NSString *tr in [blk[@"tbl"] componentsSeparatedByString:@"<w:tr"]) {
            if (![tr containsString:@"<w:tc"]) continue;
            NSMutableArray *cells = [NSMutableArray array];
            NSArray *tcs = [[tr stringByReplacingOccurrencesOfString:@"<w:tc " withString:@"<w:tc>"] componentsSeparatedByString:@"<w:tc>"];
            for (NSString *tc in [tcs subarrayWithRange:NSMakeRange(1, tcs.count - 1)]) {
                NSMutableArray *ps = [NSMutableArray array];
                for (NSValue *pv in MVHDParagraphs(tc)) { NSString *t = MVHDUnescape(MVHDPlain([tc substringWithRange:pv.rangeValue])); if (t.length) [ps addObject:t]; }
                if (ps.count) [cells addObject:[ps componentsJoinedByString:@" "]];
            }
            if (cells.count) [lines addObject:[cells componentsJoinedByString:@" | "]];
        }
    }
    NSMutableString *out = [NSMutableString string];       // gộp dòng trống liền nhau
    BOOL lastEmpty = NO;
    for (NSString *l in lines) { if (!l.length && lastEmpty) continue; lastEmpty = !l.length; [out appendFormat:@"%@\n", l]; }
    return [out stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
}

static NSString *const kHDTplDir = @"/var/mobile/Library/CopyHTPN/HopDongMau";
static BOOL MVHDTplWritable(void) {
    return [[NSFileManager defaultManager] createDirectoryAtPath:kHDTplDir withIntermediateDirectories:YES attributes:nil error:nil]
        && [[NSFileManager defaultManager] isWritableFileAtPath:kHDTplDir];
}
// Mẫu mặc định: hợp đồng sẵn của CopyHTPN, chỗ điền để ………
static NSDictionary *MVHDTplDefault(void) {
    static NSDictionary *d;
    if (!d) {
        NSString *xml = MVHDFilledXML(@{}, NO, NO);
        NSMutableArray *ls = [NSMutableArray array];
        for (NSDictionary *blk in MVHDBodyBlocks(xml)) if (blk[@"p"]) {
            NSString *t = MVHDUnescape(MVHDPlain(blk[@"p"]));
            if (blk[@"p"] && [blk[@"p"] containsString:@"<w:b/>"] && t.length < 90) t = [NSString stringWithFormat:@"**%@**", t];
            if ([blk[@"p"] containsString:@"<w:jc w:val=\"center\"/>"] && t.length) t = [@"^^" stringByAppendingString:t];
            [ls addObject:t];
        } else [ls addObject:@"(bảng trang bị: STT | Tên đồ | Số lượng | Tình trạng)"];
        d = @{ @"id": @"default", @"name": @"Mẫu mặc định CopyHTPN", @"text": [ls componentsJoinedByString:@"\n"], @"fields": @[], @"src": @"default" };
    }
    return d;
}
static NSArray<NSDictionary *> *MVHDTplList(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:kHDTplDir error:nil]) {
        if (![f.pathExtension isEqualToString:@"json"]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[kHDTplDir stringByAppendingPathComponent:f]];
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class] && [j[@"text"] length]) [out addObject:j];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"date"] ?: @0 compare:a[@"date"] ?: @0]; }];
    [out insertObject:MVHDTplDefault() atIndex:0];
    return out;
}
static BOOL MVHDTplSave(NSDictionary *t) {
    if (!MVHDTplWritable()) return NO;
    NSData *d = [NSJSONSerialization dataWithJSONObject:t options:0 error:nil];
    return [d writeToFile:[kHDTplDir stringByAppendingPathComponent:[t[@"id"] stringByAppendingPathExtension:@"json"]] atomically:YES];
}
static void MVHDTplDelete(NSString *tid) {
    [[NSFileManager defaultManager] removeItemAtPath:[kHDTplDir stringByAppendingPathComponent:[tid stringByAppendingPathExtension:@"json"]] error:nil];
}
static NSString *MVHDTplActiveID(void) { return [NSUserDefaults.standardUserDefaults stringForKey:@"MVHDTplActive"] ?: @"default"; }
static void MVHDTplSetActive(NSString *tid) { [NSUserDefaults.standardUserDefaults setObject:tid forKey:@"MVHDTplActive"]; }
static NSDictionary *MVHDTplGet(NSString *tid) {
    for (NSDictionary *t in MVHDTplList()) if ([t[@"id"] isEqual:tid]) return t;
    return MVHDTplDefault();
}

// Claude, câu trả lời dài (soạn cả hợp đồng): nhiều token, chờ lâu hơn
static void MVHDClaudeLong(NSString *system, id content, void (^done)(NSString *out, NSString *err)) {
    NSString *key = MVHDPref(@"fbmAIKey");
    if (key.length < 10) { done(nil, @"Chưa có API key (Cài đặt → CopyHTPN → FBMagic · Claude AI)."); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 300;
    [r setValue:key forHTTPHeaderField:@"x-api-key"];
    [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"model": @"claude-sonnet-5-5", @"max_tokens": @16000, @"system": system,          // soạn cả hợp đồng: luôn dùng Sonnet
        @"messages": @[ @{ @"role": @"user", @"content": content } ] } options:0 error:nil];
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.defaultSessionConfiguration;
    cfg.timeoutIntervalForRequest = 300; cfg.timeoutIntervalForResource = 400;
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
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

static NSString *MVHDTag(NSString *s, NSString *tag) {
    NSRange a = [s rangeOfString:[NSString stringWithFormat:@"<%@>", tag]], b = [s rangeOfString:[NSString stringWithFormat:@"</%@>", tag] options:NSBackwardsSearch];
    if (a.location == NSNotFound) return nil;
    NSUInteger st = NSMaxRange(a), en = b.location != NSNotFound && b.location > st ? b.location : s.length;   // thiếu thẻ đóng (bị cắt): lấy đến hết
    return [[s substringWithRange:NSMakeRange(st, en - st)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// So sánh 2 bản theo dòng: [[@"-" / @"+", dòng]]
static NSArray<NSArray *> *MVHDDiff(NSString *a, NSString *b) {
    NSArray *x = [a componentsSeparatedByString:@"\n"], *y = [b componentsSeparatedByString:@"\n"];
    NSUInteger n = x.count, m = y.count;
    if (n * m > 400000) return @[];
    NSMutableData *buf = [NSMutableData dataWithLength:(n + 1) * (m + 1) * sizeof(uint16_t)];
    uint16_t *L = buf.mutableBytes;
    for (NSInteger i = (NSInteger)n - 1; i >= 0; i--) for (NSInteger j = (NSInteger)m - 1; j >= 0; j--)
        L[i * (m + 1) + j] = [x[i] isEqualToString:y[j]] ? L[(i + 1) * (m + 1) + j + 1] + 1 : MAX(L[(i + 1) * (m + 1) + j], L[i * (m + 1) + j + 1]);
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger i = 0, j = 0;
    while (i < n || j < m) {
        if (i < n && j < m && [x[i] isEqualToString:y[j]]) { i++; j++; }
        else if (j < m && (i == n || L[i * (m + 1) + j + 1] >= L[(i + 1) * (m + 1) + j])) { if ([y[j] length]) [out addObject:@[ @"+", y[j] ]]; j++; }
        else { if ([x[i] length]) [out addObject:@[ @"-", x[i] ]]; i++; }
    }
    return out;
}

// Lưu bên A + tài khoản cho lần sau, ghi file .docx, trả về đường dẫn
// Tên file (không đuôi): tên tự đặt (_fname) hoặc "Hop dong thue nha - <khách> - <ngày>"
static NSString *MVHDCleanName(NSString *s) {
    NSArray *bits = [(s ?: @"") componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n"]];
    NSString *r = [[bits componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([r.lowercaseString hasSuffix:@".docx"]) r = [r substringToIndex:r.length - 5];
    return r.length > 120 ? [r substringToIndex:120] : r;
}
static NSString *MVHDFileBase(NSDictionary *v) {
    NSString *own = MVHDCleanName(v[@"_fname"]);
    if (own.length) return own;
    NSString *b = MVHDCleanName(v[@"b_ten"]);
    return [NSString stringWithFormat:@"Hop dong thue nha - %@ - %@", b.length ? b : @"khach",
            [[MVHDDF() stringFromDate:[NSDate date]] stringByReplacingOccurrencesOfString:@"/" withString:@"-"]];
}

static NSString *MVHDMakeFile(NSDictionary<NSString *, NSString *> *v) {
    NSMutableDictionary *keep = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"a_ten", @"a_ns", @"a_cccd", @"a_noicap", @"a_hktt", @"a_sdt", @"pay", @"chu_tk", @"ngan_hang", @"so_tk", @"chi_nhanh", @"muc_dich"])
        if ([v[k] length]) keep[k] = v[k];
    [NSUserDefaults.standardUserDefaults setObject:keep forKey:@"MVHDLastA"];
    BOOL claude = [v[@"_kind"] isEqual:@"claude"];
    NSData *docx = claude ? MVHDZipDocument(MVHDDocXMLFromText(v[@"text"] ?: @"")) : MVHDBuildDocx(MVHDValues(v), v);
    NSString *name = [MVHDFileBase(v) stringByAppendingString:@".docx"];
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
            NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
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

// Lưu hợp đồng vào danh sách "đã soạn" (cùng _id = cập nhật bản cũ, đưa lên đầu)
static void MVHDLogAdd(NSDictionary *v) {
    NSMutableDictionary *plain = [NSMutableDictionary dictionary];
    [v enumerateKeysAndObjectsUsingBlock:^(id k, id o, BOOL *stop) {
        if ([o isKindOfClass:NSString.class] || [o isKindOfClass:NSDictionary.class] || [o isKindOfClass:NSArray.class]) plain[k] = o;
    }];
    NSString *eid = [v[@"_id"] length] ? v[@"_id"] : NSUUID.UUID.UUIDString;
    plain[@"_id"] = eid;
    NSDate *created = [NSDate date];
    for (NSDictionary *e in [MVHDLog() copy]) if ([e[@"id"] isEqual:eid]) {
        if ([e[@"created"] isKindOfClass:NSDate.class]) created = e[@"created"];
        else if ([e[@"date"] isKindOfClass:NSDate.class]) created = e[@"date"];
        [MVHDLog() removeObject:e];
    }
    [MVHDLog() insertObject:@{ @"id": eid, @"date": [NSDate date], @"created": created, @"title": MVHDTitle(plain), @"v": plain } atIndex:0];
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

// Mở bằng Zalo / app khác: danh sách app nhận file của iOS (bảng Chia sẻ trong app Hợp Đồng có thể thiếu Zalo)
static UIDocumentInteractionController *gHDOpenIn;
+ (void)openIn:(NSString *)path from:(UIViewController *)vc {
    gHDOpenIn = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]];
    gHDOpenIn.UTI = @"org.openxmlformats.wordprocessingml.document";
    gHDOpenIn.name = path.lastPathComponent;
    CGRect r = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMaxY(vc.view.bounds) - 60, 1, 1);
    if (![gHDOpenIn presentOpenInMenuFromRect:r inView:vc.view animated:YES]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không có app nhận file Word" message:@"Dùng \"Lưu vào Tệp\" rồi gửi file từ Zalo." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
    }
}

+ (void)saveToFiles:(NSString *)path from:(UIViewController *)vc {
    UIDocumentPickerViewController *d = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[[NSURL fileURLWithPath:path]] asCopy:YES];
    [vc presentViewController:d animated:YES completion:nil];
}

// Bảng việc với 1 file hợp đồng (vừa tạo hoặc mở lại từ lịch sử)
+ (void)actionsFor:(NSString *)path title:(NSString *)title from:(UIViewController *)vc extra:(NSArray<UIAlertAction *> *)extra {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:path.lastPathComponent preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"👁 Xem" style:UIAlertActionStyleDefault handler:^(id _) { [self preview:path from:vc]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📤 Chia sẻ (bảng chia sẻ iOS)" style:UIAlertActionStyleDefault handler:^(id _) { [self share:path from:vc]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📲 Gửi Zalo / mở bằng app khác" style:UIAlertActionStyleDefault handler:^(id _) { [self openIn:path from:vc]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"💾 Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(id _) { [self saveToFiles:path from:vc]; }]];
    for (UIAlertAction *x in extra) [a addAction:x];
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = vc.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMidY(vc.view.bounds), 1, 1);
    [vc presentViewController:a animated:YES completion:nil];
}
@end

// Đổi tên file của 1 hợp đồng (lưu vào hợp đồng đó, lần sau tạo lại vẫn giữ tên)
static void MVHDRename(NSDictionary *v, UIViewController *vc, void (^done)(NSDictionary *nv)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"🏷 Đổi tên file" message:@"Để trống = tên tự động" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.text = MVHDFileBase(v); t.clearButtonMode = UITextFieldViewModeAlways;
        t.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableDictionary *m = [v mutableCopy];
        NSString *n = MVHDCleanName(wa.textFields.firstObject.text);
        if (n.length) m[@"_fname"] = n; else [m removeObjectForKey:@"_fname"];
        MVHDLogAdd(m);
        if (done) done(m);
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}

// Tạo file + ghi lịch sử + mở bảng Xem / Chia sẻ / Lưu
static void MVHDFinish(NSDictionary *v0, UIViewController *vc) {
    NSMutableDictionary *v = [v0 mutableCopy];
    if (![v[@"_id"] length]) v[@"_id"] = NSUUID.UUID.UUIDString;   // để đổi tên đúng hợp đồng này
    NSString *path = MVHDMakeFile(v);
    if (!path) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không lưu được file" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
        return;
    }
    MVHDLogAdd(v);
    // giữ 1 bản file Word lâu dài (app Hợp Đồng ghi được; trong app khác thì vẫn tạo lại được từ danh sách đã soạn)
    NSString *keep = @"/var/mobile/Library/CopyHTPN/HopDong";
    if ([[NSFileManager defaultManager] createDirectoryAtPath:keep withIntermediateDirectories:YES attributes:nil error:nil]) {
        NSString *dest = [keep stringByAppendingPathComponent:path.lastPathComponent];
        [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
        [[NSFileManager defaultManager] copyItemAtPath:path toPath:dest error:nil];
    }
    __weak UIViewController *wvc = vc;
    UIAlertAction *ren = [UIAlertAction actionWithTitle:@"🏷 Đổi tên file" style:UIAlertActionStyleDefault handler:^(id _) {
        UIViewController *c = wvc; if (!c) return;
        MVHDRename(v, c, ^(NSDictionary *nv) { MVHDFinish(nv, c); });
    }];
    [MVHDFile actionsFor:path title:@"✅ Đã tạo và lưu hợp đồng" from:vc extra:@[ren]];
}

@interface MVHDRecent : UICollectionViewController
@property (nonatomic, copy) void (^onPick)(NSArray<UIImage *> *images);
@end

#pragma mark - Soạn nội dung thêm cho 1 điều (mỗi dòng 1 ý)

@interface MVHDLinesEditor : UIViewController
@property (nonatomic, copy) NSString *text, *hint;
@property (nonatomic) BOOL noAI;                               // sửa toàn văn / 1 đoạn: không có nút ✨ AI viết
@property (nonatomic, copy) void (^onDone)(NSString *text);
@end

@implementation MVHDLinesEditor { UITextView *_t; UIAlertController *_busy; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UILabel *h = [UILabel new];
    h.text = self.hint ?: @"Mỗi dòng là 1 ý, sẽ nằm cuối điều này trong hợp đồng.";
    h.numberOfLines = 0; h.font = [UIFont systemFontOfSize:13]; h.textColor = UIColor.secondaryLabelColor;
    _t = [UITextView new];
    _t.font = [UIFont systemFontOfSize:17];
    _t.text = self.text;
    _t.layer.cornerRadius = 10;
    _t.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    for (UIView *v in @[ h, _t ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [h.topAnchor constraintEqualToAnchor:g.topAnchor constant:10],
        [h.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20], [h.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
        [_t.topAnchor constraintEqualToAnchor:h.bottomAnchor constant:8],
        [_t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14], [_t.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
    ]];
    if (@available(iOS 15.0, *)) [_t.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-10].active = YES;
    else [_t.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10].active = YES;
    NSMutableArray *items = [NSMutableArray arrayWithObject:[[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStyleDone target:self action:@selector(_ok)]];
    if (MVHDAIOn() && !self.noAI) [items addObject:[[UIBarButtonItem alloc] initWithTitle:@"✨ AI viết" style:UIBarButtonItemStylePlain target:self action:@selector(_ai)]];
    self.navigationItem.rightBarButtonItems = items;
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; if (!_t.text.length) [_t becomeFirstResponder]; }
- (void)_ok { if (self.onDone) self.onDone(_t.text ?: @""); [self.navigationController popViewControllerAnimated:YES]; }
- (void)_ai {
    NSString *raw = [_t.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!raw.length) return;
    NSString *sys = [NSString stringWithFormat:@"Bạn viết lại các ý người dùng gõ thành câu điều khoản hợp đồng thuê nhà tiếng Việt, để chèn vào \"%@\".\n"
        @"- Mỗi ý một dòng, bắt đầu bằng \"- \", văn phong hợp đồng, ngắn gọn, rõ bên A / bên B.\n"
        @"- Giữ đúng ý và mọi con số; KHÔNG thêm nghĩa vụ, khoản phạt hay quyền lợi nào người dùng không nêu.\n"
        @"- Chỉ trả về các dòng, không tiêu đề, không giải thích, không markdown.", self.title];
    _busy = [UIAlertController alertControllerWithTitle:@"Claude đang viết…" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:_busy animated:YES completion:nil];
    MVHDClaude(sys, raw, ^(NSString *out, NSString *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_busy dismissViewControllerAnimated:YES completion:^{
                if (out.length) self->_t.text = [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                else {
                    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không viết được" message:err preferredStyle:UIAlertControllerStyleAlert];
                    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                    [self presentViewController:a animated:YES completion:nil];
                }
            }];
        });
    });
}
@end

#pragma mark - Xem trước hợp đồng (chạm chỗ đã điền để sửa)

@interface MVHDPreviewVC : UIViewController <UITextViewDelegate>
@property (nonatomic, copy) NSDictionary *values;
@property (nonatomic, copy) void (^onEdit)(NSString *key);    // nil: chỉ xem (lịch sử)
@end

@implementation MVHDPreviewVC { UITextView *_web; UIAlertController *_busy; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Xem trước";
    self.view.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
    _web = [UITextView new];                               // trang giấy trắng, chữ có định dạng
    _web.delegate = self;
    _web.editable = NO;
    _web.selectable = YES;
    _web.backgroundColor = UIColor.whiteColor;
    _web.layer.cornerRadius = 6;
    _web.textContainerInset = UIEdgeInsetsMake(18, 14, 24, 14);
    _web.linkTextAttributes = @{};                         // giữ màu riêng từng loại chỗ điền
    _web.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    _web.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_web];
    UILabel *legend = [UILabel new];
    NSMutableAttributedString *lg = [NSMutableAttributedString new];
    [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@" Chỗ đã điền " attributes:@{ NSBackgroundColorAttributeName: [UIColor colorWithRed:0.86 green:0.92 blue:1 alpha:1], NSForegroundColorAttributeName: [UIColor colorWithRed:0.04 green:0.24 blue:0.57 alpha:1] }]];
    [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
    [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@" Nội dung thêm " attributes:@{ NSBackgroundColorAttributeName: [UIColor colorWithRed:0.89 green:0.97 blue:0.91 alpha:1], NSForegroundColorAttributeName: [UIColor colorWithRed:0.08 green:0.33 blue:0.18 alpha:1] }]];
    if (self.onEdit) [lg appendAttributedString:[[NSAttributedString alloc] initWithString:@"  chạm để sửa" attributes:@{ NSForegroundColorAttributeName: UIColor.lightGrayColor }]];
    [lg addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold] range:NSMakeRange(0, lg.length)];
    legend.attributedText = lg;
    UIStackView *bar = [UIStackView new];
    bar.spacing = 8; bar.distribution = UIStackViewDistributionFillProportionally;
    void (^btn)(NSString *, UIColor *, SEL) = ^(NSString *t, UIColor *c, SEL s) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.backgroundColor = c; b.layer.cornerRadius = 10;
        [b.heightAnchor constraintEqualToConstant:46].active = YES;
        [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
        [bar addArrangedSubview:b];
    };
    if (self.onEdit) btn(@"‹ Sửa", [UIColor colorWithWhite:0.25 alpha:1], @selector(_back));
    if (MVHDAIOn()) btn(@"✨ AI soát", [UIColor colorWithRed:0.55 green:0.33 blue:0.85 alpha:1], @selector(_check));
    btn(@"Tạo Word", UIColor.systemBlueColor, @selector(_make));
    for (UIView *v in @[ legend, bar ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [legend.topAnchor constraintEqualToAnchor:g.topAnchor constant:6], [legend.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14],
        [_web.topAnchor constraintEqualToAnchor:legend.bottomAnchor constant:4],
        [_web.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10], [_web.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-10],
        [_web.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-8],
        [bar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14], [bar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
        [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-6],
    ]];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _web.attributedText = [self.values[@"_kind"] isEqual:@"claude"] ? MVHDTextAttr(self.values[@"text"]) : MVHDPreviewText(self.values);
}
- (BOOL)textView:(UITextView *)t shouldInteractWithURL:(NSURL *)u inRange:(NSRange)r interaction:(UITextItemInteraction)i {
    if (![u.scheme isEqualToString:@"mvhd"]) return NO;
    if (self.onEdit) { NSString *k = u.lastPathComponent; [self.navigationController popViewControllerAnimated:YES]; self.onEdit(k); }
    return NO;
}
- (void)_back { [self.navigationController popViewControllerAnimated:YES]; }
- (void)_make {
    if (![self.values[@"b_ten"] length] && ![self.values[@"_kind"] isEqual:@"claude"]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thiếu tên bên thuê" message:@"Điền tên bên B trước khi tạo file." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    MVHDFinish(self.values, self);
}
// AI soát: ngày, tiền, giai đoạn giá, thông tin còn thiếu
- (void)_check {
    NSMutableString *t = [NSMutableString string];
    NSArray *skip = @[ @"pay" ];
    for (NSString *k in [self.values.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if (![skip containsObject:k] && [self.values[k] isKindOfClass:NSString.class] && [self.values[k] length]) [t appendFormat:@"%@: %@\n", k, self.values[k]];
    NSString *sys = @"Bạn soát thông tin một hợp đồng thuê nhà ở Việt Nam trước khi in (dạng khoá: giá trị; gia_gd mỗi dòng: từ ngày | đến ngày | giá; noi_that: tên | số lượng | tình trạng; them_N: nội dung thêm vào điều N).\n"
        @"Liệt kê NGẮN GỌN tối đa 8 vấn đề cần sửa: thiếu thông tin quan trọng, số CCCD không đủ 12 số, ngày sai định dạng hoặc không khớp nhau, giai đoạn giá chồng / hở ngày, tiền cọc bất thường, câu thêm mâu thuẫn với điều khoản.\n"
        @"Mỗi vấn đề 1 dòng bắt đầu bằng \"• \". Nếu không thấy gì đáng lo, trả đúng: Không thấy lỗi. Không giải thích thêm, không markdown.";
    _busy = [UIAlertController alertControllerWithTitle:@"Claude đang soát…" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:_busy animated:YES completion:nil];
    MVHDClaude(sys, t, ^(NSString *out, NSString *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_busy dismissViewControllerAnimated:YES completion:^{
                UIAlertController *a = [UIAlertController alertControllerWithTitle:out ? @"✨ Kết quả soát" : @"Không soát được" message:out ?: err preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:a animated:YES completion:nil];
            }];
        });
    });
}
@end

#pragma mark - Sửa 1 giai đoạn giá (bảng riêng)

@interface MVHDPeriodEditor : UITableViewController <UITextFieldDelegate>
@property (nonatomic, copy) NSArray<NSString *> *fields;     // từ, đến, giá, kiểu, %, ghi tối đa
@property (nonatomic, copy) NSString *contractEnd;          // ngày hết hợp đồng (nút "Đến hết HĐ")
@property (nonatomic) long long prevRef;                     // giá giai đoạn trước (tính mức tối đa)
@property (nonatomic, copy) void (^onSave)(NSArray<NSString *> *fields);
@end

@implementation MVHDPeriodEditor { NSMutableArray<NSString *> *_f; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    _f = [self.fields mutableCopy] ?: [NSMutableArray array];
    while (_f.count < 6) [_f addObject:@""];
    if (!_f[3].length) _f[3] = @"0";
    if (!_f[4].length) _f[4] = @"10";
    if (!_f[5].length) _f[5] = @"1";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}
- (NSInteger)_mode { return [_f[3] integerValue]; }
- (void)_cancel { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_save {
    [self.view endEditing:YES];
    if ([self _mode] == 0 && MVHDNumber(_f[2]) > 0) _f[2] = MVHDMoney(MVHDNumber(_f[2]));
    if (self.onSave) self.onSave([_f copy]);
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (NSString *)_preview {
    NSString *a = _f[0].length ? _f[0] : @"…", *b = _f[1].length ? _f[1] : @"…";
    NSInteger m = [self _mode];
    if (m == 0) { long long g = MVHDNumber(_f[2]); return [NSString stringWithFormat:@"Từ ngày %@ đến %@ giá thuê là: %@ VNĐ/Tháng (%@/Tháng)", a, b, g ? MVHDMoney(g) : @"…", g ? MVHDWords(g) : @"…"]; }
    if (m == 3) return [NSString stringWithFormat:@"Từ ngày %@ đến %@ giá thuê do hai bên thoả thuận lại trước khi bắt đầu giai đoạn này.", a, b];
    double pv = [[_f[4] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    long long mx = self.prevRef > 0 ? llround(self.prevRef * (1 + pv / 100.0) / 1000.0) * 1000 : 0;
    NSString *cap = ([_f[5] boolValue] && mx > 0) ? [NSString stringWithFormat:@" (tối đa %@ VNĐ/Tháng)", MVHDMoney(mx)] : @"";
    return [NSString stringWithFormat:@"Từ ngày %@ đến %@ giá thuê %@ không quá %@%% so với giá giai đoạn trước%@.", a, b, m == 1 ? @"tăng" : @"tăng hoặc giảm", _f[4], cap];
}
- (NSArray<NSString *> *)_priceRows {
    NSInteger m = [self _mode];
    if (m == 0) return @[ @"mode", @"price" ];
    if (m == 3) return @[ @"mode" ];
    return @[ @"mode", @"pct", @"max" ];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return @[ @"Thời gian", @"Giá giai đoạn này", @"Sẽ ghi trong hợp đồng" ][s]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1 && [self _mode] == 0) return @"Gõ 10tr, 10.5tr hoặc 10.000.000.";
    if (s == 1 && ([self _mode] == 1 || [self _mode] == 2)) return self.prevRef > 0 ? [NSString stringWithFormat:@"Giá giai đoạn trước: %@ đ/tháng.", MVHDMoney(self.prevRef)] : @"Giai đoạn trước chưa có giá cụ thể nên không tính được số tiền tối đa.";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : s == 1 ? [self _priceRows].count : 1; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 2 ? UITableViewAutomaticDimension : 50; }
- (UITextField *)_field:(UITableViewCell *)c tag:(NSInteger)tag text:(NSString *)t ph:(NSString *)ph kb:(UIKeyboardType)kb {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 170, 40)];
    f.text = t; f.placeholder = ph; f.tag = tag; f.keyboardType = kb;
    f.textAlignment = NSTextAlignmentRight;
    f.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.delegate = self;
    [f addTarget:self action:@selector(_changed:) forControlEvents:UIControlEventEditingChanged];
    c.accessoryView = f;
    return f;
}
- (void)_changed:(UITextField *)f { _f[f.tag] = f.text ?: @""; [self _refreshPreview]; }
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)_refreshPreview {
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:2]];
    c.textLabel.text = [self _preview];
    [self.tableView beginUpdates]; [self.tableView endUpdates];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        if (ip.row < 2) {
            c.textLabel.text = ip.row ? @"Đến ngày" : @"Từ ngày";
            [self _field:c tag:ip.row text:_f[ip.row] ph:@"dd/mm/yyyy" kb:UIKeyboardTypeNumbersAndPunctuation];
            return c;
        }
        UIStackView *st = [UIStackView new];
        st.spacing = 6;
        NSArray *t = @[ @"+6 tháng", @"+1 năm", @"+2 năm", @"Đến hết HĐ" ];
        for (NSUInteger i = 0; i < t.count; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:t[i] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            b.backgroundColor = UIColor.tertiarySystemFillColor;
            b.layer.cornerRadius = 13;
            b.contentEdgeInsets = UIEdgeInsetsMake(4, 10, 4, 10);
            b.tag = i;
            [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
            [st addArrangedSubview:b];
        }
        st.frame = CGRectMake(14, 10, 340, 30);
        [c.contentView addSubview:st];
        return c;
    }
    if (ip.section == 2) {
        c.textLabel.text = [self _preview];
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = [UIFont fontWithName:@"TimesNewRomanPSMT" size:15] ?: [UIFont systemFontOfSize:15];
        c.textLabel.textColor = [UIColor colorWithRed:0.08 green:0.33 blue:0.18 alpha:1];
        c.backgroundColor = [UIColor colorWithRed:0.89 green:0.97 blue:0.91 alpha:1];
        return c;
    }
    NSString *k = [self _priceRows][ip.row];
    if ([k isEqualToString:@"mode"]) {
        UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:@[ @"Cố định", @"Tăng ≤ %", @"Tăng/giảm", @"Thoả thuận" ]];
        s.selectedSegmentIndex = [self _mode];
        s.frame = CGRectMake(12, 8, c.contentView.bounds.size.width - 24, 34);
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [s addTarget:self action:@selector(_modeChanged:) forControlEvents:UIControlEventValueChanged];
        [c.contentView addSubview:s];
    } else if ([k isEqualToString:@"price"]) {
        c.textLabel.text = @"Giá / tháng";
        [self _field:c tag:2 text:_f[2] ph:@"10tr" kb:UIKeyboardTypeNumbersAndPunctuation];
    } else if ([k isEqualToString:@"pct"]) {
        c.textLabel.text = @"Không quá (%)";
        [self _field:c tag:4 text:_f[4] ph:@"10" kb:UIKeyboardTypeNumbersAndPunctuation];
    } else {
        c.textLabel.text = @"Ghi số tiền tối đa";
        UISwitch *sw = [UISwitch new];
        sw.on = [_f[5] boolValue];
        [sw addTarget:self action:@selector(_maxChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    }
    return c;
}
- (void)_modeChanged:(UISegmentedControl *)s {
    _f[3] = [@(s.selectedSegmentIndex) stringValue];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)_maxChanged:(UISwitch *)s { _f[5] = s.on ? @"1" : @"0"; [self _refreshPreview]; }
- (void)_chip:(UIButton *)b {
    [self.view endEditing:YES];
    NSDate *from = [MVHDDF() dateFromString:_f[0]];
    if (b.tag == 3) { if (self.contractEnd.length) _f[1] = self.contractEnd; }
    else if (from) {
        NSDateComponents *d = [NSDateComponents new];
        if (b.tag == 0) d.month = 6; else d.year = b.tag == 1 ? 1 : 2;
        NSDate *to = [[NSCalendar.currentCalendar dateByAddingComponents:d toDate:from options:0] dateByAddingTimeInterval:-86400];
        _f[1] = [MVHDDF() stringFromDate:to];
    }
    [self.tableView reloadData];
}
@end

#pragma mark - Biểu mẫu

typedef NS_ENUM(NSInteger, MVHDKind) { MVHDText, MVHDMulti, MVHDNum, MVHDMoneyK, MVHDDate, MVHDPay };

#pragma mark - Thêm / sửa 1 món đồ (số lượng + tình trạng chọn sẵn, vẫn gõ tay được)

static NSArray<NSString *> *MVHDFurnUnits(void) { return @[ @"chiếc", @"bộ", @"cái" ]; }
static NSArray<NSString *> *MVHDFurnStates(void) { return @[ @"Mới 100%", @"Sử dụng tốt", @"Sử dụng được", @"Hỏng" ]; }

@interface MVHDFurnEditor : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, UITextFieldDelegate>
@property (nonatomic, copy) NSArray *item;                         // [tên, số lượng, tình trạng] (nil = món mới)
@property (nonatomic, copy) void (^onSave)(NSArray *item, BOOL more);
@end

@implementation MVHDFurnEditor { UITextField *_name, *_qty, *_state; UIPickerView *_pk; NSMutableArray<UIButton *> *_chips; }
- (UITextField *)_tf:(NSString *)ph {
    UITextField *t = [UITextField new];
    t.placeholder = ph; t.borderStyle = UITextBorderStyleRoundedRect; t.font = [UIFont systemFontOfSize:17];
    t.clearButtonMode = UITextFieldViewModeWhileEditing; t.delegate = self; t.returnKeyType = UIReturnKeyDone;
    [t.heightAnchor constraintEqualToConstant:44].active = YES;
    return t;
}
- (UILabel *)_lbl:(NSString *)s {
    UILabel *l = [UILabel new]; l.text = s; l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; l.textColor = UIColor.secondaryLabelColor;
    return l;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.item ? @"Sửa đồ" : @"Thêm đồ";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    UIScrollView *sc = [UIScrollView new];
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.alwaysBounceVertical = YES;
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 8;
    _name = [self _tf:@"Tên đồ (vd Điều hoà Daikin)"];
    _name.text = self.item.count > 0 ? self.item[0] : @"";
    _name.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    [st addArrangedSubview:[self _lbl:@"TÊN ĐỒ"]];
    [st addArrangedSubview:_name];
    [st setCustomSpacing:18 afterView:_name];

    [st addArrangedSubview:[self _lbl:@"SỐ LƯỢNG (chọn 01–20 + đơn vị, hoặc gõ tay)"]];
    _pk = [UIPickerView new];
    _pk.dataSource = self; _pk.delegate = self;
    _pk.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _pk.layer.cornerRadius = 10; _pk.clipsToBounds = YES;
    [_pk.heightAnchor constraintEqualToConstant:140].active = YES;
    [st addArrangedSubview:_pk];
    _qty = [self _tf:@"Số lượng (vd 01 chiếc)"];
    [_qty addTarget:self action:@selector(_qtyTyped) forControlEvents:UIControlEventEditingChanged];
    [st addArrangedSubview:_qty];
    [st setCustomSpacing:18 afterView:_qty];

    [st addArrangedSubview:[self _lbl:@"TÌNH TRẠNG (chọn sẵn hoặc gõ tay)"]];
    _chips = [NSMutableArray array];
    UIStackView *r1 = [UIStackView new], *r2 = [UIStackView new];
    for (UIStackView *r in @[ r1, r2 ]) { r.spacing = 8; r.distribution = UIStackViewDistributionFillEqually; [st addArrangedSubview:r]; }
    NSArray *states = MVHDFurnStates();
    for (NSUInteger i = 0; i < states.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:states[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        b.layer.cornerRadius = 10; b.tag = i;
        [b.heightAnchor constraintEqualToConstant:40].active = YES;
        [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
        [_chips addObject:b];
        [(i < 2 ? r1 : r2) addArrangedSubview:b];
    }
    _state = [self _tf:@"Hoặc tự điền tình trạng…"];
    _state.text = self.item.count > 2 ? self.item[2] : @"";
    [_state addTarget:self action:@selector(_paintChips) forControlEvents:UIControlEventEditingChanged];
    [st addArrangedSubview:_state];
    UILabel *hint = [self _lbl:@"Để trống = \"Sử dụng bình thường\"."];
    hint.font = [UIFont systemFontOfSize:12];
    [st addArrangedSubview:hint];
    [st setCustomSpacing:22 afterView:hint];

    if (!self.item) {
        UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
        [more setTitle:@"＋ Lưu và thêm món khác" forState:UIControlStateNormal];
        more.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        more.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; more.layer.cornerRadius = 10;
        [more.heightAnchor constraintEqualToConstant:46].active = YES;
        [more addTarget:self action:@selector(_saveMore) forControlEvents:UIControlEventTouchUpInside];
        [st addArrangedSubview:more];
    }
    for (UIView *v in @[ sc, st ]) v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:sc]; [sc addSubview:st];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutYAxisAnchor *bot = self.view.bottomAnchor;
    if (@available(iOS 15.0, *)) bot = self.view.keyboardLayoutGuide.topAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:bot],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:16], [st.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-20],
        [st.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16], [st.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16] ]];
    // số lượng cũ: "2", "02 bộ"… → đặt bánh xe cho khớp
    NSString *q = self.item.count > 1 && [self.item[1] length] ? self.item[1] : @"01 chiếc";
    _qty.text = q;
    NSInteger n = [q integerValue];
    NSUInteger u = 0;
    for (NSUInteger i = 0; i < MVHDFurnUnits().count; i++) if ([q.lowercaseString hasSuffix:MVHDFurnUnits()[i]]) u = i;
    if (n >= 1 && n <= 20) [_pk selectRow:n - 1 inComponent:0 animated:NO];
    [_pk selectRow:u inComponent:1 animated:NO];
    if ([q rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound && n >= 1 && n <= 20) [self _fromPicker];  // "2" → "02 chiếc"
    [self _paintChips];
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; if (!self.item) [_name becomeFirstResponder]; }
- (BOOL)textFieldShouldReturn:(UITextField *)t { [t resignFirstResponder]; return YES; }
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)p { return 2; }
- (NSInteger)pickerView:(UIPickerView *)p numberOfRowsInComponent:(NSInteger)c { return c == 0 ? 20 : (NSInteger)MVHDFurnUnits().count; }
- (NSString *)pickerView:(UIPickerView *)p titleForRow:(NSInteger)r forComponent:(NSInteger)c {
    return c == 0 ? [NSString stringWithFormat:@"%02ld", (long)r + 1] : MVHDFurnUnits()[r];
}
- (void)pickerView:(UIPickerView *)p didSelectRow:(NSInteger)r inComponent:(NSInteger)c { [self _fromPicker]; }
- (void)_fromPicker {
    _qty.text = [NSString stringWithFormat:@"%02ld %@", (long)[_pk selectedRowInComponent:0] + 1, MVHDFurnUnits()[[_pk selectedRowInComponent:1]]];
}
- (void)_qtyTyped {
    NSInteger n = [_qty.text integerValue];
    if (n >= 1 && n <= 20) [_pk selectRow:n - 1 inComponent:0 animated:YES];
}
- (void)_chip:(UIButton *)b {
    _state.text = MVHDFurnStates()[b.tag];
    [self _paintChips];
    UISelectionFeedbackGenerator *h = [UISelectionFeedbackGenerator new]; [h selectionChanged];
}
- (void)_paintChips {
    for (UIButton *b in _chips) {
        BOOL on = [_state.text isEqualToString:MVHDFurnStates()[b.tag]];
        UIColor *c = b.tag == 3 ? UIColor.systemRedColor : b.tag == 0 ? UIColor.systemGreenColor : UIColor.systemBlueColor;
        b.backgroundColor = on ? c : UIColor.secondarySystemGroupedBackgroundColor;
        [b setTitleColor:on ? UIColor.whiteColor : c forState:UIControlStateNormal];
    }
}
- (NSArray *)_value {
    NSString *(^clean)(NSString *) = ^(NSString *s) {
        return [[s ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@"/"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    };
    return @[ clean(_name.text), clean(_qty.text), clean(_state.text) ];
}
- (void)_save { [self _finish:NO]; }
- (void)_saveMore { [self _finish:YES]; }
- (void)_finish:(BOOL)more {
    NSArray *v = [self _value];
    if (![v[0] length]) { [_name becomeFirstResponder]; return; }
    if (self.onSave) self.onSave(v, more);
    if (more) {                                        // giữ màn này, xoá tên để gõ món tiếp
        _name.text = @""; _state.text = @""; [_pk selectRow:0 inComponent:0 animated:YES]; [_pk selectRow:0 inComponent:1 animated:YES];
        [self _fromPicker]; [self _paintChips]; [_name becomeFirstResponder];
        return;
    }
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface MVHDForm : UITableViewController <UITextFieldDelegate, UITextViewDelegate, PHPickerViewControllerDelegate,
                                            UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) MVItem *item;
@property (nonatomic, copy) NSDictionary *preset;      // giá trị Claude đã điền (từ màn nhanh)
- (void)_preview;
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
    self.navigationItem.rightBarButtonItems = @[ [[UIBarButtonItem alloc] initWithTitle:@"Xem ›" style:UIBarButtonItemStyleDone target:self action:@selector(_preview)],
                                                 [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStylePlain target:self action:@selector(_saveOnly)] ];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;

    [self _buildSections];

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
    if (![_v[@"_id"] length]) _v[@"_id"] = NSUUID.UUID.UUIDString;   // tạo Word nhiều lần = cập nhật 1 hợp đồng trong danh sách
    [self _buildSections];                                 // theo dữ liệu đã điền (giai đoạn giá…)
}

- (void)_close { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_buildSections {
    BOOL ai = MVHDAIOn();
    NSMutableArray *s = [NSMutableArray array];
    [s addObject:@{ @"title": @"Điều I · Căn nhà", @"rows": @[
        MVHDRow(@"dia_chi", @"Địa chỉ", MVHDText, @"13 Ngô Gia Khảm, Yết Kiêu, Hà Đông"),
        MVHDRow(@"dien_tich", @"Diện tích", MVHDText, @"35m x 4.5 tầng"),
        MVHDRow(@"muc_dich", @"Mục đích", MVHDText, @"Ở gia đình") ] }];
    [s addObject:@{ @"title": @"Đồ trong nhà", @"list": @"noi_that",
                    @"footer": @"Chạm 1 món để sửa · vuốt trái để xoá. Tình trạng để trống = \"Sử dụng bình thường\"." }];
    NSMutableDictionary *a = [@{ @"title": @"Bên A · cho thuê", @"rows": @[
        MVHDRow(@"a_ten", @"Họ tên", MVHDText, @"PHÙNG BÁ TRUNG"),
        MVHDRow(@"a_ns", @"Sinh năm", MVHDText, @"01/10/1982"),
        MVHDRow(@"a_cccd", @"Số CCCD", MVHDNum, nil),
        MVHDRow(@"a_noicap", @"Nơi cấp", MVHDText, @"Cục cảnh sát"),
        MVHDRow(@"a_hktt", @"HKTT", MVHDText, nil),
        MVHDRow(@"a_sdt", @"Điện thoại", MVHDNum, @"09xx xxx xxx") ] } mutableCopy];
    NSMutableDictionary *b = [@{ @"title": @"Bên B · thuê", @"rows": @[
        MVHDRow(@"b_ten", @"Họ tên", MVHDText, nil),
        MVHDRow(@"b_ns", @"Sinh năm", MVHDText, nil),
        MVHDRow(@"b_cccd", @"Số CCCD", MVHDNum, nil),
        MVHDRow(@"b_noicap", @"Nơi cấp", MVHDText, @"Cục cảnh sát"),
        MVHDRow(@"b_hktt", @"HKTT", MVHDText, nil),
        MVHDRow(@"b_sdt", @"Điện thoại", MVHDNum, @"09xx xxx xxx") ] } mutableCopy];
    if (ai) { a[@"cccd"] = @"a"; b[@"cccd"] = @"b"; }
    [s addObjectsFromArray:@[ a, b ]];
    [s addObject:@{ @"title": @"Điều II · Thời hạn", @"footer": @"Ngày dạng dd/mm/yyyy. \"Đến ngày\" tự tính từ ngày tính tiền + số tháng.", @"rows": @[
        MVHDRow(@"ngay_ky", @"Ngày ký", MVHDDate, nil),
        MVHDRow(@"ngay_giao", @"Ngày giao nhà", MVHDDate, nil),
        MVHDRow(@"tu_ngay", @"Tính tiền từ", MVHDDate, nil),
        MVHDRow(@"so_thang", @"Số tháng thuê", MVHDNum, @"12") ] }];
    [s addObject:@{ @"title": @"Điều III · Tiền", @"footer": @"Gõ 10tr, 9.5tr hoặc 10.000.000 đều được. Cọc và bồi thường để trống = tự tính. Có giá theo giai đoạn (bên dưới) thì dùng giá đó.", @"rows": @[
        MVHDRow(@"gia", @"Giá / tháng", MVHDMoneyK, @"10tr"),
        MVHDRow(@"thang_dong", @"Đóng mấy tháng/lần", MVHDNum, @"3"),
        MVHDRow(@"thang_coc", @"Cọc mấy tháng", MVHDNum, @"1"),
        MVHDRow(@"coc", @"Tiền cọc", MVHDMoneyK, @"tự tính"),
        MVHDRow(@"boi_thuong", @"Bồi thường (bên A huỷ)", MVHDMoneyK, @"= tiền cọc"),
        MVHDRow(@"han_tt", @"Hạn đóng trước (ngày)", MVHDNum, @"10") ] }];
    [s addObject:@{ @"title": @"Giá thuê theo giai đoạn", @"list": @"gia_gd",
                    @"footer": @"Mỗi giai đoạn chọn: giá cố định (10tr), tăng / giảm không quá % so với giai đoạn trước, hoặc hai bên thoả thuận lại. \"⚡ Chia theo năm\": tự tạo mỗi năm 1 dòng. Để trống = 1 mức giá ở trên." }];
    if (![self _lines:@"gia_gd"].count) [s addObject:@{ @"title": @"Điều chỉnh giá (ghi vào Điều III)", @"adjust": @YES,
                    @"footer": @"\"Chỉ tăng\" / \"Tăng / giảm\": giá thay đổi không quá bao nhiêu %. \"Tự ghi\": gõ câu riêng." }];
    NSMutableDictionary *pay = [@{ @"title": @"Thanh toán", @"rows": @[
        MVHDRow(@"pay", @"Hình thức", MVHDPay, nil),
        MVHDRow(@"chu_tk", @"Chủ tài khoản", MVHDText, nil),
        MVHDRow(@"ngan_hang", @"Ngân hàng", MVHDText, nil),
        MVHDRow(@"so_tk", @"Số tài khoản", MVHDNum, nil),
        MVHDRow(@"chi_nhanh", @"Chi nhánh", MVHDText, nil) ] } mutableCopy];
    if (ai) { pay[@"bank"] = @YES; pay[@"footer"] = @"Ảnh chụp app ngân hàng, thẻ, hoặc mã QR chuyển khoản → Claude điền 4 ô. Tài khoản bên A tự nhớ cho lần sau."; }
    [s addObject:pay];
    NSMutableDictionary *tt = [@{ @"title": @"Điều VII · Thoả thuận khác", @"rows": @[ MVHDRow(@"thoa_thuan", @"", MVHDMulti, @"Không có thì để trống") ] } mutableCopy];
    tt[@"footer"] = ai ? @"Gõ bằng lời thường (vd: cho nuôi 1 mèo, không hút thuốc trong nhà). Bấm ✨ để Claude viết thành điều khoản." : @"Mỗi ý 1 dòng.";
    if (ai) tt[@"ai"] = @YES;
    [s addObject:tt];
    [s addObject:@{ @"title": @"Thêm nội dung vào từng điều", @"extra": @YES,
                    @"footer": @"Dòng thêm nằm cuối điều đó trong hợp đồng (chữ xanh lá khi xem trước)." }];
    [s addObject:@{ @"title": @"AI", @"aiswitch": @YES,
                    @"footer": MVHDHasAI() ? @"Bật: đọc CCCD bằng ảnh, Claude điền hợp đồng từ tin nhắn, ✨ viết điều khoản, ✨ soát trước khi tạo. Tắt: điền tay hoàn toàn."
                                           : @"Chưa có API key Claude (Cài đặt › CopyHTPN › FBMagic · Claude AI) nên AI chưa dùng được." }];
    _sections = s;
}

#pragma mark Danh sách: đồ trong nhà / giá theo giai đoạn

- (NSMutableArray<NSArray<NSString *> *> *)_lines:(NSString *)key {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *l in [_v[key] ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (![l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) continue;
        NSArray *p = [l componentsSeparatedByString:@"|"];
        if (p.count < 2 && [key isEqualToString:@"noi_that"]) p = [l componentsSeparatedByString:@" - "];
        NSMutableArray *f = [NSMutableArray array];
        NSUInteger n = [key isEqualToString:@"gia_gd"] ? 6 : 3;
        for (NSUInteger i = 0; i < n; i++) [f addObject:i < p.count ? [p[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @""];
        [out addObject:f];
    }
    return out;
}
- (void)_setLines:(NSArray<NSArray<NSString *> *> *)lines key:(NSString *)key {
    NSMutableArray *ls = [NSMutableArray array];
    for (NSArray *f in lines) [ls addObject:[f componentsJoinedByString:@" | "]];
    _v[key] = [ls componentsJoinedByString:@"\n"];
    if ([key isEqualToString:@"gia_gd"]) [self _buildSections];   // có giai đoạn thì ẩn mục "Điều chỉnh giá" chung
}
- (NSInteger)_listActions:(NSString *)key { return [key isEqualToString:@"gia_gd"] ? 2 : 1; }

// Sửa / thêm 1 dòng: 3 ô
- (NSString *)_contractEnd {
    NSDate *s = [MVHDDF() dateFromString:_v[@"tu_ngay"] ?: @""];
    NSInteger m = [_v[@"so_thang"] integerValue];
    if (!s || m <= 0) return nil;
    return [MVHDDF() stringFromDate:[[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitMonth value:m toDate:s options:0] dateByAddingTimeInterval:-86400]];
}

- (void)_editPeriod:(NSInteger)idx {
    NSMutableArray *lines = [self _lines:@"gia_gd"];
    NSArray *cur = idx >= 0 && idx < (NSInteger)lines.count ? lines[idx] : nil;
    if (!cur) {                                            // giai đoạn mới: nối tiếp giai đoạn trước, mặc định 1 năm
        NSString *from = lines.count ? nil : _v[@"tu_ngay"];
        NSDate *prevEnd = lines.count ? [MVHDDF() dateFromString:lines.lastObject[1]] : nil;
        if (prevEnd) from = [MVHDDF() stringFromDate:[prevEnd dateByAddingTimeInterval:86400]];
        NSDate *f = from ? [MVHDDF() dateFromString:from] : nil;
        NSDate *to = f ? [[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitYear value:1 toDate:f options:0] dateByAddingTimeInterval:-86400] : nil;
        cur = @[ from ?: @"", to ? [MVHDDF() stringFromDate:to] : @"", lines.count ? @"" : (_v[@"gia"] ?: @""), lines.count ? @"1" : @"0", @"5", @"1" ];
    }
    // giá tham chiếu = giá / mức tối đa của giai đoạn liền trước
    NSInteger at = idx >= 0 ? idx : (NSInteger)lines.count;
    long long prev = 0;
    NSArray *all = MVHDPeriods(_v);
    if (at > 0 && at - 1 < (NSInteger)all.count) prev = [all[at - 1][6] longLongValue];
    else if (at == 0) prev = 0;
    MVHDPeriodEditor *e = [MVHDPeriodEditor new];
    e.title = [NSString stringWithFormat:@"Giai đoạn %ld", (long)at + 1];
    e.fields = cur;
    e.prevRef = prev;
    e.contractEnd = [self _contractEnd];
    __weak typeof(self) ws = self;
    e.onSave = ^(NSArray<NSString *> *f) {
        __strong typeof(ws) s = ws; if (!s) return;
        NSMutableArray *ls = [s _lines:@"gia_gd"];
        if (idx >= 0 && idx < (NSInteger)ls.count) ls[idx] = f; else [ls addObject:f];
        [s _setLines:ls key:@"gia_gd"];
        [s _buildSections];
        [s.tableView reloadData];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:e];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)_editLine:(NSInteger)idx key:(NSString *)key {
    if ([key isEqualToString:@"gia_gd"]) { [self _editPeriod:idx]; return; }
    BOOL furn = [key isEqualToString:@"noi_that"];
    NSMutableArray *lines = [self _lines:key];
    if (furn) {                                            // màn riêng: chọn số lượng / tình trạng sẵn
        MVHDFurnEditor *fe = [MVHDFurnEditor new];
        fe.item = idx >= 0 && idx < (NSInteger)lines.count ? lines[idx] : nil;
        __weak typeof(self) ws = self;
        NSInteger at = fe.item ? idx : -1;
        fe.onSave = ^(NSArray *item, BOOL more) {
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableArray *ls = [s _lines:key];
            if (at >= 0 && at < (NSInteger)ls.count) ls[at] = item; else [ls addObject:item];
            [s _setLines:ls key:key];
            [s.tableView reloadData];
        };
        [self.navigationController pushViewController:fe animated:YES];
        return;
    }
    NSArray *cur = idx >= 0 && idx < (NSInteger)lines.count ? lines[idx] : nil;
    if (!cur && !furn) {                                   // giai đoạn mới: nối tiếp giai đoạn trước
        NSString *from = lines.count ? nil : _v[@"tu_ngay"];
        NSDate *prevEnd = lines.count ? [MVHDDF() dateFromString:lines.lastObject[1]] : nil;
        if (prevEnd) from = [MVHDDF() stringFromDate:[prevEnd dateByAddingTimeInterval:86400]];
        NSDate *f = from ? [MVHDDF() dateFromString:from] : nil;
        NSDate *to = f ? [[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitYear value:1 toDate:f options:0] dateByAddingTimeInterval:-86400] : nil;
        cur = @[ from ?: @"", to ? [MVHDDF() stringFromDate:to] : @"", lines.count ? lines.lastObject[2] : (_v[@"gia"] ?: @"") ];
    }
    NSString *title = furn ? (cur ? @"Sửa đồ" : @"Thêm đồ") : (idx >= 0 ? [NSString stringWithFormat:@"Giai đoạn %ld", (long)idx + 1] : @"Thêm giai đoạn");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    NSArray *ph = furn ? @[ @"Tên đồ (vd Điều hoà Daikin)", @"Số lượng", @"Tình trạng (vd Tốt, mới)" ] : @[ @"Từ ngày dd/mm/yyyy", @"Đến ngày dd/mm/yyyy", @"Giá / tháng (vd 10tr)" ];
    for (NSUInteger i = 0; i < 3; i++) [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.placeholder = ph[i];
        t.text = cur ? cur[i] : (furn && i == 1 ? @"1" : @"");
        t.clearButtonMode = UITextFieldViewModeWhileEditing;
        if (furn && i == 1) t.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        if (!furn && i < 2) t.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableArray *f = [NSMutableArray array];
        for (UITextField *t in wa.textFields) [f addObject:[[t.text ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@"/"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        if (![f[0] length] && ![f[2] length]) return;
        if (!furn && MVHDNumber(f[2]) > 0) f[2] = MVHDMoney(MVHDNumber(f[2]));
        NSMutableArray *ls = [self _lines:key];
        if (idx >= 0 && idx < (NSInteger)ls.count) ls[idx] = f; else [ls addObject:f];
        [self _setLines:ls key:key];
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// ⚡ Chia theo năm: mỗi năm 1 giai đoạn, giá tăng theo %
- (void)_splitYears {
    [self.view endEditing:YES];
    NSDate *start = [MVHDDF() dateFromString:_v[@"tu_ngay"] ?: @""];
    NSInteger months = [_v[@"so_thang"] integerValue];
    long long base = MVHDNumber(_v[@"gia"]);
    if (!start || months <= 0 || base <= 0) { [self _say:@"Thiếu thông tin" msg:@"Điền \"Tính tiền từ\", \"Số tháng thuê\" và \"Giá / tháng\" (giá năm đầu) trước."]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"⚡ Chia theo năm"
        message:[NSString stringWithFormat:@"%ld tháng từ %@, năm đầu %@ đ/tháng. Mỗi năm sau tăng bao nhiêu %%?", (long)months, _v[@"tu_ngay"], MVHDMoney(base)]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = @"vd 5 (để trống = giữ giá)"; t.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Tạo" style:UIAlertActionStyleDefault handler:^(id _) {
        double pct = [[wa.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
        NSCalendar *cal = NSCalendar.currentCalendar;
        NSMutableArray *ls = [NSMutableArray array];
        double price = base;
        for (NSInteger m = 0, y = 0; m < months; m += 12, y++) {
            NSDate *f = [cal dateByAddingUnit:NSCalendarUnitMonth value:m toDate:start options:0];
            NSDate *t = [[cal dateByAddingUnit:NSCalendarUnitMonth value:MIN(m + 12, months) toDate:start options:0] dateByAddingTimeInterval:-86400];
            long long p = (long long)(llround(price / 1000.0) * 1000);
            [ls addObject:@[ [MVHDDF() stringFromDate:f], [MVHDDF() stringFromDate:t], MVHDMoney(p) ]];
            price *= 1 + pct / 100.0;
        }
        [self _setLines:ls key:@"gia_gd"];
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_editArticle:(NSInteger)art {
    MVHDLinesEditor *e = [MVHDLinesEditor new];
    NSString *key = [NSString stringWithFormat:@"them_%ld", (long)art + 1];
    e.title = MVHDArticleNames()[art];
    e.text = _v[key] ?: @"";
    __weak typeof(self) ws = self;
    e.onDone = ^(NSString *text) { __strong typeof(ws) s = ws; if (!s) return; s->_v[key] = text; [s.tableView reloadData]; };
    [self.navigationController pushViewController:e animated:YES];
}

- (void)_aiToggled:(UISwitch *)sw {
    if (sw.on && !MVHDHasAI()) { sw.on = NO; [self _say:@"Chưa có API key" msg:@"Vào Cài đặt › CopyHTPN › FBMagic · Claude AI để dán API key Claude trước."]; return; }
    MVHDSetAI(sw.on);
    [self _buildSections];
    [self.tableView reloadData];
}

#pragma mark Điều chỉnh giá

- (NSArray<NSString *> *)_adjustRows {
    NSInteger m = [_v[@"dc_mode"] integerValue];
    NSMutableArray *r = [NSMutableArray arrayWithObject:@"mode"];
    if (m == 1 || m == 2) [r addObjectsFromArray:@[ @"pct", @"ky" ]];
    if (m == 3) [r addObject:@"text"];
    if (MVHDAdjustClause(_v)) [r addObject:@"preview"];
    return r;
}

- (UITableViewCell *)_adjustCell:(NSIndexPath *)ip {
    NSString *k = [self _adjustRows][ip.row];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UISegmentedControl *(^seg)(NSArray *, NSInteger, SEL) = ^UISegmentedControl *(NSArray *items, NSInteger sel, SEL act) {
        UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:items];
        s.selectedSegmentIndex = sel;
        [s addTarget:self action:act forControlEvents:UIControlEventValueChanged];
        s.frame = CGRectMake(12, 9, c.contentView.bounds.size.width - 24, 34);
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [c.contentView addSubview:s];
        return s;
    };
    if ([k isEqualToString:@"mode"]) seg(@[ @"Không ghi", @"Chỉ tăng", @"Tăng / giảm", @"Tự ghi" ], [_v[@"dc_mode"] integerValue], @selector(_dcMode:));
    else if ([k isEqualToString:@"ky"]) seg(@[ @"Mỗi năm", @"Mỗi 6 tháng", @"Khi gia hạn" ], [_v[@"dc_ky"] integerValue], @selector(_dcKy:));
    else if ([k isEqualToString:@"pct"]) {
        c.textLabel.text = @"Không quá (%)";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 90, 36)];
        f.text = [_v[@"dc_pct"] length] ? _v[@"dc_pct"] : @"10";
        f.textAlignment = NSTextAlignmentRight;
        f.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
        f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        f.accessibilityIdentifier = @"dc_pct";
        f.delegate = self;
        [f addTarget:self action:@selector(_dcChanged:) forControlEvents:UIControlEventEditingChanged];
        c.accessoryView = f;
    } else if ([k isEqualToString:@"text"]) {
        UITextView *t = [[UITextView alloc] initWithFrame:CGRectInset(c.contentView.bounds, 12, 6)];
        t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        t.font = [UIFont systemFontOfSize:16];
        t.backgroundColor = UIColor.clearColor;
        t.text = _v[@"dc_text"] ?: @"";
        t.accessibilityIdentifier = @"dc_text";
        t.delegate = self;
        [c.contentView addSubview:t];
        if (!t.text.length) { t.text = @"vd: Sau 2 năm, giá thuê tăng 5%."; t.textColor = UIColor.placeholderTextColor; }
    } else {                                               // câu sẽ ghi vào hợp đồng
        c.textLabel.text = MVHDAdjustClause(_v);
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.textColor = [UIColor colorWithRed:0.08 green:0.33 blue:0.18 alpha:1];
        c.backgroundColor = [UIColor colorWithRed:0.89 green:0.97 blue:0.91 alpha:1];
    }
    return c;
}

- (NSInteger)_adjustSection {
    for (NSInteger s = 0; s < (NSInteger)_sections.count; s++) if (_sections[s][@"adjust"]) return s;
    return -1;
}
- (void)_dcMode:(UISegmentedControl *)s {
    _v[@"dc_mode"] = [@(s.selectedSegmentIndex) stringValue];
    NSInteger sec = [self _adjustSection];
    if (sec >= 0) [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:sec] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)_dcKy:(UISegmentedControl *)s { _v[@"dc_ky"] = [@(s.selectedSegmentIndex) stringValue]; [self _dcRefreshPreview]; }
- (void)_dcChanged:(UITextField *)f { _v[@"dc_pct"] = f.text ?: @""; [self _dcRefreshPreview]; }
- (void)_dcRefreshPreview {
    NSInteger sec = [self _adjustSection];
    NSUInteger row = [[self _adjustRows] indexOfObject:@"preview"];
    if (sec < 0 || row == NSNotFound) return;
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:sec]];
    c.textLabel.text = MVHDAdjustClause(_v);
    [self.tableView beginUpdates]; [self.tableView endUpdates];
}

#pragma mark Lưu (không tạo file)

// Lưu vào "Đã soạn" ngay trong app; file Word tạo lại từ dữ liệu này bất cứ lúc nào
- (void)_saveOnly {
    [self.view endEditing:YES];
    MVHDLogAdd(_v);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"✅ Đã lưu" message:@"Đã cập nhật trong danh sách hợp đồng đã soạn." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Soạn tiếp" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleDefault handler:^(id _) {
        if (self.navigationController.viewControllers.firstObject == self) [self dismissViewControllerAnimated:YES completion:nil];
        else [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Xem trước

- (void)_preview {
    [self.view endEditing:YES];
    MVHDPreviewVC *p = [MVHDPreviewVC new];
    p.values = [_v copy];
    __weak typeof(self) ws = self;
    p.onEdit = ^(NSString *key) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _jumpTo:key]; });
    };
    [self.navigationController pushViewController:p animated:YES];
}

// chạm chỗ điền trong bản xem trước → tới đúng ô
- (void)_jumpTo:(NSString *)key {
    NSString *k = key;
    if ([k hasPrefix:@"tb"] || [k isEqualToString:@"noi_that"]) k = @"noi_that";
    if ([@[ @"gia_chu", @"coc_chu", @"boi_thuong_chu" ] containsObject:k]) k = [k stringByReplacingOccurrencesOfString:@"_chu" withString:@""];
    if ([@[ @"den_ngay", @"thoi_han" ] containsObject:k]) k = @"so_thang";
    if ([@[ @"cb_tm", @"cb_ck", @"ky_tt" ] containsObject:k]) k = [k isEqualToString:@"ky_tt"] ? @"thang_dong" : @"pay";
    if ([k isEqualToString:@"dc"] && [self _adjustSection] >= 0) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:[self _adjustSection]] atScrollPosition:UITableViewScrollPositionTop animated:YES];
        return;
    }
    for (NSInteger s = 0; s < (NSInteger)_sections.count; s++) {
        NSDictionary *sec = _sections[s];
        if ([sec[@"list"] isEqualToString:k]) { [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:s] atScrollPosition:UITableViewScrollPositionTop animated:YES]; return; }
        if (sec[@"extra"] && [k hasPrefix:@"them_"]) {
            NSInteger art = [[k substringFromIndex:5] integerValue] - 1;
            [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:MAX(0, art) inSection:s] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
            if (art >= 0 && art < 8) [self _editArticle:art];
            return;
        }
        NSArray *rows = sec[@"rows"];
        for (NSInteger r = 0; r < (NSInteger)rows.count; r++) if ([rows[r][@"key"] isEqualToString:k]) {
            NSIndexPath *ip = [NSIndexPath indexPathForRow:r inSection:s];
            [self.tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UITableViewCell *c = [self.tableView cellForRowAtIndexPath:ip];
                for (UIView *v in c.contentView.subviews) if ([v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class]) { [v becomeFirstResponder]; break; }
            });
            return;
        }
    }
}

#pragma mark Bảng

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _sections.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return _sections[s][@"title"]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return _sections[s][@"footer"]; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    NSDictionary *sec = _sections[s];
    if (sec[@"list"]) return [self _lines:sec[@"list"]].count + [self _listActions:sec[@"list"]];
    if (sec[@"extra"]) return 8;
    if (sec[@"aiswitch"]) return 1;
    if (sec[@"adjust"]) return [self _adjustRows].count;
    NSInteger n = [_sections[s][@"rows"] count];
    if (_sections[s][@"cccd"] || _sections[s][@"ai"] || _sections[s][@"bank"]) n++;   // nút đọc CCCD / ✨ Claude viết / đọc ảnh tài khoản
    return n;
}

- (NSDictionary *)_rowAt:(NSIndexPath *)ip {
    NSArray *rows = _sections[ip.section][@"rows"];
    return ip.row < (NSInteger)rows.count ? rows[ip.row] : nil;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *sec = _sections[ip.section];
    if (sec[@"list"] || sec[@"extra"]) return 56;
    if (sec[@"aiswitch"]) return 48;
    if (sec[@"adjust"]) {
        NSString *k = [self _adjustRows][ip.row];
        return [k isEqualToString:@"text"] ? 100 : [k isEqualToString:@"preview"] ? UITableViewAutomaticDimension : 52;
    }
    NSDictionary *r = [self _rowAt:ip];
    if ([r[@"kind"] integerValue] == MVHDPay) return 92;
    return [r[@"kind"] integerValue] == MVHDMulti ? 120 : 48;
}

- (UITableViewCell *)_specialCell:(NSIndexPath *)ip {
    NSDictionary *sec = _sections[ip.section];
    if (sec[@"aiswitch"]) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"✨ Dùng AI (Claude)";
        UISwitch *sw = [UISwitch new];
        sw.on = MVHDAIOn();
        [sw addTarget:self action:@selector(_aiToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        return c;
    }
    if (sec[@"extra"]) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        NSString *txt = _v[[NSString stringWithFormat:@"them_%ld", (long)ip.row + 1]];
        NSArray *ls = [[txt ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        c.textLabel.text = MVHDArticleNames()[ip.row];
        c.detailTextLabel.text = ls.count ? [NSString stringWithFormat:@"+ %@%@", ls.firstObject, ls.count > 1 ? [NSString stringWithFormat:@" (+%lu dòng)", (unsigned long)ls.count - 1] : @""] : @"＋ Thêm nội dung";
        c.detailTextLabel.textColor = ls.count ? UIColor.systemGreenColor : UIColor.systemBlueColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    NSString *key = sec[@"list"];
    NSArray *lines = [self _lines:key];
    BOOL furn = [key isEqualToString:@"noi_that"];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.row >= (NSInteger)lines.count) {                // dòng nút
        BOOL split = ip.row > (NSInteger)lines.count;
        c.textLabel.text = split ? @"⚡ Chia theo năm" : (furn ? @"＋ Thêm đồ" : @"＋ Thêm giai đoạn");
        c.textLabel.textColor = split ? UIColor.systemPurpleColor : UIColor.systemBlueColor;
        c.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        return c;
    }
    NSArray *f = lines[ip.row];
    if (furn) {
        c.textLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)ip.row + 1, [f[0] length] ? f[0] : @"(chưa có tên)"];
        c.detailTextLabel.text = [NSString stringWithFormat:@"SL %@ · %@", [f[1] length] ? f[1] : @"1", [f[2] length] ? f[2] : @"Sử dụng bình thường"];
        c.detailTextLabel.textColor = UIColor.systemOrangeColor;
    } else {
        long long g = MVHDNumber(f[2]);
        NSInteger mode = [f[3] integerValue];
        NSString *price = mode == 1 ? [NSString stringWithFormat:@"Tăng ≤ %@%%", [f[4] length] ? f[4] : @"10"]
                        : mode == 2 ? [NSString stringWithFormat:@"Tăng / giảm ≤ %@%%", [f[4] length] ? f[4] : @"10"]
                        : mode == 3 ? @"Thoả thuận lại" : [NSString stringWithFormat:@"%@ đ/tháng", g ? MVHDMoney(g) : @"…"];
        UIColor *pc = mode == 0 ? UIColor.systemGreenColor : mode == 3 ? UIColor.systemPurpleColor : UIColor.systemOrangeColor;
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"Giai đoạn %ld  ", (long)ip.row + 1]
            attributes:@{ NSForegroundColorAttributeName: UIColor.systemOrangeColor, NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold] }];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:price
            attributes:@{ NSForegroundColorAttributeName: pc, NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold] }]];
        c.textLabel.attributedText = t;
        c.detailTextLabel.text = [NSString stringWithFormat:@"Từ %@ → đến %@", [f[0] length] ? f[0] : @"…", [f[1] length] ? f[1] : @"…"];
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    }
    return c;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSString *key = _sections[ip.section][@"list"];
    if (!key || ip.row >= (NSInteger)[self _lines:key].count) return nil;
    UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            NSMutableArray *ls = [self _lines:key];
            if (ip.row < (NSInteger)ls.count) [ls removeObjectAtIndex:ip.row];
            [self _setLines:ls key:key];
            [tv reloadData];
            done(YES);
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ d ]];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *sp = _sections[ip.section];
    if (sp[@"list"] || sp[@"extra"] || sp[@"aiswitch"]) return [self _specialCell:ip];
    if (sp[@"adjust"]) return [self _adjustCell:ip];
    NSDictionary *r = [self _rowAt:ip];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!r) {                                                          // dòng nút
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        c.textLabel.textColor = c.tintColor ?: UIColor.systemBlueColor;
        c.textLabel.text = _sections[ip.section][@"cccd"] ? @"📷 Đọc CCCD bằng ảnh (Claude)"
                         : _sections[ip.section][@"bank"] ? @"📷 Đọc ảnh tài khoản / mã QR (Claude)" : @"✨ Claude viết thành điều khoản";
        return c;
    }
    NSString *key = r[@"key"];
    MVHDKind kind = [r[@"kind"] integerValue];
    if (kind == MVHDPay) {                                 // nhãn 1 dòng, 3 lựa chọn dòng dưới (không che chữ)
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, 200, 26)];
        l.text = r[@"label"];
        l.font = [UIFont systemFontOfSize:15];
        l.textColor = UIColor.secondaryLabelColor;
        [c.contentView addSubview:l];
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Tiền mặt", @"Chuyển khoản", @"Cả hai"]];
        seg.selectedSegmentIndex = [_v[@"pay"] integerValue];
        [seg addTarget:self action:@selector(_paySeg:) forControlEvents:UIControlEventValueChanged];
        seg.frame = CGRectMake(16, 40, c.contentView.bounds.size.width - 32, 34);
        seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [c.contentView addSubview:seg];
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
    if (kind == MVHDNum) f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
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
- (void)textViewDidChange:(UITextView *)t {
    _v[t.accessibilityIdentifier] = t.text ?: @"";
    if ([t.accessibilityIdentifier isEqualToString:@"dc_text"]) [self _dcRefreshPreview];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *sec = _sections[ip.section];
    if (sec[@"aiswitch"] || sec[@"adjust"]) return;
    if (sec[@"extra"]) { [self.view endEditing:YES]; [self _editArticle:ip.row]; return; }
    if (sec[@"list"]) {
        [self.view endEditing:YES];
        NSInteger n = [self _lines:sec[@"list"]].count;
        if (ip.row > n) [self _splitYears];
        else [self _editLine:(ip.row < n ? ip.row : -1) key:sec[@"list"]];
        return;
    }
    if ([self _rowAt:ip]) return;
    [self.view endEditing:YES];
    if (_sections[ip.section][@"cccd"]) [self _askCCCD:_sections[ip.section][@"cccd"]];
    else if (_sections[ip.section][@"bank"]) [self _askCCCD:@"bank"];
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
    BOOL bank = [side isEqualToString:@"bank"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:bank ? @"Ảnh tài khoản ngân hàng" : [@"CCCD bên " stringByAppendingString:[side uppercaseString]]
        message:bank ? @"Ảnh chụp màn hình app ngân hàng, ảnh thẻ, hoặc mã QR chuyển khoản." : @"Chụp hoặc chọn ảnh mặt trước, thêm mặt sau để đọc ngày cấp / nơi cấp."
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"🕘 Ảnh vừa chép trong CopyHTPN" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDRecent *r = [MVHDRecent new];
        r.onPick = ^(NSArray<UIImage *> *imgs) {
            __strong typeof(ws) s = ws;
            if (!s || !imgs.count) return;
            [s->_cccdImages addObjectsFromArray:imgs];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [s _readCCCD]; });
        };
        [ws.navigationController pushViewController:r animated:YES];
    }]];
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
        if (self->_cccdImages.count == 1 && ![self->_cccdSide isEqualToString:@"bank"]) {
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

- (void)_readBank {
    NSMutableArray *content = [NSMutableArray array];
    for (UIImage *img in _cccdImages)
        [content addObject:@{ @"type": @"image", @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg", @"data": MVHDJPEG64(img) } }];
    [content addObject:@{ @"type": @"text", @"text": @"Đọc thông tin tài khoản ngân hàng nhận tiền trong ảnh." }];
    NSString *sys = @"Bạn đọc ảnh thông tin tài khoản ngân hàng Việt Nam (ảnh chụp app ngân hàng, thẻ, hoặc mã QR chuyển khoản / VietQR). Trả về DUY NHẤT một JSON:\n"
        @"{\"chu_tk\": tên chủ tài khoản IN HOA có dấu nếu đọc được, \"ngan_hang\": tên ngân hàng thường gọi (vd Vietcombank, Techcombank, MB Bank, BIDV),"
        @" \"so_tk\": số tài khoản (chỉ chữ số), \"chi_nhanh\": chi nhánh nếu có}\n"
        @"Chỉ ghi đúng thông tin trong ảnh, chỗ nào không có thì để chuỗi rỗng, TUYỆT ĐỐI không bịa. Không giải thích.";
    [self _busy:@"Claude đang đọc tài khoản…"];
    MVHDClaude(sys, content, ^(NSString *out, NSString *err) {
        [self _done:^{
            NSDictionary *j = out ? MVHDJSON(out) : nil;
            if (!j) { [self _say:@"Không đọc được" msg:err ?: @"Thử ảnh rõ hơn (thấy tên ngân hàng và số tài khoản)."]; return; }
            NSUInteger got = 0;
            for (NSString *k in @[ @"chu_tk", @"ngan_hang", @"so_tk", @"chi_nhanh" ]) {
                id v = j[k];
                if ([v isKindOfClass:NSString.class] && [v length]) { self->_v[k] = [k isEqualToString:@"chu_tk"] ? [v uppercaseString] : v; got++; }
            }
            if (got && [self->_v[@"pay"] integerValue] == 0) self->_v[@"pay"] = @"1";
            [self.tableView reloadData];
            [self _say:got ? @"Đã đọc tài khoản" : @"Không thấy thông tin tài khoản" msg:got ? @"Kiểm tra lại số tài khoản trước khi tạo hợp đồng." : @"Thử ảnh khác."];
        }];
    });
}

- (void)_readCCCD {
    if (!_cccdImages.count) return;
    if ([_cccdSide isEqualToString:@"bank"]) { [self _readBank]; return; }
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



#pragma mark - Sửa tay nội dung 1 hợp đồng đã soạn (chỉ hợp đồng đó, mẫu gốc giữ nguyên)

@interface MVHDManual : UITableViewController
@property (nonatomic, copy) NSDictionary *values;
@end

@implementation MVHDManual {
    NSArray<NSDictionary *> *_paras;                              // { key, text, bold }
    NSMutableDictionary<NSString *, NSString *> *_ov;             // khoá đoạn → chữ đã sửa
    NSMutableDictionary<NSString *, NSMutableArray *> *_ins;      // khoá đoạn → các đoạn chèn sau
    NSArray<NSArray<NSDictionary *> *> *_secs;                    // mỗi điều 1 nhóm: [{ type p/ins, key, i }]
    NSArray<NSString *> *_secTitles;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"✍️ Sửa tay";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    _paras = MVHDManualParagraphs(self.values);
    _ov = [[self.values[@"_ov"] isKindOfClass:NSDictionary.class] ? self.values[@"_ov"] : @{} mutableCopy];
    _ins = [NSMutableDictionary dictionary];
    NSDictionary *ins = [self.values[@"_ins"] isKindOfClass:NSDictionary.class] ? self.values[@"_ins"] : @{};
    [ins enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSArray *a, BOOL *stop) { if ([a isKindOfClass:NSArray.class]) self->_ins[k] = [a mutableCopy]; }];
    UILabel *h = [UILabel new];
    h.numberOfLines = 0;
    h.font = [UIFont systemFontOfSize:13];
    h.textColor = UIColor.secondaryLabelColor;
    h.text = [NSString stringWithFormat:@"Sửa thẳng câu chữ trong hợp đồng của %@. Chỉ hợp đồng này đổi, mẫu gốc giữ nguyên.\nChạm 1 đoạn để sửa · vuốt trái: chèn đoạn mới / khôi phục câu gốc.",
              [self.values[@"b_ten"] length] ? self.values[@"b_ten"] : @"khách"];
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    h.frame = CGRectMake(20, 8, W - 40, [h sizeThatFits:CGSizeMake(W - 40, 400)].height);
    UIView *hv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, h.frame.size.height + 14)];
    [hv addSubview:h];
    self.tableView.tableHeaderView = hv;
    UIBarButtonItem *reset = [[UIBarButtonItem alloc] initWithTitle:@"↺ Khôi phục tất cả" style:UIBarButtonItemStylePlain target:self action:@selector(_resetAll)];
    UIBarButtonItem *make = [[UIBarButtonItem alloc] initWithTitle:@"Lưu + tạo lại Word" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    self.toolbarItems = @[ reset, [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], make ];
    [self _rebuild];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.navigationController setToolbarHidden:NO animated:a]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [self.navigationController setToolbarHidden:YES animated:a]; }

- (void)_rebuild {
    NSArray *heads = MVHDArticleHeads();
    NSArray *names = @[ @"I", @"II", @"III", @"IV", @"V", @"VI", @"VII", @"VIII" ];
    NSMutableArray *secs = [NSMutableArray arrayWithObject:[NSMutableArray array]], *titles = [NSMutableArray arrayWithObject:@"Đầu"];
    for (NSDictionary *p in _paras) {
        for (NSUInteger h = 0; h < 8; h++) if ([p[@"text"] hasPrefix:heads[h]]) { [secs addObject:[NSMutableArray array]]; [titles addObject:names[h]]; break; }
        [secs.lastObject addObject:@{ @"type": @"p", @"key": p[@"key"], @"text": p[@"text"], @"bold": p[@"bold"] }];
        NSArray *more = _ins[p[@"key"]];
        for (NSUInteger i = 0; i < more.count; i++) [secs.lastObject addObject:@{ @"type": @"ins", @"key": p[@"key"], @"i": @(i) }];
    }
    _secs = secs; _secTitles = titles;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _secs.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _secs[s].count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Đầu hợp đồng" : [@"Điều " stringByAppendingString:_secTitles[s]]; }
- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)tv { return _secTitles; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = _secs[ip.section][ip.row];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    if ([r[@"type"] isEqualToString:@"ins"]) {
        c.textLabel.text = _ins[r[@"key"]][[r[@"i"] integerValue]];
        c.textLabel.textColor = UIColor.systemGreenColor;
        c.detailTextLabel.text = @"＋ đoạn chèn thêm · vuốt trái để xoá";
        c.detailTextLabel.textColor = UIColor.systemGreenColor;
        return c;
    }
    NSString *ed = _ov[r[@"key"]];
    c.textLabel.text = ed ?: r[@"text"];
    c.textLabel.font = [r[@"bold"] boolValue] ? [UIFont boldSystemFontOfSize:15] : [UIFont systemFontOfSize:15];
    if (ed) {
        c.textLabel.textColor = UIColor.systemYellowColor;
        c.detailTextLabel.text = @"✍️ đã sửa tay · vuốt trái để khôi phục câu gốc";
        c.detailTextLabel.textColor = UIColor.systemOrangeColor;
        c.backgroundColor = [UIColor colorWithRed:0.23 green:0.16 blue:0.06 alpha:1];
    }
    return c;
}

- (void)_edit:(NSString *)text title:(NSString *)title done:(void (^)(NSString *))done {
    MVHDLinesEditor *e = [MVHDLinesEditor new];
    e.title = title;
    e.text = text;
    e.hint = @"Sửa câu chữ của đoạn này. Xuống dòng = ngắt dòng trong cùng đoạn.";
    e.noAI = YES;
    e.onDone = done;
    [self.navigationController pushViewController:e animated:YES];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *r = _secs[ip.section][ip.row];
    NSString *key = r[@"key"];
    __weak typeof(self) ws = self;
    if ([r[@"type"] isEqualToString:@"ins"]) {
        NSInteger i = [r[@"i"] integerValue];
        [self _edit:_ins[key][i] title:@"Đoạn chèn thêm" done:^(NSString *t) {
            __strong typeof(ws) s = ws; if (!s) return;
            NSString *x = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (x.length) s->_ins[key][i] = x; else [s->_ins[key] removeObjectAtIndex:i];
            if (!s->_ins[key].count) [s->_ins removeObjectForKey:key];
            [s _rebuild];
        }];
        return;
    }
    NSString *orig = r[@"text"];
    [self _edit:_ov[key] ?: orig title:@"Sửa đoạn" done:^(NSString *t) {
        __strong typeof(ws) s = ws; if (!s) return;
        if ([t isEqualToString:orig]) [s->_ov removeObjectForKey:key]; else s->_ov[key] = t ?: @"";
        [s _rebuild];
    }];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = _secs[ip.section][ip.row];
    NSString *key = r[@"key"];
    __weak typeof(self) ws = self;
    if ([r[@"type"] isEqualToString:@"ins"]) {
        NSInteger i = [r[@"i"] integerValue];
        UIContextualAction *d = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
            handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                __strong typeof(ws) s = ws;
                [s->_ins[key] removeObjectAtIndex:i];
                if (!s->_ins[key].count) [s->_ins removeObjectForKey:key];
                [s _rebuild]; done(YES);
            }];
        return [UISwipeActionsConfiguration configurationWithActions:@[ d ]];
    }
    UIContextualAction *add = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Chèn sau"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _edit:@"" title:@"Đoạn mới" done:^(NSString *t) {
                __strong typeof(ws) s = ws; if (!s) return;
                NSString *x = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (!x.length) return;
                if (!s->_ins[key]) s->_ins[key] = [NSMutableArray array];
                [s->_ins[key] addObject:x];
                [s _rebuild];
            }];
        }];
    add.backgroundColor = UIColor.systemBlueColor;
    NSMutableArray *acts = [NSMutableArray arrayWithObject:add];
    if (_ov[key]) {
        UIContextualAction *rs = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Khôi phục"
            handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { __strong typeof(ws) s = ws; [s->_ov removeObjectForKey:key]; [s _rebuild]; done(YES); }];
        rs.backgroundColor = UIColor.systemOrangeColor;
        [acts addObject:rs];
    }
    return [UISwipeActionsConfiguration configurationWithActions:acts];
}

- (void)_resetAll {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Khôi phục tất cả?" message:@"Bỏ mọi chỗ sửa tay và đoạn chèn thêm của hợp đồng này."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Khôi phục" style:UIAlertActionStyleDestructive handler:^(id _) {
        [self->_ov removeAllObjects]; [self->_ins removeAllObjects]; [self _rebuild];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_save {
    NSMutableDictionary *v = [self.values mutableCopy];
    v[@"_ov"] = [_ov copy];
    v[@"_ins"] = [_ins copy];
    self.values = v;
    MVHDFinish(v, self);                                   // ghi đè đúng hợp đồng này trong danh sách (cùng _id)
}
@end

#pragma mark - Mẫu của tôi

@interface MVHDTemplates : UITableViewController <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
@property (nonatomic, copy) void (^onChoose)(NSString *tid);   // chọn mẫu (từ màn Soạn bằng Claude)
@end

@implementation MVHDTemplates { NSArray<NSDictionary *> *_list; UIAlertController *_busy; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"📄 Mẫu của tôi"; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; _list = MVHDTplList(); [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _list.count : 1; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Word (.docx), PDF, hoặc ảnh chụp hợp đồng giấy. Từ Zalo: mở file → Chia sẻ → Lưu vào Tệp, rồi chọn ở đây. Claude đọc mẫu và tự tìm chỗ cần điền." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 1) {
        c.textLabel.text = @"＋ Tải mẫu lên (Word, PDF, ảnh chụp)";
        c.textLabel.textColor = UIColor.systemBlueColor;
        c.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        return c;
    }
    NSDictionary *t = _list[ip.row];
    c.textLabel.text = t[@"name"];
    c.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    NSUInteger nf = [t[@"fields"] count];
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"dd/MM";
    c.detailTextLabel.text = [t[@"id"] isEqual:@"default"] ? @"Mẫu có sẵn · 8 điều" :
        [NSString stringWithFormat:@"Tải lên %@ · %@%@", t[@"date"] ? [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:[t[@"date"] doubleValue]]] : @"",
         [t[@"src"] isEqual:@"docx"] ? @"Word" : [t[@"src"] isEqual:@"pdf"] ? @"PDF" : @"ảnh chụp", nf ? [NSString stringWithFormat:@" · %lu chỗ điền", (unsigned long)nf] : @""];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:@"doc.text.fill"];
    c.accessoryType = [t[@"id"] isEqual:MVHDTplActiveID()] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) { [self _upload]; return; }
    NSDictionary *t = _list[ip.row];
    UIViewController *v = [UIViewController new];
    v.title = t[@"name"];
    v.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UITextView *tx = [UITextView new];
    tx.editable = NO;
    NSMutableAttributedString *a = [NSMutableAttributedString new];
    NSArray *fields = [t[@"fields"] isKindOfClass:NSArray.class] ? t[@"fields"] : @[];
    if (fields.count) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"Claude tìm thấy các chỗ cần điền:\n" attributes:@{ NSFontAttributeName: [UIFont boldSystemFontOfSize:14], NSForegroundColorAttributeName: UIColor.whiteColor }]];
        for (NSDictionary *fd in fields) if ([fd isKindOfClass:NSDictionary.class])
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"• %@  →  %@\n", fd[@"cho"] ?: @"", fd[@"y"] ?: @""]
                                                                      attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: [UIColor colorWithRed:0.62 green:0.8 blue:1 alpha:1] }]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:8] }]];
    }
    NSMutableAttributedString *body = [MVHDTextAttr(t[@"text"]) mutableCopy];
    [body addAttribute:NSBackgroundColorAttributeName value:UIColor.whiteColor range:NSMakeRange(0, body.length)];
    [a appendAttributedString:body];
    tx.attributedText = a;
    tx.backgroundColor = UIColor.blackColor;
    tx.textContainerInset = UIEdgeInsetsMake(12, 10, 20, 10);
    tx.translatesAutoresizingMaskIntoConstraints = NO;
    [v.view addSubview:tx];
    [NSLayoutConstraint activateConstraints:@[ [tx.topAnchor constraintEqualToAnchor:v.view.safeAreaLayoutGuide.topAnchor], [tx.bottomAnchor constraintEqualToAnchor:v.view.bottomAnchor],
                                               [tx.leadingAnchor constraintEqualToAnchor:v.view.leadingAnchor], [tx.trailingAnchor constraintEqualToAnchor:v.view.trailingAnchor] ]];
    __weak typeof(self) ws = self;
    __weak UIViewController *wv = v;
    UIAction *use = [UIAction actionWithTitle:@"✓ Dùng mẫu này" image:nil identifier:nil handler:^(id _) {
        MVHDTplSetActive(t[@"id"]);
        if (ws.onChoose) ws.onChoose(t[@"id"]);
        [wv.navigationController popViewControllerAnimated:YES];
    }];
    NSMutableArray *items = [NSMutableArray arrayWithObject:use];
    if (![t[@"id"] isEqual:@"default"]) {
        [items addObject:[UIAction actionWithTitle:@"Đổi tên" image:nil identifier:nil handler:^(id _) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Tên mẫu" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = t[@"name"]; }];
            [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *wal = al;
            [al addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
                NSMutableDictionary *m = [t mutableCopy]; m[@"name"] = wal.textFields.firstObject.text.length ? wal.textFields.firstObject.text : t[@"name"];
                MVHDTplSave(m); wv.title = m[@"name"];
            }]];
            [wv presentViewController:al animated:YES completion:nil];
        }]];
        UIAction *del = [UIAction actionWithTitle:@"Xoá mẫu" image:nil identifier:nil handler:^(id _) {
            MVHDTplDelete(t[@"id"]);
            if ([MVHDTplActiveID() isEqual:t[@"id"]]) MVHDTplSetActive(@"default");
            [wv.navigationController popViewControllerAnimated:YES];
        }];
        del.attributes = UIMenuElementAttributesDestructive;
        [items addObject:del];
    }
    v.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Dùng / Sửa" menu:[UIMenu menuWithChildren:items]];
    [self.navigationController pushViewController:v animated:YES];
}

#pragma mark Tải mẫu lên

- (void)_say:(NSString *)t msg:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:t message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_busy:(NSString *)m { _busy = [UIAlertController alertControllerWithTitle:m message:@"Mẫu dài có thể mất 1–2 phút." preferredStyle:UIAlertControllerStyleAlert]; [self presentViewController:_busy animated:YES completion:nil]; }
- (void)_done:(void (^)(void))then { UIAlertController *b = _busy; _busy = nil; if (b.presentingViewController) [b dismissViewControllerAnimated:YES completion:then]; else if (then) then(); }

- (void)_upload {
    if (!MVHDTplWritable()) { [self _say:@"Dùng trong app Hợp Đồng" msg:@"Tải mẫu lên trong app Hợp Đồng ngoài màn hình chính (app này không lưu được mẫu)."]; return; }
    if (!MVHDHasAI()) { [self _say:@"Chưa có API key" msg:@"Cần API key Claude (Cài đặt › CopyHTPN › FBMagic · Claude AI) để đọc mẫu."]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tải mẫu hợp đồng" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"📁 Từ Tệp (Word, PDF)" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableArray *types = [NSMutableArray arrayWithObjects:UTTypePDF, UTTypeImage, nil];
        UTType *docx = [UTType typeWithFilenameExtension:@"docx"];
        if (docx) [types addObject:docx];
        UIDocumentPickerViewController *d = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
        d.delegate = self;
        [self presentViewController:d animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🖼 Ảnh chụp hợp đồng giấy" style:UIAlertActionStyleDefault handler:^(id _) {
        PHPickerConfiguration *cfg = [PHPickerConfiguration new];
        cfg.selectionLimit = 8; cfg.filter = [PHPickerFilter imagesFilter];
        PHPickerViewController *pk = [[PHPickerViewController alloc] initWithConfiguration:cfg];
        pk.delegate = self;
        [self presentViewController:pk animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), 100, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    NSString *ext = u.pathExtension.lowercaseString, *name = u.lastPathComponent.stringByDeletingPathExtension;
    NSData *d = [NSData dataWithContentsOfURL:u];
    if (!d) { [self _say:@"Không mở được file" msg:nil]; return; }
    if ([ext isEqualToString:@"docx"]) {
        NSString *t = MVHDDocxText(d);
        if (t.length < 50) { [self _say:@"Không đọc được file Word" msg:@"File .doc cũ hoặc file hỏng. Mở bằng Word / Pages, lưu lại dạng .docx rồi thử lại."]; return; }
        [self _finishText:t name:name src:@"docx"];
    } else if ([ext isEqualToString:@"pdf"]) {
        Class pdfc = NSClassFromString(@"PDFDocument");
        id pdf = pdfc ? [[pdfc alloc] initWithData:d] : nil;
        NSString *t = [pdf valueForKey:@"string"];
        if ([t isKindOfClass:NSString.class] && t.length > 200) { [self _finishText:t name:name src:@"pdf"]; return; }
        NSMutableArray *imgs = [NSMutableArray array];               // PDF ảnh quét: chụp từng trang cho Claude đọc
        NSInteger pages = [[pdf valueForKey:@"pageCount"] integerValue];
        for (NSInteger i = 0; i < MIN(pages, (NSInteger)8); i++) {
            id page = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(pdf, NSSelectorFromString(@"pageAtIndex:"), (NSUInteger)i);
            UIImage *im = page ? ((UIImage *(*)(id, SEL, CGSize, NSInteger))objc_msgSend)(page, NSSelectorFromString(@"thumbnailOfSize:forBox:"), CGSizeMake(1400, 1980), 0) : nil;
            if (im) [imgs addObject:im];
        }
        if (!imgs.count) { [self _say:@"Không đọc được PDF" msg:nil]; return; }
        [self _transcribe:imgs name:name src:@"pdf"];
    } else {
        UIImage *im = [UIImage imageWithData:d];
        if (im) [self _transcribe:@[ im ] name:name src:@"anh"];
    }
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) return;
    NSMutableArray *imgs = [NSMutableArray array];
    for (NSUInteger i = 0; i < results.count; i++) [imgs addObject:NSNull.null];
    dispatch_group_t g = dispatch_group_create();
    [results enumerateObjectsUsingBlock:^(PHPickerResult *r, NSUInteger i, BOOL *stop) {
        if (![r.itemProvider canLoadObjectOfClass:UIImage.class]) return;
        dispatch_group_enter(g);
        [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id obj, NSError *e) {
            if ([obj isKindOfClass:UIImage.class]) @synchronized (imgs) { imgs[i] = obj; }
            dispatch_group_leave(g);
        }];
    }];
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        NSArray *ok = [imgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", NSNull.null]];
        NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"dd/MM";
        if (ok.count) [self _transcribe:ok name:[@"Mẫu ảnh chụp " stringByAppendingString:[f stringFromDate:NSDate.date]] src:@"anh"];
    });
}

// Ảnh / PDF quét → Claude chép lại nguyên văn
- (void)_transcribe:(NSArray<UIImage *> *)imgs name:(NSString *)name src:(NSString *)src {
    NSMutableArray *content = [NSMutableArray array];
    for (UIImage *im in imgs) [content addObject:@{ @"type": @"image", @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg", @"data": MVHDJPEG64(im) } }];
    [content addObject:@{ @"type": @"text", @"text": @"Chép lại nguyên văn hợp đồng trong các ảnh (theo thứ tự trang)." }];
    NSString *sys = @"Bạn chép lại NGUYÊN VĂN văn bản hợp đồng tiếng Việt trong ảnh. Mỗi đoạn 1 dòng; tiêu đề / tên điều in đậm bọc **...**; dòng căn giữa (quốc hiệu, tên hợp đồng) bắt đầu bằng ^^; "
        @"chỗ để trống / chấm chấm ghi là ………; bảng: mỗi hàng 1 dòng, các ô cách nhau \" | \". Không thêm, không bớt, không giải thích, không markdown khác.";
    [self _busy:@"Claude đang đọc mẫu…"];
    MVHDClaudeLong(sys, content, ^(NSString *out, NSString *err) {
        [self _done:^{
            if (out.length < 50) { [self _say:@"Không đọc được mẫu" msg:err ?: @"Thử ảnh rõ hơn, chụp thẳng, đủ sáng."]; return; }
            [self _finishText:out name:name src:src];
        }];
    });
}

// Có chữ của mẫu → Claude tìm các chỗ cần điền → lưu
- (void)_finishText:(NSString *)text name:(NSString *)name src:(NSString *)src {
    NSString *sys = @"Đây là mẫu hợp đồng thuê nhà. Liệt kê các chỗ cần điền thông tin (chỗ trống, chấm chấm, ô trống). Trả về DUY NHẤT JSON: {\"fields\":[{\"cho\":\"đoạn chữ ngắn quanh chỗ trống, vd: Ông/Bà: ………\",\"y\":\"ý nghĩa ngắn, vd: Bên A · họ tên\"}]} tối đa 40 mục, theo thứ tự trong mẫu.";
    [self _busy:@"Claude đang tìm chỗ cần điền…"];
    MVHDClaude(sys, text, ^(NSString *out, NSString *err) {
        [self _done:^{
            NSDictionary *j = out ? MVHDJSON(out) : nil;
            NSArray *fields = [j[@"fields"] isKindOfClass:NSArray.class] ? j[@"fields"] : @[];
            NSDictionary *t = @{ @"id": NSUUID.UUID.UUIDString, @"name": name.length ? name : @"Mẫu của tôi", @"date": @(NSDate.date.timeIntervalSince1970),
                                 @"text": text, @"fields": fields, @"src": src };
            if (!MVHDTplSave(t)) { [self _say:@"Không lưu được mẫu" msg:nil]; return; }
            self->_list = MVHDTplList();
            [self.tableView reloadData];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"✅ Đã thêm mẫu" message:[NSString stringWithFormat:@"%@\n%lu chỗ cần điền. Dùng mẫu này làm mặc định?", t[@"name"], (unsigned long)fields.count]
                                                                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
            [a addAction:[UIAlertAction actionWithTitle:@"Dùng mẫu này" style:UIAlertActionStyleDefault handler:^(id _) {
                MVHDTplSetActive(t[@"id"]);
                if (self.onChoose) self.onChoose(t[@"id"]);
                [self.tableView reloadData];
            }]];
            [self presentViewController:a animated:YES completion:nil];
        }];
    });
}
@end

#pragma mark - ✨ Soạn bằng Claude (nhắn như chat)

@interface MVHDCompose : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, copy) NSDictionary *entry;          // mở lại hợp đồng đã soạn bằng Claude (nhắn sửa tiếp)
@property (nonatomic, copy) NSString *startText;          // nội dung đang chép (từ nút "Từ tin đã chép")
@end

@implementation MVHDCompose {
    UITableView *_tv;
    UITextView *_input;
    UIButton *_send, *_tplBtn;
    UILabel *_attach;
    NSMutableArray<UIImage *> *_imgs;                     // ảnh gửi kèm lần nhắn tới
    NSMutableArray<NSDictionary *> *_msgs;                // { me, text, diff?, actions? }
    NSMutableArray<NSString *> *_versions;                // các bản hợp đồng (hoàn tác)
    NSMutableArray<NSString *> *_asks;                    // các lần người dùng nhắn (gửi kèm làm bối cảnh)
    NSString *_tid, *_eid, *_bten, *_diachi;
    BOOL _working;
    NSLayoutConstraint *_bottom;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"✨ Soạn bằng Claude";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _imgs = [NSMutableArray array]; _msgs = [NSMutableArray array]; _versions = [NSMutableArray array]; _asks = [NSMutableArray array];
    _tid = MVHDTplActiveID();
    _eid = NSUUID.UUID.UUIDString;
    if (self.entry) {
        NSDictionary *v = self.entry[@"v"];
        _eid = self.entry[@"id"] ?: _eid;
        if ([v[@"tpl"] length]) _tid = v[@"tpl"];
        if ([v[@"text"] length]) [_versions addObject:v[@"text"]];
        _bten = v[@"b_ten"]; _diachi = v[@"dia_chi"];
        for (NSString *a in [v[@"asks"] isKindOfClass:NSArray.class] ? v[@"asks"] : @[]) { [_asks addObject:a]; [_msgs addObject:@{ @"me": @YES, @"text": a }]; }
        [_msgs addObject:@{ @"me": @NO, @"text": @"Đây là bản đã lưu. Nhắn để sửa tiếp, hoặc Xem / Tạo Word.", @"actions": @YES }];
    } else {
        [_msgs addObject:@{ @"me": @NO, @"text": @"Gõ hoặc dán thông tin bằng lời thường: ai thuê, căn nào, giá, cọc, thời hạn, thoả thuận thêm… Gửi kèm ảnh CCCD, ảnh tài khoản nếu có (📷). Mình sẽ soạn cả hợp đồng theo mẫu đang chọn." }];
    }
    // hàng trên: mẫu đang dùng
    _tplBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _tplBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _tplBtn.backgroundColor = UIColor.tertiarySystemFillColor;
    _tplBtn.layer.cornerRadius = 14;
    _tplBtn.contentEdgeInsets = UIEdgeInsetsMake(5, 12, 5, 12);
    _tplBtn.showsMenuAsPrimaryAction = YES;
    [self _refreshTpl];
    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tv.dataSource = self; _tv.delegate = self;
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.rowHeight = UITableViewAutomaticDimension; _tv.estimatedRowHeight = 80;
    _tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    // ô nhập
    UIView *bar = [UIView new];
    bar.backgroundColor = UIColor.secondarySystemBackgroundColor;
    UIButton *cam = [UIButton buttonWithType:UIButtonTypeSystem];
    [cam setImage:[UIImage systemImageNamed:@"camera.fill"] forState:UIControlStateNormal];
    cam.showsMenuAsPrimaryAction = YES;
    __weak typeof(self) ws = self;
    cam.menu = [UIMenu menuWithChildren:@[
        [UIAction actionWithTitle:@"Ảnh vừa chép trong CopyHTPN" image:[UIImage systemImageNamed:@"clock"] identifier:nil handler:^(id _) { [ws _recentImages]; }],
        [UIAction actionWithTitle:@"Thư viện ảnh" image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(id _) { [ws _pick:UIImagePickerControllerSourceTypePhotoLibrary]; }],
        [UIAction actionWithTitle:@"Chụp ảnh" image:[UIImage systemImageNamed:@"camera"] identifier:nil handler:^(id _) { [ws _pick:UIImagePickerControllerSourceTypeCamera]; }] ]];
    UIButton *paste = [UIButton buttonWithType:UIButtonTypeSystem];
    [paste setImage:[UIImage systemImageNamed:@"doc.on.clipboard"] forState:UIControlStateNormal];
    [paste addTarget:self action:@selector(_paste) forControlEvents:UIControlEventTouchUpInside];
    _input = [UITextView new];
    _input.font = [UIFont systemFontOfSize:16];
    _input.layer.cornerRadius = 17;
    _input.backgroundColor = UIColor.tertiarySystemFillColor;
    _input.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    _input.delegate = self;
    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    [_send setImage:[UIImage systemImageNamed:@"arrow.up.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:30]] forState:UIControlStateNormal];
    [_send addTarget:self action:@selector(_sendTapped) forControlEvents:UIControlEventTouchUpInside];
    _attach = [UILabel new];
    _attach.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    _attach.textColor = UIColor.systemBlueColor;
    _attach.userInteractionEnabled = YES;
    [_attach addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_clearImages)]];
    for (UIView *v in @[ _tplBtn, _tv, bar ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    for (UIView *v in @[ cam, paste, _input, _send, _attach ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [bar addSubview:v]; }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    if (@available(iOS 15.0, *)) _bottom = [bar.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor];
    else _bottom = [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [_tplBtn.topAnchor constraintEqualToAnchor:g.topAnchor constant:6], [_tplBtn.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [_tplBtn.trailingAnchor constraintLessThanOrEqualToAnchor:g.trailingAnchor constant:-12],
        [_tv.topAnchor constraintEqualToAnchor:_tplBtn.bottomAnchor constant:6],
        [_tv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_tv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_tv.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], _bottom,
        [_attach.topAnchor constraintEqualToAnchor:bar.topAnchor constant:4], [_attach.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:16],
        [_input.topAnchor constraintEqualToAnchor:_attach.bottomAnchor constant:4],
        [_input.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-8],
        [_input.heightAnchor constraintGreaterThanOrEqualToConstant:36], [_input.heightAnchor constraintLessThanOrEqualToConstant:140],
        [cam.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:12], [cam.centerYAnchor constraintEqualToAnchor:_input.centerYAnchor],
        [paste.leadingAnchor constraintEqualToAnchor:cam.trailingAnchor constant:12], [paste.centerYAnchor constraintEqualToAnchor:_input.centerYAnchor],
        [_input.leadingAnchor constraintEqualToAnchor:paste.trailingAnchor constant:10],
        [_send.leadingAnchor constraintEqualToAnchor:_input.trailingAnchor constant:6], [_send.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-10],
        [_send.bottomAnchor constraintEqualToAnchor:_input.bottomAnchor],
    ]];
    _input.scrollEnabled = NO;
    if (self.startText.length) _input.text = self.startText;
    [self _refreshAttach];
}

- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; [self _scrollEnd]; }
- (void)textViewDidChange:(UITextView *)t { t.scrollEnabled = [t sizeThatFits:CGSizeMake(t.bounds.size.width, CGFLOAT_MAX)].height > 140; }

- (void)_refreshTpl {
    NSDictionary *t = MVHDTplGet(_tid);
    [_tplBtn setTitle:[NSString stringWithFormat:@"📄 Mẫu: %@ ▾", t[@"name"]] forState:UIControlStateNormal];
    NSMutableArray *items = [NSMutableArray array];
    __weak typeof(self) ws = self;
    for (NSDictionary *x in MVHDTplList()) {
        UIAction *ac = [UIAction actionWithTitle:x[@"name"] image:nil identifier:nil handler:^(id _) { __strong typeof(ws) s = ws; s->_tid = x[@"id"]; [s _refreshTpl]; }];
        if ([x[@"id"] isEqual:_tid]) ac.state = UIMenuElementStateOn;
        [items addObject:ac];
    }
    [items addObject:[UIAction actionWithTitle:@"Quản lý / tải mẫu lên…" image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(id _) {
        MVHDTemplates *m = [MVHDTemplates new];
        m.onChoose = ^(NSString *tid) { __strong typeof(ws) s = ws; s->_tid = tid; [s _refreshTpl]; };
        [ws.navigationController pushViewController:m animated:YES];
    }]];
    _tplBtn.menu = [UIMenu menuWithChildren:items];
}

#pragma mark Ảnh, dán

- (void)_refreshAttach {
    _attach.text = _imgs.count ? [NSString stringWithFormat:@"📎 %lu ảnh gửi kèm · chạm để bỏ", (unsigned long)_imgs.count] : @"";
}
- (void)_clearImages { [_imgs removeAllObjects]; [self _refreshAttach]; }
- (void)_paste {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (pb.hasImages) { [_imgs addObjectsFromArray:pb.images ?: @[]]; [self _refreshAttach]; }
    if (pb.string.length) _input.text = _input.text.length ? [NSString stringWithFormat:@"%@\n%@", _input.text, pb.string] : pb.string;
    [self textViewDidChange:_input];
}
- (void)_recentImages {
    MVHDRecent *r = [MVHDRecent new];
    __weak typeof(self) ws = self;
    r.onPick = ^(NSArray<UIImage *> *imgs) { __strong typeof(ws) s = ws; [s->_imgs addObjectsFromArray:imgs]; [s _refreshAttach]; };
    [self.navigationController pushViewController:r animated:YES];
}
- (void)_pick:(UIImagePickerControllerSourceType)src {
    if (![UIImagePickerController isSourceTypeAvailable:src]) return;
    UIImagePickerController *p = [UIImagePickerController new];
    p.sourceType = src; p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *im = info[UIImagePickerControllerOriginalImage];
    if (im) [_imgs addObject:im];
    [self _refreshAttach];
    [p dismissViewControllerAnimated:YES completion:nil];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p { [p dismissViewControllerAnimated:YES completion:nil]; }

#pragma mark Gửi cho Claude

- (void)_sendTapped { [self _ask:_input.text]; }

- (void)_ask:(NSString *)raw {
    NSString *q = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (_working || (!q.length && !_imgs.count)) return;
    if (!MVHDHasAI()) { [self _bot:@"Chưa có API key Claude (Cài đặt › CopyHTPN › FBMagic · Claude AI)."]; return; }
    _working = YES;
    _input.text = @""; [self textViewDidChange:_input];
    NSArray *imgs = [_imgs copy];
    [_imgs removeAllObjects]; [self _refreshAttach];
    [_msgs addObject:@{ @"me": @YES, @"text": q.length ? q : @"(ảnh)", @"imgs": @(imgs.count) }];
    [_msgs addObject:@{ @"me": @NO, @"text": _versions.count ? @"⏳ Claude đang sửa hợp đồng…" : @"⏳ Claude đang soạn cả hợp đồng… (khoảng 30–90 giây)", @"wait": @YES }];
    [_tv reloadData]; [self _scrollEnd];
    if (q.length) [_asks addObject:q];

    NSDictionary *tpl = MVHDTplGet(_tid);
    NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"dd/MM/yyyy";
    NSString *fmt = @"ĐỊNH DẠNG: mỗi đoạn 1 dòng; tiêu đề, tên điều bọc **...**; dòng căn giữa (quốc hiệu, tên hợp đồng) bắt đầu bằng ^^; dòng chữ ký: \\tĐẠI DIỆN BÊN A\\tĐẠI DIỆN BÊN B (dùng ký tự tab). "
        @"Không dùng markdown nào khác. Chỗ chưa có thông tin để ……… (TUYỆT ĐỐI không bịa tên, số CCCD, số tài khoản, ngày).";
    NSString *outFmt = @"TRẢ LỜI đúng 4 phần:\n<tom_tat>3–7 gạch đầu dòng ngắn: những gì đã điền / đã sửa; dòng cuối bắt đầu bằng ⚠️ nếu còn thiếu thông tin quan trọng</tom_tat>\n<ben_b>họ tên bên thuê, chưa có thì để trống</ben_b>\n<dia_chi>địa chỉ căn cho thuê, ngắn</dia_chi>\n<hop_dong>TOÀN VĂN hợp đồng</hop_dong>\nNếu yêu cầu không phải soạn / sửa hợp đồng (chỉ hỏi), chỉ trả lời ngắn trong <tom_tat> và bỏ <hop_dong>.";
    NSString *sys;
    if (!_versions.count)
        sys = [NSString stringWithFormat:@"Bạn là trợ lý soạn hợp đồng thuê nhà ở Việt Nam cho môi giới bất động sản. Hôm nay là %@.\n"
               @"Soạn TOÀN BỘ hợp đồng theo MẪU dưới đây: giữ nguyên câu chữ, thứ tự và đánh số các điều của mẫu; điền thông tin người dùng đưa (chữ và ảnh CCCD / tài khoản / tin căn) vào đúng chỗ; "
               @"điều khoản người dùng muốn thêm thì viết theo văn phong hợp đồng và đặt vào điều phù hợp nhất. Số tiền ghi dạng 10.000.000 kèm bằng chữ. Ngày dạng dd/mm/yyyy.\n%@\n%@\n\n=== MẪU: %@ ===\n%@",
               [df stringFromDate:NSDate.date], fmt, outFmt, tpl[@"name"], tpl[@"text"]];
    else
        sys = [NSString stringWithFormat:@"Bạn là trợ lý soạn hợp đồng thuê nhà ở Việt Nam. Hôm nay là %@. Sửa HỢP ĐỒNG HIỆN TẠI theo yêu cầu mới của người dùng: chỉ đổi phần liên quan, "
               @"giữ nguyên câu chữ mọi phần khác, giữ cách đánh số. Ảnh gửi kèm (nếu có) là thông tin bổ sung (CCCD, tài khoản…).\n%@\n%@\n\n=== HỢP ĐỒNG HIỆN TẠI ===\n%@",
               [df stringFromDate:NSDate.date], fmt, outFmt, _versions.lastObject];
    NSMutableArray *content = [NSMutableArray array];
    for (UIImage *im in imgs) [content addObject:@{ @"type": @"image", @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg", @"data": MVHDJPEG64(im) } }];
    NSMutableString *ctx = [NSMutableString string];
    if (_asks.count > 1) {                                  // các yêu cầu trước (để giữ ý)
        [ctx appendString:@"Các yêu cầu trước đó (đã làm):\n"];
        for (NSUInteger i = 0; i + 1 < _asks.count; i++) [ctx appendFormat:@"- %@\n", _asks[i]];
        [ctx appendString:@"\n"];
    }
    [ctx appendFormat:@"YÊU CẦU %@:\n%@", _versions.count ? @"SỬA" : @"SOẠN", q.length ? q : @"(xem ảnh gửi kèm)"];
    [content addObject:@{ @"type": @"text", @"text": ctx }];
    MVHDClaudeLong(sys, content, ^(NSString *out, NSString *err) {
        self->_working = NO;
        if (self->_msgs.count && [self->_msgs.lastObject[@"wait"] boolValue]) [self->_msgs removeLastObject];
        if (!out) { [self _bot:[@"❌ " stringByAppendingString:err ?: @"Không rõ lỗi"]]; return; }
        NSString *doc = MVHDTag(out, @"hop_dong"), *sum = MVHDTag(out, @"tom_tat") ?: (doc ? @"Đã soạn." : out);
        NSString *bb = MVHDTag(out, @"ben_b"), *dc = MVHDTag(out, @"dia_chi");
        if (bb.length) self->_bten = [bb uppercaseString];
        if (dc.length) self->_diachi = dc;
        if (doc.length > 200) {
            NSString *prev = self->_versions.lastObject;
            [self->_versions addObject:doc];
            NSArray *diff = prev ? MVHDDiff(prev, doc) : nil;
            [self->_msgs addObject:@{ @"me": @NO, @"text": sum, @"diff": diff ?: @[], @"actions": @YES }];
            [self _saveEntry];
        } else [self->_msgs addObject:@{ @"me": @NO, @"text": sum }];
        [self->_tv reloadData]; [self _scrollEnd];
    });
}

- (void)_bot:(NSString *)t { [_msgs addObject:@{ @"me": @NO, @"text": t }]; [_tv reloadData]; [self _scrollEnd]; }
- (void)_scrollEnd {
    if (!_msgs.count) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSInteger n = [self->_tv numberOfRowsInSection:0];
        if (n) [self->_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n - 1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:YES];
    });
}

- (NSDictionary *)_values {
    NSMutableDictionary *v = [@{ @"_kind": @"claude", @"_id": _eid, @"text": _versions.lastObject ?: @"", @"tpl": _tid, @"asks": [_asks copy] } mutableCopy];
    if (_bten.length) v[@"b_ten"] = _bten;
    if (_diachi.length) v[@"dia_chi"] = _diachi;
    return v;
}
- (void)_saveEntry { if (_versions.count) MVHDLogAdd([self _values]); }   // lưu vào "Đã soạn" sau mỗi bản

#pragma mark Nút dưới câu trả lời

- (void)_view {
    MVHDPreviewVC *p = [MVHDPreviewVC new];
    p.values = [self _values];
    [self.navigationController pushViewController:p animated:YES];
}
- (void)_word { if (_versions.count) MVHDFinish([self _values], self); }
- (void)_undo {
    if (_versions.count < 2) return;
    [_versions removeLastObject];
    [self _saveEntry];
    [self _bot:@"↺ Đã hoàn tác về bản trước."];
}
- (void)_hand {
    MVHDLinesEditor *e = [MVHDLinesEditor new];
    e.title = @"✍️ Sửa tay";
    e.text = _versions.lastObject;
    e.hint = @"Sửa thẳng toàn văn. **chữ đậm** · dòng bắt đầu ^^ = căn giữa.";
    e.noAI = YES;
    __weak typeof(self) ws = self;
    e.onDone = ^(NSString *t) {
        __strong typeof(ws) s = ws; if (!s || [t isEqualToString:s->_versions.lastObject]) return;
        NSArray *diff = MVHDDiff(s->_versions.lastObject, t);
        [s->_versions addObject:t];
        [s _saveEntry];
        [s->_msgs addObject:@{ @"me": @NO, @"text": @"✍️ Đã lưu bản sửa tay.", @"diff": diff, @"actions": @YES }];
        [s->_tv reloadData]; [s _scrollEnd];
    };
    [self.navigationController pushViewController:e animated:YES];
}
- (void)_suggest:(UIButton *)b { [self _ask:b.accessibilityLabel]; }

#pragma mark Bảng tin nhắn

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _msgs.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *m = _msgs[ip.row];
    BOOL me = [m[@"me"] boolValue];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.backgroundColor = UIColor.clearColor;
    UIView *bub = [UIView new];
    bub.backgroundColor = me ? UIColor.systemBlueColor : UIColor.secondarySystemBackgroundColor;
    bub.layer.cornerRadius = 16;
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:m[@"text"] ?: @""
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15], NSForegroundColorAttributeName: me ? UIColor.whiteColor : UIColor.labelColor }];
    if ([m[@"imgs"] integerValue]) [a appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"\n📎 %@ ảnh", m[@"imgs"]]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.85] }]];
    NSArray *diff = m[@"diff"];
    if (diff.count) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\nThay đổi:" attributes:@{ NSFontAttributeName: [UIFont boldSystemFontOfSize:13], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
        NSUInteger shown = 0;
        for (NSArray *d in diff) {
            if (shown++ >= 14) { [a appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"\n… và %lu dòng khác", (unsigned long)diff.count - 14] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]]; break; }
            BOOL add = [d[0] isEqual:@"+"];
            NSString *line = [[d[1] stringByReplacingOccurrencesOfString:@"**" withString:@""] stringByReplacingOccurrencesOfString:@"^^" withString:@""];
            NSMutableDictionary *at = [@{ NSFontAttributeName: [UIFont systemFontOfSize:13],
                                          NSForegroundColorAttributeName: add ? [UIColor colorWithRed:0.55 green:0.94 blue:0.64 alpha:1] : [UIColor colorWithRed:1 green:0.6 blue:0.6 alpha:1],
                                          NSBackgroundColorAttributeName: add ? [UIColor colorWithRed:0.08 green:0.21 blue:0.12 alpha:1] : [UIColor colorWithRed:0.23 green:0.11 blue:0.11 alpha:1] } mutableCopy];
            if (!add) at[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"\n%@ %@", add ? @"+" : @"−", line] attributes:at]];
        }
    }
    l.attributedText = a;
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[ l ]];
    col.axis = UILayoutConstraintAxisVertical;
    col.spacing = 8;
    BOOL last = ip.row == (NSInteger)_msgs.count - 1;
    if ([m[@"actions"] boolValue] && last && _versions.count) {
        UIStackView *row = [UIStackView new];
        row.spacing = 6;
        void (^btn)(NSString *, UIColor *, SEL) = ^(NSString *t, UIColor *cl, SEL s) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:t forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
            [b setTitleColor:cl forState:UIControlStateNormal];
            b.layer.borderColor = cl.CGColor; b.layer.borderWidth = 1.2; b.layer.cornerRadius = 13;
            b.contentEdgeInsets = UIEdgeInsetsMake(4, 9, 4, 9);
            [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
            [row addArrangedSubview:b];
        };
        btn(@"👁 Xem", UIColor.systemBlueColor, @selector(_view));
        btn(@"Tạo Word", UIColor.systemGreenColor, @selector(_word));
        btn(@"✍️ Sửa tay", UIColor.systemOrangeColor, @selector(_hand));
        if (_versions.count > 1) btn(@"↺", UIColor.systemRedColor, @selector(_undo));
        [col addArrangedSubview:row];
        UIScrollView *sc = [UIScrollView new];                // gợi ý nhanh
        sc.showsHorizontalScrollIndicator = NO;
        UIStackView *sg = [UIStackView new];
        sg.spacing = 6;
        for (NSString *t in @[ @"✨ Soát lỗi toàn bộ", @"Viết gọn lại", @"Thêm điều khoản PCCC", @"Thêm biên bản bàn giao đồ", @"Thêm điều khoản nuôi thú cưng" ]) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:t forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:12.5];
            b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 13;
            b.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
            b.accessibilityLabel = [t hasPrefix:@"✨"] ? @"Soát lỗi toàn bộ hợp đồng: sửa chỗ sai chính tả, số tiền bằng số và bằng chữ không khớp, ngày không khớp, điều khoản mâu thuẫn. Liệt kê ngắn trong tóm tắt." : t;
            [b addTarget:self action:@selector(_suggest:) forControlEvents:UIControlEventTouchUpInside];
            [sg addArrangedSubview:b];
        }
        sg.translatesAutoresizingMaskIntoConstraints = NO;
        [sc addSubview:sg];
        [NSLayoutConstraint activateConstraints:@[ [sg.leadingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.leadingAnchor], [sg.trailingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.trailingAnchor],
                                                   [sg.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor], [sg.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor],
                                                   [sc.heightAnchor constraintEqualToConstant:30], [sg.heightAnchor constraintEqualToAnchor:sc.frameLayoutGuide.heightAnchor] ]];
        [col addArrangedSubview:sc];
    }
    for (UIView *v in @[ bub, col ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [c.contentView addSubview:v]; }
    UIView *cv = c.contentView;
    CGFloat W = tv.bounds.size.width > 0 ? tv.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    [NSLayoutConstraint activateConstraints:@[
        [bub.topAnchor constraintEqualToAnchor:cv.topAnchor constant:5], [bub.bottomAnchor constraintEqualToAnchor:col.bottomAnchor constant:9],
        [cv.bottomAnchor constraintEqualToAnchor:bub.bottomAnchor constant:5],
        [col.topAnchor constraintEqualToAnchor:bub.topAnchor constant:9],
        [col.leadingAnchor constraintEqualToAnchor:bub.leadingAnchor constant:12], [col.trailingAnchor constraintEqualToAnchor:bub.trailingAnchor constant:-12],
        [bub.widthAnchor constraintLessThanOrEqualToConstant:W * 0.84],
        me ? [bub.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-12] : [bub.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:12],
    ]];
    if ([m[@"actions"] boolValue] && last) [bub.widthAnchor constraintEqualToConstant:W * 0.84].active = YES;
    return c;
}
@end

#pragma mark - Hợp đồng đã soạn

@interface MVHDHistory : UITableViewController
@end

@implementation MVHDHistory
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hợp đồng đã soạn";
    if (self.navigationController.viewControllers.firstObject == self)   // mở thẳng (app Hợp Đồng)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_closeRoot)];
}
- (void)_closeRoot { [self dismissViewControllerAnimated:YES completion:nil]; }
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
    BOOL manual = [v[@"_ov"] count] || [v[@"_ins"] count];
    if ([v[@"_kind"] isEqual:@"claude"]) { manual = NO; gia = @" · ✨ Claude soạn"; }
    c.detailTextLabel.numberOfLines = 2;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@%@\n📄 %@.docx", [e[@"date"] isKindOfClass:NSDate.class] ? [f stringFromDate:e[@"date"]] : @"", gia,
                              manual ? @" · ✍️ sửa tay" : @"", MVHDFileBase(v)];
    c.imageView.image = [UIImage systemImageNamed:@"doc.richtext.fill"];
    c.imageView.tintColor = UIColor.systemBlueColor;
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
    UIAlertAction *edit = [UIAlertAction actionWithTitle:@"✏️ Sửa thông tin (biểu mẫu)" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDForm *f = [MVHDForm new];
        NSMutableDictionary *pv = [e[@"v"] mutableCopy];
        pv[@"_id"] = e[@"id"];                              // lưu đè đúng hợp đồng này
        f.preset = pv;
        [ws.navigationController pushViewController:f animated:YES];
    }];
    UIAlertAction *hand = [UIAlertAction actionWithTitle:@"✍️ Sửa tay nội dung hợp đồng" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDManual *m = [MVHDManual new];
        NSMutableDictionary *pv = [e[@"v"] mutableCopy];
        pv[@"_id"] = e[@"id"];
        m.values = pv;
        [ws.navigationController pushViewController:m animated:YES];
    }];
    UIAlertAction *ren = [UIAlertAction actionWithTitle:@"🏷 Đổi tên file" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableDictionary *pv = [e[@"v"] mutableCopy];
        pv[@"_id"] = e[@"id"];
        MVHDRename(pv, ws, ^(NSDictionary *nv) {
            [ws.tableView reloadData];                     // hợp đồng vừa đổi tên lên đầu danh sách
            [ws tableView:ws.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        });
    }];
    UIAlertAction *del = [UIAlertAction actionWithTitle:@"🗑 Xoá khỏi lịch sử" style:UIAlertActionStyleDestructive handler:^(id _) {
        [MVHDLog() removeObject:e];
        MVHDLogSave();
        [ws.tableView reloadData];
    }];
    if ([e[@"v"][@"_kind"] isEqual:@"claude"]) {                        // hợp đồng Claude soạn: nhắn sửa tiếp
        UIAlertAction *chat = [UIAlertAction actionWithTitle:@"✨ Nhắn Claude sửa tiếp" style:UIAlertActionStyleDefault handler:^(id _) {
            MVHDCompose *c = [MVHDCompose new];
            c.entry = e;
            [ws.navigationController pushViewController:c animated:YES];
        }];
        [MVHDFile actionsFor:path title:e[@"title"] from:self extra:@[ren, chat, del]];
        return;
    }
    [MVHDFile actionsFor:path title:e[@"title"] from:self extra:@[ren, edit, hand, del]];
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

#pragma mark - Màn chính app Hợp Đồng: soạn mới + danh sách đã soạn (lưu trong app)

@interface MVHDHome : MVHDHistory
@end
@implementation MVHDHome
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hợp Đồng";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    self.navigationItem.leftBarButtonItem = nil;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _buildHeader]; }
- (void)_buildHeader {
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    UIButton *(^tile)(NSString *, NSString *, NSArray *, SEL) = ^UIButton *(NSString *t, NSString *sub, NSArray *cols, SEL s) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        NSMutableAttributedString *at = [[NSMutableAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightHeavy], NSForegroundColorAttributeName: UIColor.whiteColor }];
        [at appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:sub] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.5], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.85] }]];
        [b setAttributedTitle:at forState:UIControlStateNormal];
        b.titleLabel.numberOfLines = 3;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(10, 12, 10, 10);
        b.backgroundColor = cols[0];
        b.layer.cornerRadius = 14; b.layer.cornerCurve = kCACornerCurveContinuous;
        [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    UIColor *(^rgb)(int) = ^UIColor *(int h) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1]; };
    NSMutableArray *tiles = [NSMutableArray array];
    if (MVHDAIOn()) [tiles addObject:tile(@"✨ Soạn bằng Claude", @"Gõ / dán / gửi ảnh, Claude viết cả hợp đồng", @[ rgb(0x8A44E0) ], @selector(_claude))];
    [tiles addObject:tile(@"📝 Điền biểu mẫu", @"Từng ô như hiện tại", @[ rgb(0x2672E8) ], @selector(_new))];
    [tiles addObject:tile(@"📄 Mẫu của tôi", @"Tải mẫu Word riêng lên", @[ rgb(0x149A85) ], @selector(_tpl))];
    [tiles addObject:tile(@"📋 Từ tin đã chép", @"Dùng nội dung vừa copy", @[ rgb(0xC47320) ], @selector(_clip))];
    UIStackView *grid = [UIStackView new];
    grid.axis = UILayoutConstraintAxisVertical; grid.spacing = 10;
    for (NSUInteger i = 0; i < tiles.count; i += 2) {
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:[tiles subarrayWithRange:NSMakeRange(i, MIN((NSUInteger)2, tiles.count - i))]];
        row.distribution = UIStackViewDistributionFillEqually; row.spacing = 10;
        [row.heightAnchor constraintEqualToConstant:74].active = YES;
        [grid addArrangedSubview:row];
    }
    NSUInteger rows = (tiles.count + 1) / 2;
    CGFloat h = rows * 74 + (rows - 1) * 10;
    grid.frame = CGRectMake(20, 8, W - 40, h);
    grid.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *hv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, h + 18)];
    [hv addSubview:grid];
    self.tableView.tableHeaderView = hv;
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"Đã soạn · lưu trong app (%lu)", (unsigned long)MVHDLog().count];
}
- (void)_claude { [self.navigationController pushViewController:[MVHDCompose new] animated:YES]; }
- (void)_new {
    MVHDForm *f = [MVHDForm new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:f];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)_tpl { [self.navigationController pushViewController:[MVHDTemplates new] animated:YES]; }
- (void)_clip {
    NSString *t = UIPasteboard.generalPasteboard.string ?: @"";
    if (MVHDAIOn()) { MVHDCompose *c = [MVHDCompose new]; c.startText = t; [self.navigationController pushViewController:c animated:YES]; }
    else [MVHopDong presentWithText:t from:self];
}
@end

#pragma mark - Chọn ảnh từ lịch sử CopyHTPN (ảnh vừa chép, vd CCCD khách gửi qua Zalo)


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

@interface MVHDQuick : UIViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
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
        f.keyboardType = kb == 1 ? UIKeyboardTypeNumbersAndPunctuation : kb == 2 ? UIKeyboardTypeNumbersAndPunctuation : UIKeyboardTypeDefault;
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
        MVHDBtn(@"✨ Soạn full bằng Claude (theo mẫu của tôi)", self, @selector(_claudeFull), NO, 0),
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
- (void)_claudeFull {
    MVHDCompose *c = [MVHDCompose new];
    c.startText = _text[0].text.length ? _text[0].text : self.item.text;
    [self.navigationController pushViewController:c animated:YES];
}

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
        @"{\"a_ten\",\"a_ns\",\"a_cccd\",\"a_noicap\",\"a_hktt\",\"a_sdt\",\"b_ten\",\"b_ns\",\"b_cccd\",\"b_noicap\",\"b_hktt\",\"b_sdt\","
        @"\"dia_chi\",\"dien_tich\",\"muc_dich\",\"noi_that\":[{\"ten\",\"sl\",\"tt\"}],\"ngay_ky\",\"ngay_giao\",\"tu_ngay\",\"so_thang\","
        @"\"gia\",\"thang_dong\",\"thang_coc\",\"coc\",\"boi_thuong\",\"han_tt\",\"pay\",\"chu_tk\",\"ngan_hang\",\"so_tk\",\"chi_nhanh\",\"thoa_thuan\"}\n"
        @"Quy tắc: họ tên IN HOA có dấu; ngày dd/mm/yyyy; số CCCD chỉ chữ số; a_noicap/b_noicap = nơi cấp ghi trên thẻ (kèm \", ngày cấp dd/mm/yyyy\" nếu đọc được); "
        @"*_hktt = nơi thường trú; *_sdt = số điện thoại; noi_that.tt = tình trạng đồ nếu có; gia/coc/boi_thuong = số đồng chỉ chữ số (vd 10500000); so_thang/thang_dong/thang_coc/han_tt = số; "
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
        NSString *tt = [t[@"tt"] isKindOfClass:NSString.class] ? t[@"tt"] : @"";
        [lines addObject:[NSString stringWithFormat:@"%@ | %@ | %@", t[@"ten"], [t[@"sl"] description].length ? [t[@"sl"] description] : @"1", tt]];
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
    [a addAction:[UIAlertAction actionWithTitle:@"Xem trước" style:UIAlertActionStyleDefault handler:^(id _) {
        MVHDForm *f = [MVHDForm new];                                            // xem trước; chạm chỗ điền → về biểu mẫu sửa
        f.item = self.item;
        f.preset = v;
        [f loadViewIfNeeded];
        [self.navigationController pushViewController:f animated:NO];
        [f _preview];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.preferredAction = a.actions[1];
    [self presentViewController:a animated:YES completion:nil];
}

@end

@implementation MVHopDong
+ (void)_presentRoot:(UIViewController *)root from:(UIViewController *)vc {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    UIViewController *top = vc;
    while (top.presentedViewController) top = top.presentedViewController;
    [top presentViewController:nav animated:YES completion:nil];
}
+ (void)presentHistoryFrom:(UIViewController *)vc { [self _presentRoot:[MVHDHistory new] from:vc]; }
+ (UIViewController *)homeController {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MVHDHome new]];
    nav.navigationBar.prefersLargeTitles = YES;
    return nav;
}
+ (void)presentWithText:(NSString *)text from:(UIViewController *)vc {
    MVItem *it = nil;
    if (text.length) { it = [MVItem new]; it.text = text; }
    [self presentForItem:it from:vc];
}
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)vc {
    if (!MVHDAIOn()) {                                               // AI tắt: vào thẳng biểu mẫu điền tay
        MVHDForm *f = [MVHDForm new];
        f.item = (item.type == MVItemTypeImage) ? nil : item;
        [self _presentRoot:f from:vc];
        return;
    }
    MVHDQuick *q = [MVHDQuick new];                                  // mặc định: màn nhanh (ảnh + nội dung -> Claude điền)
    q.item = (item.type == MVItemTypeImage) ? nil : item;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:q];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    UIViewController *top = vc;
    while (top.presentedViewController) top = top.presentedViewController;
    [top presentViewController:nav animated:YES completion:nil];
}
@end
