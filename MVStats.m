#import "MVStats.h"
#import "MVStore.h"
#import "MVKhach.h"

static NSString *STBytes(unsigned long long b) {
    return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile];
}

// Thanh chia phần dung lượng
@interface STBar : UIView
@property (nonatomic, copy) NSArray<NSArray *> *parts;   // [[NSNumber bytes, UIColor]]
@end
@implementation STBar
- (void)drawRect:(CGRect)r {
    CGRect b = self.bounds;
    [[UIBezierPath bezierPathWithRoundedRect:b cornerRadius:b.size.height / 2] addClip];
    [UIColor.tertiarySystemFillColor setFill]; UIRectFill(b);
    double total = 0;
    for (NSArray *p in self.parts) total += [p[0] doubleValue];
    if (total <= 0) return;
    CGFloat x = 0;
    for (NSArray *p in self.parts) {
        CGFloat w = b.size.width * [p[0] doubleValue] / total;
        [(UIColor *)p[1] setFill];
        UIRectFill(CGRectMake(x, 0, w, b.size.height));
        x += w;
    }
}
@end

@implementation MVStatsController {
    NSDictionary *_disk;                 // từ SpringBoard
    NSArray<NSArray *> *_overview;       // [[tên, giá trị]]
    NSArray<NSArray *> *_days;           // [[nhãn, số]]
    NSArray<NSArray *> *_folders;        // [[tên, bytes, số tin]]
    NSDictionary *_khach;
    BOOL _loading;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"📊 Thống kê";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(_refresh)];
    [self _refresh];
}

- (void)_refresh {
    MVStore *st = [MVStore shared];
    NSUInteger hist = 0, fav = 0, text = 0, img = 0, url = 0, photos = 0;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *today = [cal startOfDayForDate:NSDate.date];
    NSUInteger per[7] = { 0 };
    NSMutableDictionary<NSString *, NSNumber *> *countBy = [NSMutableDictionary dictionary];
    for (MVItem *i in st.items) {
        if (i.isFavorite) fav++; else hist++;
        if (i.type == MVItemTypeImage) img++; else if (i.type == MVItemTypeURL) url++; else text++;
        photos += i.imageCount;
        NSString *k = i.folderID ?: @"";
        countBy[k] = @(countBy[k].unsignedIntegerValue + 1);
        NSInteger d = [cal components:NSCalendarUnitDay fromDate:[cal startOfDayForDate:i.date ?: NSDate.distantPast] toDate:today options:0].day;
        if (d >= 0 && d < 7) per[d]++;
    }
    _overview = @[ @[ @"Tổng số tin", @(st.items.count) ], @[ @"Lịch sử", @(hist) ], @[ @"Yêu thích (trong thư mục)", @(fav) ],
                   @[ @"Chữ · Ảnh · Link", [NSString stringWithFormat:@"%lu · %lu · %lu", (unsigned long)text, (unsigned long)img, (unsigned long)url] ],
                   @[ @"Tổng số ảnh", @(photos) ], @[ @"Thư mục", @(st.folders.count) ], @[ @"Thùng rác", @(st.trash.count) ] ];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"EEE dd/MM";
    NSMutableArray *days = [NSMutableArray array];
    for (NSInteger d = 0; d < 7; d++)
        [days addObject:@[ d == 0 ? @"Hôm nay" : d == 1 ? @"Hôm qua" : [f stringFromDate:[cal dateByAddingUnit:NSCalendarUnitDay value:-d toDate:today options:0]], @(per[d]) ]];
    _days = days;
    _khach = [MVKhach summary];
    _folders = [self _foldersWithSizes:nil counts:countBy];
    _loading = YES;
    [self.tableView reloadData];
    __weak typeof(self) ws = self;
    [st runAction:@"storageStats" args:@{} completion:^(NSDictionary *r) {
        __strong typeof(ws) s = ws; if (!s) return;
        s->_loading = NO;
        if (!r[@"error"]) {
            s->_disk = r;
            s->_folders = [s _foldersWithSizes:r[@"folders"] counts:countBy];
        }
        [s.tableView reloadData];
    }];
}

- (NSArray *)_foldersWithSizes:(NSDictionary *)sizes counts:(NSDictionary *)counts {
    MVStore *st = [MVStore shared];
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableSet *keys = [NSMutableSet setWithArray:counts.allKeys];
    if ([sizes isKindOfClass:NSDictionary.class]) [keys addObjectsFromArray:sizes.allKeys];
    for (NSString *k in keys) {
        MVFolder *f = k.length ? [st folderWithID:k] : nil;
        if (k.length && !f) continue;
        NSString *name = f ? f.name : @"Lịch sử";
        MVFolder *p = f.parentID ? [st folderWithID:f.parentID] : nil;
        if (p) name = [NSString stringWithFormat:@"%@ › %@", p.name, name];
        [rows addObject:@[ name, @([sizes[k] unsignedLongLongValue]), @([counts[k] unsignedIntegerValue]) ]];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSComparisonResult r = [b[1] compare:a[1]];
        return r != NSOrderedSame ? r : [b[2] compare:a[2]];
    }];
    return [rows subarrayWithRange:NSMakeRange(0, MIN(rows.count, (NSUInteger)12))];
}

// 0 dung lượng, 1 tổng quan, 2 bảy ngày, 3 thư mục, 4 sổ khách
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 5; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return _disk ? 6 : 1;
    if (s == 1) return _overview.count;
    if (s == 2) return _days.count;
    if (s == 3) return _folders.count;
    return 4;
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return @[ @"💾 Dung lượng CopyHTPN", @"📋 Tổng quan", @"📈 Tin chép 7 ngày qua", @"📁 Thư mục nặng nhất", @"👥 Sổ khách" ][s];
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0 && _disk) return @"Bản dán JPEG là bản sao ảnh HEIC để dán vào Facebook / Zalo, xoá được — lần dán sau tự làm lại.";
    if (s == 3) return @"Dung lượng tính theo ảnh gốc của tin trong thư mục.";
    return nil;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0 && ip.row == 0) return _disk ? 118 : 70;
    return 46;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSInteger s = ip.section, r = ip.row;
    NSArray *colors = @[ UIColor.systemBlueColor, UIColor.systemTealColor, UIColor.systemOrangeColor, UIColor.systemGrayColor ];
    if (s == 0 && r == 0) {
        if (!_disk) {
            c.textLabel.text = _loading ? @"Đang đo dung lượng…" : @"Không đo được (SpringBoard chưa trả lời)";
            c.textLabel.textColor = UIColor.secondaryLabelColor;
            if (_loading) { UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium]; [sp startAnimating]; c.accessoryView = sp; }
            return c;
        }
        CGFloat w = tv.bounds.size.width - 40 - 32;
        UILabel *big = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, w, 40)];
        big.text = STBytes([_disk[@"total"] unsignedLongLongValue]);
        big.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
        [c.contentView addSubview:big];
        UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 52, w, 18)];
        sub.font = [UIFont systemFontOfSize:13]; sub.textColor = UIColor.secondaryLabelColor;
        sub.text = [NSString stringWithFormat:@"Máy còn trống %@ / %@", STBytes([_disk[@"free"] unsignedLongLongValue]), STBytes([_disk[@"disk"] unsignedLongLongValue])];
        [c.contentView addSubview:sub];
        STBar *bar = [[STBar alloc] initWithFrame:CGRectMake(16, 80, w, 14)];
        bar.backgroundColor = UIColor.clearColor;
        NSDictionary *d = _disk[@"dirs"];
        unsigned long long other = [_disk[@"total"] unsignedLongLongValue] - [d[@"images"] unsignedLongLongValue] - [d[@"thumbs"] unsignedLongLongValue] - [d[@"pastejpg"] unsignedLongLongValue];
        bar.parts = @[ @[ d[@"images"] ?: @0, colors[0] ], @[ d[@"thumbs"] ?: @0, colors[1] ], @[ d[@"pastejpg"] ?: @0, colors[2] ], @[ @(other), colors[3] ] ];
        [c.contentView addSubview:bar];
        return c;
    }
    if (s == 0) {
        NSDictionary *d = _disk[@"dirs"];
        unsigned long long other = [_disk[@"total"] unsignedLongLongValue] - [d[@"images"] unsignedLongLongValue] - [d[@"thumbs"] unsignedLongLongValue] - [d[@"pastejpg"] unsignedLongLongValue];
        NSArray *names = @[ @"Ảnh gốc", @"Ảnh nhỏ (xem nhanh)", @"Bản dán JPEG", @"Dữ liệu & khác" ];
        NSArray *vals = @[ d[@"images"] ?: @0, d[@"thumbs"] ?: @0, d[@"pastejpg"] ?: @0, @(other) ];
        if (r <= 4 && r >= 1) {
            NSInteger k = r - 1;
            c.textLabel.text = [@"● " stringByAppendingString:names[k]];
            NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:c.textLabel.text];
            [a addAttribute:NSForegroundColorAttributeName value:colors[k] range:NSMakeRange(0, 1)];
            c.textLabel.attributedText = a;
            c.detailTextLabel.text = STBytes([vals[k] unsignedLongLongValue]);
            return c;
        }
        c.textLabel.text = [NSString stringWithFormat:@"🧹 Dọn bản dán JPEG (%@)", STBytes([d[@"pastejpg"] unsignedLongLongValue])];
        c.textLabel.textColor = self.view.tintColor;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    if (s == 1) {
        c.textLabel.text = _overview[r][0];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@", _overview[r][1]];
        return c;
    }
    if (s == 2) {
        NSUInteger mx = 1;
        for (NSArray *d in _days) mx = MAX(mx, [d[1] unsignedIntegerValue]);
        NSUInteger n = [_days[r][1] unsignedIntegerValue];
        NSUInteger bars = n ? MAX(1, (NSUInteger)round(14.0 * n / mx)) : 0;
        c.textLabel.text = _days[r][0];
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:[[@"" stringByPaddingToLength:bars withString:@"▇" startingAtIndex:0] stringByAppendingFormat:@"  %lu", (unsigned long)n]];
        [a addAttribute:NSForegroundColorAttributeName value:UIColor.systemGreenColor range:NSMakeRange(0, bars)];
        c.detailTextLabel.attributedText = a;
        return c;
    }
    if (s == 3) {
        NSArray *f = _folders[r];
        c.textLabel.text = f[0];
        c.textLabel.font = [UIFont systemFontOfSize:15];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ tin", [f[1] unsignedLongLongValue] ? STBytes([f[1] unsignedLongLongValue]) : @"—", f[2]];
        return c;
    }
    NSArray *kn = @[ @"Khách đang tìm", @"Tạm dừng · Đã chốt", @"Lịch hẹn sắp tới", @"Căn trong Yêu thích (để ghép)" ];
    NSArray *kv = @[ [NSString stringWithFormat:@"%@", _khach[@"active"]], [NSString stringWithFormat:@"%@ · %@", _khach[@"paused"], _khach[@"done"]],
                     [NSString stringWithFormat:@"%@", _khach[@"views"]], [NSString stringWithFormat:@"%@", _khach[@"listings"]] ];
    c.textLabel.text = kn[r]; c.detailTextLabel.text = kv[r];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 0 || ip.row != 5) return;
    __weak typeof(self) ws = self;
    [[MVStore shared] runAction:@"clearPasteCache" args:@{} completion:^(NSDictionary *r) { [ws _refresh]; }];
}
@end
