#import "MVAutoSort.h"
#import "MVStore.h"

#include "MVAutoSortData.inc"

static BOOL gAutoOn = NO;
static NSInteger gAutoMin = 85;
static NSString *gLastAutoFolder; static NSDate *gLastAutoAt;

// "Chung cư Ellipse, 110 Trần Phú" -> " chung cu ellipse 110 tran phu "
static NSString *MVASFold(NSString *s) {
    if (!s.length) return @" ";
    NSMutableString *m = [[s lowercaseString] mutableCopy];
    [m replaceOccurrencesOfString:@"đ" withString:@"d" options:0 range:NSMakeRange(0, m.length)];
    NSString *f = [m stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"[^a-z0-9/]+" options:0 error:nil];
    f = [re stringByReplacingMatchesInString:f options:0 range:NSMakeRange(0, f.length) withTemplate:@" "];
    return [NSString stringWithFormat:@" %@ ", [f stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
}

#pragma mark - Chung cư

// Tên dự án trùng tên khu (Mỗ Lao, Dương Nội…): chỉ tính là chung cư khi tin có chữ chung cư / căn hộ
static NSSet *MVASGenericProjects(void) {
    static NSSet *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [NSSet setWithArray:@[@"Mỗ Lao", @"Văn Quán", @"Văn Khê", @"Ngô Thì Nhậm", @"Xa La", @"Mậu Lương", @"Đa Sỹ",
        @"Thanh Hà", @"Yên Nghĩa", @"Văn Phú", @"Vạn Phúc", @"Hà Cầu", @"Phùng Hưng", @"Tô Hiệu", @"Quang Trung", @"Trần Phú",
        @"Nguyễn Trãi", @"Hà Trì", @"La Khê", @"Kiến Hưng", @"Dương Nội", @"Viện 103", @"Phú Thịnh", @"Nam Xa La"]]; });
    return s;
}

static NSArray *MVASSortedProjects(void) {
    static NSArray *a; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSMutableArray *rows = [NSMutableArray array];
        [MVASProjects() enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSArray *syns, BOOL *stop) {
            NSMutableArray *f = [NSMutableArray array];
            for (NSString *s in syns) [f addObject:MVASFold(s)];
            [rows addObject:@[k, f]];
        }];
        [rows sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) {
            NSUInteger a1 = [x[0] length], b1 = [y[0] length];
            return a1 > b1 ? NSOrderedAscending : a1 < b1 ? NSOrderedDescending : NSOrderedSame;
        }];
        a = rows;
    });
    return a;
}

static NSString *MVASProject(NSString *t, NSString **matched) {
    if ([t rangeOfString:@" roman "].location != NSNotFound) { *matched = @"roman"; return @"Roman Plaza"; }
    if ([t rangeOfString:@" kepler "].location != NSNotFound) { *matched = @"kepler"; return @"Kepler Land"; }
    if ([t rangeOfString:@" tsq "].location != NSNotFound) { *matched = @"tsq"; return @"TSQ Euroland"; }
    if ([t rangeOfString:@" usilk "].location != NSNotFound || [t rangeOfString:@" u silk "].location != NSNotFound) { *matched = @"usilk"; return @"Usilk City"; }
    for (NSArray *row in MVASSortedProjects()) {
        for (NSString *syn in row[1]) {
            if ([t rangeOfString:syn].location != NSNotFound) {
                *matched = [syn stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                return row[0];
            }
        }
    }
    return nil;
}

static NSArray<NSString *> *MVASProjectAreaList(NSString *project) {
    NSString *area = MVASProjectAreas()[project];
    NSMutableArray *out = [NSMutableArray array];
    if (area) for (NSString *p in [area componentsSeparatedByString:@","]) {
        NSString *x = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length && ![x isEqualToString:@"Hà Đông"]) [out addObject:x];
    }
    NSString *np = MVASFold(project);
    // Toà thuộc KĐT Văn Khê dù script ghi khu "Tố Hữu" (thư mục của bạn là "Văn Khê")
    if ([np rangeOfString:@" pride "].location != NSNotFound || [np rangeOfString:@" landmark "].location != NSNotFound) [out insertObject:@"Văn Khê" atIndex:0];
    for (NSString *a in @[@"Xa La", @"Dương Nội", @"Văn Quán", @"Văn Khê", @"Mỗ Lao", @"Vạn Phúc", @"Văn Phú", @"Phú Lãm", @"Yên Nghĩa",
                          @"Kiến Hưng", @"Thanh Hà", @"An Hưng", @"Tố Hữu", @"Quang Trung", @"Trung Văn"])
        if ([np rangeOfString:MVASFold(a)].location != NSNotFound && ![out containsObject:a]) [out addObject:a];
    [out addObject:project];
    return out;
}

#pragma mark - Nguyên căn

static NSArray *MVASLocFolded(void) {
    static NSArray *a; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSMutableArray *rows = [NSMutableArray array];
        for (NSArray *r in MVASLocations()) {
            NSMutableArray *f = [NSMutableArray array];
            for (NSString *s in r[2]) [f addObject:MVASFold(s)];
            [rows addObject:@[r[0], r[1], f]];
        }
        a = rows;
    });
    return a;
}

// Như findBestLocation của script NC: vị trí xuất hiện sớm nhất, cùng chỗ thì cụm dài hơn
static NSString *MVASBestLoc(NSString *seg) {
    NSString *best = nil; NSUInteger bi = NSNotFound, bl = 0; NSInteger bd = 9;
    for (NSArray *r in MVASLocFolded()) {
        for (NSString *syn in r[2]) {
            NSUInteger i = [seg rangeOfString:syn].location;
            if (i == NSNotFound) continue;
            NSInteger d = [r[1] integerValue];
            if (!best || i < bi || (i == bi && syn.length > bl) || (i == bi && syn.length == bl && d < bd)) {
                best = r[0]; bi = i; bl = syn.length; bd = d;
            }
        }
    }
    return best;
}

static NSString *MVASDropNear(NSString *line) {     // bỏ các vế "gần / sát / cạnh / cách…" (chỉ là mốc lân cận)
    NSMutableArray *keep = [NSMutableArray array];
    for (NSString *part in [line componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;|"]]) {
        NSString *f = MVASFold(part);
        BOOL near = NO;
        for (NSString *k in @[@" gan ", @" sat ", @" canh ", @" ngay gan ", @" ke ben ", @" doi dien ", @" cach "])
            if ([f hasPrefix:k]) { near = YES; break; }
        if (!near) {
            NSRange r = [f rangeOfString:@" gan "];          // "nhà Văn Quán gần Aeon" -> bỏ đoạn sau "gần"
            [keep addObject:r.location != NSNotFound ? [f substringToIndex:r.location + 1] : f];
        }
    }
    return [keep componentsJoinedByString:@" , "];
}

static NSString *MVASLocation(NSString *raw) {
    NSString *t = MVASFold(raw);
    NSRegularExpression *(^R)(NSString *) = ^(NSString *p) { return [NSRegularExpression regularExpressionWithPattern:p options:0 error:nil]; };
    NSTextCheckingResult *m;
    if ([R(@" (khu )?dau gia da sy | da sy (khu )?dau gia ") firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) return @"Đa Sỹ";
    if ((m = [R(@" to ?(1[0-5]|[1-9]) da sy | da sy to ?(1[0-5]|[1-9]) ") firstMatchInString:t options:0 range:NSMakeRange(0, t.length)])) return @"Đa Sỹ";
    if ([t rangeOfString:@" yen phuc "].location != NSNotFound) return @"Yên Phúc Phúc La";
    if ([t rangeOfString:@" mau luong "].location != NSNotFound && ([t rangeOfString:@" hang be "].location != NSNotFound || [t rangeOfString:@" dau gia "].location != NSNotFound || [R(@" to ?[0-9]{1,3} mau luong | mau luong to ?[0-9]{1,3} ") firstMatchInString:t options:0 range:NSMakeRange(0, t.length)])) return @"Mậu Lương";
    if ([t rangeOfString:@" galaxy "].location != NSNotFound) return @"Galaxy Vạn Phúc";
    if ((m = [R(@" cau do ([1-5]) ") firstMatchInString:t options:0 range:NSMakeRange(0, t.length)])) return [@"Cầu Đơ " stringByAppendingString:[t substringWithRange:[m rangeAtIndex:1]]];

    NSArray *lines = [raw componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    // 1) địa chỉ ngay sau "ngõ/ngách + số"
    for (NSString *line in lines) {
        NSString *f = MVASFold(line);
        NSTextCheckingResult *a = [R(@" (ngo|ngach|hem) [0-9]+[a-z]? ([^,;]+)") firstMatchInString:f options:0 range:NSMakeRange(0, f.length)];
        if (a) {
            NSString *loc = MVASBestLoc([NSString stringWithFormat:@" %@ ", [f substringWithRange:[a rangeAtIndex:2]]]);
            if (loc) return loc;
        }
    }
    // 2) dòng "Cho thuê nhà…"
    for (NSString *line in lines) {
        NSString *f = MVASFold(line);
        if ([f rangeOfString:@" cho thue "].location == NSNotFound && [f rangeOfString:@" nguyen can "].location == NSNotFound) continue;
        NSString *loc = MVASBestLoc([NSString stringWithFormat:@" %@ ", MVASDropNear(line)]);
        if (loc) return loc;
        break;
    }
    // 3) toàn văn, bỏ dòng liên hệ và các vế "gần…"
    NSMutableString *all = [NSMutableString string];
    for (NSString *line in lines) {
        NSString *f = MVASFold(line);
        BOOL contact = NO;
        for (NSString *k in @[@" lien he ", @" dau nguon ", @" hotline ", @" zalo ", @" call ", @" sdt ", @" dien thoai ", @" nguon "])
            if ([f rangeOfString:k].location != NSNotFound) { contact = YES; break; }
        if (!contact) [all appendFormat:@" %@ ,", MVASDropNear(line)];
    }
    return MVASBestLoc([all stringByAppendingString:@" "]);
}

// Phố / khu nhỏ -> khu lớn hơn (để tìm thư mục)
static NSArray<NSString *> *MVASParents(NSString *loc) {
    static NSDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = @{
        @"Chiến Thắng": @"Văn Quán", @"Trần Phú": @"Văn Quán", @"Đường 19/5": @"Văn Quán", @"Bạch Thái Bưởi": @"Văn Quán",
        @"Lương Ngọc Quyến": @"Văn Quán", @"Nguyễn Khuyến": @"Văn Quán", @"KĐT Văn Quán": @"Văn Quán",
        @"Thanh Bình": @"Mỗ Lao", @"Nguyễn Văn Lộc": @"Mỗ Lao", @"Hoàng Thành Mỗ Lao": @"Mỗ Lao", @"Mộ Lao": @"Mỗ Lao", @"KĐT Mỗ Lao": @"Mỗ Lao",
        @"KĐT Văn Phú": @"Văn Phú", @"KĐT Văn Khê": @"Văn Khê", @"KĐT Dương Nội": @"Dương Nội", @"KĐT Mậu Lương": @"Mậu Lương",
        @"Hàng Bè Mậu Lương": @"Mậu Lương", @"Tô Hiệu": @"Hà Cầu", @"Cầu Đơ": @"Hà Cầu",
        @"Ngô Thì Sỹ": @"Vạn Phúc", @"Galaxy Vạn Phúc": @"Vạn Phúc", @"Himlam Vạn Phúc": @"Vạn Phúc", @"Simco Vạn Phúc": @"Vạn Phúc",
        @"Cầu Am": @"Vạn Phúc", @"Cầu Am Vạn Phúc": @"Vạn Phúc",
        @"Ngô Gia Tự - Ngô Thì Nhậm": @"Ngô Thì Nhậm", @"Ngô Gia Tự": @"Ngô Thì Nhậm",
        @"Đại Linh Trung Văn": @"Trung Văn", @"Phùng Khoang": @"Trung Văn",
        @"Xốm": @"Xốm Ba La", @"Ba La": @"Xốm Ba La", @"Yên Xá": @"Tổng cục 5",
        @"DV 27 Dương Nội": @"DV 27-28 Dương Nội", @"DV 28 Dương Nội": @"DV 27-28 Dương Nội",
        @"Khu A Yên Nghĩa": @"Yên Nghĩa", @"Khu B Yên Nghĩa": @"Yên Nghĩa", @"Khu C Yên Nghĩa": @"Yên Nghĩa",
        @"Phan Đình Giót": @"La Khê",
    }; });
    NSMutableArray *out = [NSMutableArray arrayWithObject:loc];
    NSString *p = d[loc];
    if (!p && [loc hasPrefix:@"Cầu Đơ"]) p = @"Hà Cầu";
    if (p) { [out addObject:p]; if (d[p]) [out addObject:d[p]]; }
    return out;
}

#pragma mark - Thư mục

static NSString *MVASCore(NSString *folderName) {    // "CC Mỗ Lao" -> " mo lao ", "KĐT - Văn Phú" -> " van phu "
    NSString *f = MVASFold(folderName);
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSString *p in @[@" cc ", @" kdt ", @" mp ", @" chung cu ", @" nc ", @" khu do thi ", @" mat pho "]) {
            if ([f hasPrefix:p] && f.length > p.length) { f = [@" " stringByAppendingString:[f substringFromIndex:p.length]]; changed = YES; }
        }
    }
    return f;
}

static MVFolder *MVASGroup(BOOL cc) {
    for (MVFolder *f in [MVStore shared].folders) {
        if (f.parentID) continue;
        NSString *n = MVASFold(f.name);
        if ([n rangeOfString:cc ? @" chung cu " : @" nguyen can "].location != NSNotFound) return f;
    }
    return nil;
}

// Thư mục con khớp nhất với 1 trong các tên (theo thứ tự ưu tiên). level: 3 trùng, 2 tên dài hơn chứa thư mục, 1 thư mục chứa tên
static MVFolder *MVASMatchFolder(MVFolder *group, NSArray<NSString *> *names, NSInteger *levelOut, NSInteger *rankOut) {
    if (!group) return nil;
    NSMutableArray *kids = [NSMutableArray array];
    for (MVFolder *f in [MVStore shared].folders) if ([f.parentID isEqualToString:group.uid]) [kids addObject:f];
    MVFolder *best = nil; NSInteger bestLv = 0, bestRank = 99; NSUInteger bestLen = 0;
    for (NSUInteger r = 0; r < names.count; r++) {
        NSString *c = MVASFold(names[r]);
        NSInteger contained = 0;                 // "La Khê" nằm trong cả "Nam La Khê", "Giếng Sen La Khê"… -> không đoán
        for (MVFolder *k in kids) if ([MVASCore(k.name) rangeOfString:c].location != NSNotFound && ![MVASCore(k.name) isEqualToString:c]) contained++;
        for (MVFolder *k in kids) {
            NSString *core = MVASCore(k.name);
            if (core.length < 3) continue;
            NSInteger lv = [c isEqualToString:core] ? 3 : [c rangeOfString:core].location != NSNotFound ? 2 : [core rangeOfString:c].location != NSNotFound ? 1 : 0;
            if (!lv || (lv == 1 && contained > 1)) continue;
            if (lv > bestLv || (lv == bestLv && (NSInteger)r < bestRank) || (lv == bestLv && (NSInteger)r == bestRank && core.length > bestLen)) {
                best = k; bestLv = lv; bestRank = r; bestLen = core.length;
            }
        }
        if (bestLv == 3) break;
    }
    if (levelOut) *levelOut = bestLv;
    if (rankOut) *rankOut = bestRank;
    return best;
}

@implementation MVAutoSort

+ (void)setAutoEnabled:(BOOL)on threshold:(NSInteger)threshold { gAutoOn = on; gAutoMin = MAX(50, MIN(threshold, 100)); }

static NSDictionary *gFolderKW;

+ (void)setFolderKeywords:(NSDictionary *)map { gFolderKW = [map isKindOfClass:NSDictionary.class] ? map : @{}; }

+ (NSArray<NSString *> *)keywordsForFolder:(MVFolder *)f {
    NSArray *a = f.uid ? gFolderKW[f.uid] : nil;
    return [a isKindOfClass:NSArray.class] ? a : @[];
}

+ (void)saveKeywords:(NSArray<NSString *> *)words forFolder:(MVFolder *)f {
    if (!f.uid) return;
    NSMutableDictionary *m = [gFolderKW ?: @{} mutableCopy];
    if (words.count) m[f.uid] = words; else [m removeObjectForKey:f.uid];
    gFolderKW = m;
    [[MVStore shared] setSharedPref:@"folderKeywords" value:m];
}

+ (NSArray<NSDictionary *> *)suggestionsFor:(MVItem *)item limit:(NSUInteger)limit {
    if (item.type == MVItemTypeImage || !item.text.length) return @[];
    NSString *t = MVASFold(item.text);
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    MVStore *st = [MVStore shared];
    // 1) từ khoá riêng của thư mục (ưu tiên cao nhất)
    for (NSString *uid in gFolderKW) {
        MVFolder *f = [st folderWithID:uid];
        if (!f) continue;
        NSString *hit = nil; NSUInteger hits = 0;
        for (NSString *w in gFolderKW[uid]) {
            if (![w isKindOfClass:NSString.class]) continue;
            NSString *fw = MVASFold(w);
            if (fw.length < 3) continue;
            if ([t rangeOfString:fw].location != NSNotFound) { hits++; if (!hit) hit = w; }
        }
        if (!hits) continue;
        [out addObject:@{ @"folder": f, @"score": @(MIN(99, 90 + (NSInteger)hits * 3)),
                          @"why": [NSString stringWithFormat:@"từ khoá riêng \"%@\"%@", hit, hits > 1 ? [NSString stringWithFormat:@" +%lu", (unsigned long)hits - 1] : @""] }];
        [seen addObject:uid];
    }
    // 2) nhận diện chung cư / nguyên căn theo bộ từ khoá có sẵn (chỉ khi khớp được thư mục con)
    NSDictionary *s = [self suggestionFor:item];
    MVFolder *f = s[@"folder"];
    if (f && ![seen containsObject:f.uid]) { [out addObject:@{ @"folder": f, @"score": s[@"score"], @"why": s[@"why"] ?: @"" }]; [seen addObject:f.uid]; }
    // 3) tên thư mục con xuất hiện ngay trong tin
    for (MVFolder *top in [st childrenOfFolder:nil]) for (MVFolder *c in [st childrenOfFolder:top]) {
        if ([seen containsObject:c.uid]) continue;
        NSString *core = MVASCore(c.name);                   // đã có dấu cách 2 đầu
        if ([core stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length < 4) continue;
        if ([t rangeOfString:core].location == NSNotFound) continue;
        [out addObject:@{ @"folder": c, @"score": @70, @"why": [NSString stringWithFormat:@"tin có chữ \"%@\"", c.name] }];
        [seen addObject:c.uid];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"score"] compare:a[@"score"]]; }];
    if (out.count > limit) [out removeObjectsInRange:NSMakeRange(limit, out.count - limit)];
    return out;
}

+ (NSString *)hashtagsFor:(NSString *)raw {
    if (raw.length < 8) return @"";
    NSString *t = MVASFold(raw);
    NSInteger ccCue = 0, ncCue = 0;
    for (NSString *k in @[@" chung cu ", @" can ho ", @" cc ", @" ccmn ", @" toa ", @" studio ", @" duplex "]) if ([t rangeOfString:k].location != NSNotFound) ccCue++;
    for (NSString *k in @[@" nguyen can ", @" nha rieng ", @" lien ke ", @" mat pho ", @" ngo ", @" nha dan ", @" biet thu ", @" shophouse "]) if ([t rangeOfString:k].location != NSNotFound) ncCue++;
    NSString *matched = nil;
    NSString *project = MVASProject(t, &matched);
    BOOL strongProject = project && (![MVASGenericProjects() containsObject:project] || ccCue > 0);
    BOOL isCC = strongProject ? (ncCue < 2 || ccCue > 0) : (ccCue > ncCue);
    NSString *(^tag)(NSString *) = ^NSString *(NSString *x) {
        NSString *f = [MVASFold(x) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        f = [[f componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@""];
        return f.length ? [@"#" stringByAppendingString:f] : nil;
    };
    NSMutableArray *tags = [NSMutableArray arrayWithObject:@"#chothue"];
    [tags addObject:isCC ? @"#chungcu" : @"#nguyencan"];
    NSString *place = strongProject && isCC ? project : MVASLocation(raw);
    NSString *pt = place ? tag(place) : nil;
    if (pt) [tags addObject:pt];
    if (strongProject && isCC) { NSString *area = MVASProjectAreaList(project).firstObject; NSString *at = area ? tag(area) : nil; if (at && ![tags containsObject:at]) [tags addObject:at]; }
    if (![tags containsObject:@"#hadong"]) [tags addObject:@"#hadong"];
    // giá: "7tr", "11 triệu" -> #7tr
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@" (\\d{1,3}(?:[.,]\\d)?) ?(tr|trieu) " options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (m) [tags addObject:[NSString stringWithFormat:@"#%@tr", [[t substringWithRange:[m rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"," withString:@"."]]];
    // bỏ hashtag đã có sẵn trong bài
    NSMutableArray *out = [NSMutableArray array];
    NSString *low = raw.lowercaseString;
    for (NSString *x in tags) if ([low rangeOfString:x].location == NSNotFound && ![out containsObject:x]) [out addObject:x];
    return [out componentsJoinedByString:@" "];
}

+ (NSDictionary *)suggestionFor:(MVItem *)item {
    if (item.type == MVItemTypeImage || item.text.length < 8) return nil;
    NSString *raw = item.text;
    NSString *t = MVASFold(raw);

    NSInteger ccCue = 0, ncCue = 0;
    for (NSString *k in @[@" chung cu ", @" can ho ", @" cc ", @" ccmn ", @" toa ", @" studio ", @" duplex ", @" penthouse "]) if ([t rangeOfString:k].location != NSNotFound) ccCue++;
    for (NSString *k in @[@" nguyen can ", @" nha rieng ", @" lien ke ", @" mat pho ", @" o to do ", @" ngo ", @" nha dan ", @" biet thu ", @" shophouse ", @" mbkd "]) if ([t rangeOfString:k].location != NSNotFound) ncCue++;
    if ([[NSRegularExpression regularExpressionWithPattern:@" [1-9] ?(tang|t) " options:0 error:nil] firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) ncCue++;
    if ([t rangeOfString:@" cho thue nha "].location != NSNotFound && [t rangeOfString:@" cho thue nha chung cu "].location == NSNotFound) ncCue++;

    NSString *matched = nil;
    NSString *project = MVASProject(t, &matched);
    BOOL strongProject = project && (![MVASGenericProjects() containsObject:project] || ccCue > 0);
    BOOL isCC = strongProject ? (ncCue < 2 || ccCue > 0) : (ccCue > ncCue);

    NSMutableDictionary *s = [NSMutableDictionary dictionary];
    NSArray<NSString *> *names; NSString *why; NSInteger base;
    if (isCC) {
        MVFolder *g = MVASGroup(YES);
        if (!g) return nil;
        s[@"group"] = g; s[@"type"] = @"CC";
        if (strongProject) {
            names = MVASProjectAreaList(project);
            s[@"key"] = project;
            why = [NSString stringWithFormat:@"chung cư \"%@\" → %@", matched, project];
            base = 96;
        } else {
            NSString *loc = MVASLocation(raw);
            names = loc ? MVASParents(loc) : @[];
            s[@"key"] = loc ?: @"?";
            why = loc ? [NSString stringWithFormat:@"có chữ chung cư/căn hộ, khu %@", loc] : @"có chữ chung cư/căn hộ nhưng không thấy tên toà";
            base = 80;
        }
    } else {
        MVFolder *g = MVASGroup(NO);
        if (!g) return nil;
        s[@"group"] = g; s[@"type"] = @"NC";
        NSString *loc = MVASLocation(raw);
        names = loc ? MVASParents(loc) : @[];
        s[@"key"] = loc ?: @"?";
        why = loc ? [NSString stringWithFormat:@"nguyên căn, khu %@", loc] : @"nguyên căn nhưng không thấy tên phố/khu";
        base = ncCue > 0 ? 93 : 82;
    }
    NSInteger lv = 0, rank = 0;
    MVFolder *f = MVASMatchFolder(s[@"group"], names, &lv, &rank);
    NSInteger score;
    if (f) {
        score = base - (lv == 3 ? 0 : lv == 2 ? 6 : 18) - MIN(rank, 2) * 3;
        s[@"folder"] = f;
    } else {
        score = MIN(base, 60) - 10;
        why = [why stringByAppendingString:@" (chưa có thư mục khớp)"];
    }
    s[@"score"] = @(MAX(0, MIN(score, 99)));
    s[@"why"] = why;
    return s;
}

+ (NSArray<MVItem *> *)moveItem:(MVItem *)item toFolder:(MVFolder *)folder {
    MVStore *st = [MVStore shared];
    NSMutableArray *moved = [NSMutableArray arrayWithObject:item];
    // tin ảnh chép ngay sau tin chữ (trong 10 phút) đi cùng
    MVItem *next = nil;
    for (MVItem *i in st.items) {
        if (i == item || i.isFavorite || i.type != MVItemTypeImage) continue;
        NSTimeInterval d = [i.date timeIntervalSinceDate:item.date];
        if (d <= 0 || d > 600) continue;
        if (!next || [i.date compare:next.date] == NSOrderedAscending) next = i;
    }
    if (next) {   // không có tin chữ nào khác chen giữa
        for (MVItem *i in st.items) {
            if (i == item || i.type == MVItemTypeImage) continue;
            if ([i.date compare:item.date] == NSOrderedDescending && [i.date compare:next.date] == NSOrderedAscending) { next = nil; break; }
        }
    }
    [st moveItem:item toFolder:folder];
    if (next) {
        [st moveItem:next toFolder:folder];
        next.favoritedAt = [item.favoritedAt dateByAddingTimeInterval:0.001];
        [moved addObject:next];
    }
    return moved;
}

+ (void)itemCaptured:(MVItem *)item {
    if (!gAutoOn || !item) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        MVStore *st = [MVStore shared];
        if (item.isFavorite) return;
        if (item.type == MVItemTypeImage) {        // ảnh ngay sau tin vừa tự xếp -> cùng thư mục
            if (gLastAutoFolder && gLastAutoAt && -[gLastAutoAt timeIntervalSinceNow] < 120) {
                MVFolder *f = [st folderWithID:gLastAutoFolder];
                if (f) [st moveItem:item toFolder:f];
            }
            gLastAutoFolder = nil;
            return;
        }
        gLastAutoFolder = nil;
        NSDictionary *s = [self suggestionFor:item];
        MVFolder *f = s[@"folder"];
        if (!f || [s[@"score"] integerValue] < gAutoMin) return;
        [st moveItem:item toFolder:f];
        gLastAutoFolder = f.uid; gLastAutoAt = [NSDate date];
    });
}

@end

#pragma mark - Bảng gợi ý

@interface MVAutoSortController ()
@property (nonatomic, strong) NSArray<NSDictionary *> *rows;   // { item, sug, done }
@end

@implementation MVAutoSortController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) self.title = @"Tự xếp vào thư mục";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Gom hết" style:UIBarButtonItemStyleDone target:self action:@selector(_moveAll)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 70;
    [self _load];
}

- (void)_load {
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *items = [[MVStore shared].items sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return [b.date compare:a.date]; }];
    for (MVItem *i in items) {
        if (i.isFavorite || i.type == MVItemTypeImage) continue;
        NSDictionary *s = [MVAutoSort suggestionFor:i];
        if (!s) continue;
        [rows addObject:[@{ @"item": i, @"sug": s } mutableCopy]];
        if (rows.count >= 200) break;
    }
    self.rows = rows;
    [self.tableView reloadData];
}

- (NSInteger)_sureCount {
    NSInteger n = 0;
    for (NSDictionary *r in self.rows) if (!r[@"done"] && r[@"sug"][@"folder"] && [r[@"sug"][@"score"] integerValue] >= gAutoMin) n++;
    return n;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"%lu tin trong Lịch sử · %ld tin chắc chắn (≥ %ld%%)", (unsigned long)self.rows.count, (long)[self _sureCount], (long)gAutoMin];
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return @"Chạm một tin để chuyển vào thư mục gợi ý (tin ảnh ngay sau đi cùng). Giữ lâu để chọn thư mục khác. \"Gom hết\" chỉ chuyển các tin chắc chắn.";
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"r"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"r"];
    NSDictionary *r = self.rows[ip.row];
    MVItem *i = r[@"item"]; NSDictionary *s = r[@"sug"];
    NSString *first = i.title.length ? i.title : i.text;
    for (NSString *line in [first componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) { first = x; break; }
    }
    c.textLabel.text = first;
    c.textLabel.numberOfLines = 2;
    c.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    MVFolder *f = s[@"folder"];
    NSInteger sc = [s[@"score"] integerValue];
    NSString *dest = f ? f.name : [s[@"group"] name];
    NSString *head = r[@"done"] ? [NSString stringWithFormat:@"✅ Đã chuyển → %@", r[@"done"]]
                                : [NSString stringWithFormat:@"%@ → %@ · %ld%%", [s[@"type"] isEqualToString:@"CC"] ? @"🏢" : @"🏠", dest, (long)sc];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", head, s[@"why"]];
    c.detailTextLabel.numberOfLines = 3;
    c.detailTextLabel.textColor = r[@"done"] ? UIColor.systemGreenColor : (f && sc >= gAutoMin) ? UIColor.systemTealColor : f ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
    return c;
}

- (void)_move:(NSMutableDictionary *)r to:(MVFolder *)f {
    if (!f || r[@"done"]) return;
    [MVAutoSort moveItem:r[@"item"] toFolder:f];
    r[@"done"] = f.name;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSMutableDictionary *r = (NSMutableDictionary *)self.rows[ip.row];
    MVFolder *f = r[@"sug"][@"folder"];
    if (!f) { [self _pickFolderFor:r at:ip]; return; }
    [self _move:r to:f];
    [tv reloadData];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)p {
    __weak typeof(self) ws = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *s) {
        return [ws _folderMenuFor:(NSMutableDictionary *)ws.rows[ip.row]];
    }];
}

- (UIMenu *)_folderMenuFor:(NSMutableDictionary *)r {
    __weak typeof(self) ws = self;
    MVStore *st = [MVStore shared];
    NSMutableArray *groups = [NSMutableArray array];
    for (MVFolder *g in st.folders) {
        if (g.parentID || [st isFolderLocked:g]) continue;
        NSMutableArray *acts = [NSMutableArray array];
        for (MVFolder *k in st.folders) {
            if (![k.parentID isEqualToString:g.uid]) continue;
            [acts addObject:[UIAction actionWithTitle:k.name image:nil identifier:nil handler:^(id _) { [ws _move:r to:k]; [ws.tableView reloadData]; }]];
        }
        if (!acts.count) [acts addObject:[UIAction actionWithTitle:g.name image:nil identifier:nil handler:^(id _) { [ws _move:r to:g]; [ws.tableView reloadData]; }]];
        [groups addObject:[UIMenu menuWithTitle:g.name image:[UIImage systemImageNamed:@"folder"] identifier:nil options:0 children:acts]];
    }
    return [UIMenu menuWithTitle:@"Chuyển vào thư mục" children:groups];
}

- (void)_pickFolderFor:(NSMutableDictionary *)r at:(NSIndexPath *)ip {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Chưa có thư mục khớp" message:@"Giữ lâu vào tin để chọn thư mục bằng tay." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_moveAll {
    NSInteger n = 0;
    for (NSMutableDictionary *r in self.rows) {
        MVFolder *f = r[@"sug"][@"folder"];
        if (r[@"done"] || !f || [r[@"sug"][@"score"] integerValue] < gAutoMin) continue;
        [self _move:r to:f]; n++;
    }
    [self.tableView reloadData];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Đã gom %ld tin", (long)n]
                                                               message:@"Các tin chưa chắc chắn vẫn ở lại để bạn chọn." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
