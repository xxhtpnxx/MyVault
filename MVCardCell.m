#import "MVCardCell.h"
#import "MVStore.h"
#import "MVShared.h"

static NSInteger gCardStyle[2] = { 1, 1 };   // [Lịch sử, Yêu thích]
static NSInteger gCardLines = 4;
static NSMutableSet<NSString *> *gCardOpen;  // thẻ đang "Xem thêm"

static UIColor *MVCHex(unsigned int h) { return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1]; }

static NSCache *MVCardThumbs(void) {
    static NSCache *c; static dispatch_once_t o;
    dispatch_once(&o, ^{ c = [NSCache new]; c.countLimit = 240; });
    return c;
}

#pragma mark - Đọc tin

// Bỏ emoji / ký hiệu trang trí, giữ chữ, số, dấu câu
static NSString *MVCardPlain(NSString *s) {
    if (!s.length) return @"";
    NSMutableString *o = [NSMutableString string];
    NSCharacterSet *sym = NSCharacterSet.symbolCharacterSet;
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *ch, NSRange r, NSRange er, BOOL *stop) {
        unichar c0 = [ch characterAtIndex:0];
        BOOL drop = ch.length > 1 && CFStringIsSurrogateHighCharacter(c0);          // emoji ngoài BMP
        if (!drop) for (NSUInteger k = 0; k < ch.length; k++) {
            unichar c = [ch characterAtIndex:k];
            if ((c >= 0xFE00 && c <= 0xFE0F) || c == 0x200D || c == 0x20E3) { drop = YES; break; }
        }
        if (!drop && [sym characterIsMember:c0] && c0 != 0x00B2 && c0 != '+' && c0 != '%') drop = YES;
        if (!drop) [o appendString:ch];
    }];
    NSString *t = [o stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    return [t stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t-–—•·:*|"]];
}

static NSArray<NSString *> *MVCardLines(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *l in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *t = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) [out addObject:t];
    }
    return out;
}

static NSString *MVCardTitle(MVItem *it, NSString **firstRest) {
    NSArray *lines = MVCardLines(it.text);
    NSString *first = MVCardPlain(lines.firstObject ?: @"");
    NSString *rest = nil;
    NSRange bar = [first rangeOfString:@"|"];
    if (bar.location != NSNotFound && bar.location >= 8) {
        rest = MVCardPlain([first substringFromIndex:NSMaxRange(bar)]);
        first = MVCardPlain([first substringToIndex:bar.location]);
    }
    if (firstRest) *firstRest = rest;
    if (it.title.length) return it.title;
    return first;
}

static NSArray<NSString *> *MVCardSpecs(NSString *text) {
    if (!text.length) return @[];
    static NSArray<NSArray *> *rules;
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSRegularExpressionOptions ci = NSRegularExpressionCaseInsensitive;
        rules = @[
            @[[NSRegularExpression regularExpressionWithPattern:@"(\\d+)\\s*(?:tầng|tang)(?![a-zà-ỹ])" options:ci error:nil], @"%@ tầng"],
            @[[NSRegularExpression regularExpressionWithPattern:@"(\\d+)\\s*(?:pn|phòng ngủ|ngủ)(?![a-zà-ỹ])" options:ci error:nil], @"%@PN"],
            @[[NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(?:m²|m2)" options:ci error:nil], @"%@m²"],
            @[[NSRegularExpression regularExpressionWithPattern:@"(?:mặt tiền|mt)\\s*(?:rộng\\s*)?(\\d+(?:[.,]\\d+)?)\\s*m(?![a-zà-ỹ²2])" options:ci error:nil], @"MT %@m"],
            @[[NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(?:tr|triệu|củ)(?![a-zà-ỹ])" options:ci error:nil], @"%@tr"],
        ];
    });
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *r in rules) {
        NSTextCheckingResult *m = [r[0] firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (m && [m rangeAtIndex:1].location != NSNotFound)
            [out addObject:[NSString stringWithFormat:r[1], [text substringWithRange:[m rangeAtIndex:1]]]];
    }
    return out;
}

#pragma mark - Cell

@implementation MVCardCell {
    UIView *_card, *_stripe;
    UIStackView *_vstack, *_top, *_head, *_chips, *_meta, *_actions;
    UIView *_thumbBox, *_grid;
    UIImageView *_thumb, *_ph, *_g0, *_g1, *_g2, *_srcIcon;
    UILabel *_count, *_gMore, *_title, *_specLine, *_body, *_folder, *_time, *_cTime;
    UIButton *_more, *_num, *_check, *_share, *_dl, *_up, *_down;
    NSLayoutConstraint *_thumbW, *_thumbH, *_g0Part, *_g0Full;
    UITapGestureRecognizer *_tapThumb, *_tapGrid;
    NSString *_uid, *_photoUID;
}

+ (void)setStyle:(NSInteger)style favorites:(BOOL)fav { gCardStyle[fav ? 1 : 0] = MIN(MAX(style, 0), 3); }
+ (NSInteger)styleForFavorites:(BOOL)fav { return gCardStyle[fav ? 1 : 0]; }
+ (void)setLines:(NSInteger)lines { gCardLines = MIN(MAX(lines, 1), 8); }
+ (NSString *)cardTitleForItem:(MVItem *)item { return item ? MVCardTitle(item, NULL) : nil; }
+ (NSArray<NSString *> *)cardSpecsForText:(NSString *)text { return MVCardSpecs(text); }
+ (UIImage *)cachedThumbForKey:(NSString *)key { return key ? [MVCardThumbs() objectForKey:key] : nil; }
+ (void)cacheThumb:(UIImage *)img forKey:(NSString *)key { if (img && key) [MVCardThumbs() setObject:img forKey:key]; }

static UIButton *MVCardBtn(unsigned int border, unsigned int fg, unsigned int bg, NSString *sym) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.layer.cornerRadius = 7;
    b.layer.borderWidth = 1.5;
    b.layer.borderColor = MVCHex(border).CGColor;
    b.backgroundColor = MVCHex(bg);
    b.tintColor = MVCHex(fg);
    [b setTitleColor:MVCHex(fg) forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    if (sym) [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:28].active = YES;
    NSLayoutConstraint *w = [b.widthAnchor constraintGreaterThanOrEqualToConstant:28];
    w.active = YES;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 5, 0, 5);
    return b;
}

static UIImageView *MVCardIV(void) {
    UIImageView *v = [UIImageView new];
    v.contentMode = UIViewContentModeScaleAspectFill;
    v.clipsToBounds = YES;
    v.layer.cornerRadius = 8;
    v.backgroundColor = MVCHex(0x24242C);
    v.translatesAutoresizingMaskIntoConstraints = NO;
    return v;
}

static UILabel *MVCardL(CGFloat size, UIFontWeight w, UIColor *c) {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:w];
    l.textColor = c;
    return l;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIView *cv = self.contentView;

    _card = [UIView new];
    _card.backgroundColor = MVColorItemCard;
    _card.layer.cornerRadius = 12;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.borderWidth = 1;
    _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    _card.clipsToBounds = YES;
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_card];
    _stripe = [UIView new];
    _stripe.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_stripe];

    // ảnh nhỏ (Thẻ ngang / Gọn)
    _thumbBox = [UIView new];
    _thumbBox.translatesAutoresizingMaskIntoConstraints = NO;
    _thumb = MVCardIV();
    [_thumbBox addSubview:_thumb];
    _ph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"text.alignleft"]];
    _ph.tintColor = MVCHex(0x77777F);
    _ph.contentMode = UIViewContentModeCenter;
    _ph.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_ph];
    _count = MVCardL(11, UIFontWeightBold, UIColor.whiteColor);
    _count.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _count.layer.cornerRadius = 5; _count.clipsToBounds = YES;
    _count.textAlignment = NSTextAlignmentCenter;
    _count.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_count];
    _thumbW = [_thumbBox.widthAnchor constraintEqualToConstant:64];
    _thumbH = [_thumbBox.heightAnchor constraintEqualToConstant:64];
    _thumbH.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        _thumbW, _thumbH,
        [_thumb.topAnchor constraintEqualToAnchor:_thumbBox.topAnchor], [_thumb.bottomAnchor constraintEqualToAnchor:_thumbBox.bottomAnchor],
        [_thumb.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor], [_thumb.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor],
        [_ph.centerXAnchor constraintEqualToAnchor:_thumbBox.centerXAnchor], [_ph.centerYAnchor constraintEqualToAnchor:_thumbBox.centerYAnchor],
        [_count.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor constant:-3],
        [_count.bottomAnchor constraintEqualToAnchor:_thumbBox.bottomAnchor constant:-3],
        [_count.heightAnchor constraintEqualToConstant:16],
        [_count.widthAnchor constraintGreaterThanOrEqualToConstant:24],
    ]];

    // khung ảnh lớn: 1 to + 2 nhỏ
    _grid = [UIView new];
    _grid.translatesAutoresizingMaskIntoConstraints = NO;
    _g0 = MVCardIV(); _g1 = MVCardIV(); _g2 = MVCardIV();
    for (UIView *v in @[ _g0, _g1, _g2 ]) [_grid addSubview:v];
    _gMore = MVCardL(15, UIFontWeightBold, UIColor.whiteColor);
    _gMore.textAlignment = NSTextAlignmentCenter;
    _gMore.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    _gMore.layer.cornerRadius = 8; _gMore.clipsToBounds = YES;
    _gMore.translatesAutoresizingMaskIntoConstraints = NO;
    [_grid addSubview:_gMore];
    _g0Part = [_g0.widthAnchor constraintEqualToAnchor:_grid.widthAnchor multiplier:0.64];
    _g0Full = [_g0.widthAnchor constraintEqualToAnchor:_grid.widthAnchor];
    _g0Part.active = YES;
    NSLayoutConstraint *gh = [_grid.heightAnchor constraintEqualToConstant:130];
    gh.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        gh,
        [_g0.topAnchor constraintEqualToAnchor:_grid.topAnchor], [_g0.bottomAnchor constraintEqualToAnchor:_grid.bottomAnchor],
        [_g0.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor],
        [_g1.leadingAnchor constraintEqualToAnchor:_g0.trailingAnchor constant:4], [_g1.trailingAnchor constraintEqualToAnchor:_grid.trailingAnchor],
        [_g1.topAnchor constraintEqualToAnchor:_grid.topAnchor],
        [_g2.leadingAnchor constraintEqualToAnchor:_g1.leadingAnchor], [_g2.trailingAnchor constraintEqualToAnchor:_grid.trailingAnchor],
        [_g2.bottomAnchor constraintEqualToAnchor:_grid.bottomAnchor],
        [_g2.topAnchor constraintEqualToAnchor:_g1.bottomAnchor constant:4],
        [_g1.heightAnchor constraintEqualToAnchor:_g2.heightAnchor],
        [_gMore.topAnchor constraintEqualToAnchor:_g2.topAnchor], [_gMore.bottomAnchor constraintEqualToAnchor:_g2.bottomAnchor],
        [_gMore.leadingAnchor constraintEqualToAnchor:_g2.leadingAnchor], [_gMore.trailingAnchor constraintEqualToAnchor:_g2.trailingAnchor],
    ]];

    _tapThumb = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_photoTapped)];
    _tapGrid = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_photoTapped)];
    [_thumbBox addGestureRecognizer:_tapThumb];
    [_grid addGestureRecognizer:_tapGrid];

    // tiêu đề + thông số
    _title = MVCardL(14, UIFontWeightSemibold, MVCHex(0xECECF1));
    _title.numberOfLines = 2;
    _chips = [UIStackView new];
    _chips.axis = UILayoutConstraintAxisHorizontal;
    _chips.spacing = 4;
    _chips.alignment = UIStackViewAlignmentCenter;
    _chips.clipsToBounds = YES;
    _specLine = MVCardL(12, UIFontWeightRegular, MVCHex(0x9A9AA8));
    _head = [[UIStackView alloc] initWithArrangedSubviews:@[ _title, _chips, _specLine ]];
    _head.axis = UILayoutConstraintAxisVertical;
    _head.spacing = 4;
    _head.alignment = UIStackViewAlignmentLeading;
    _top = [[UIStackView alloc] initWithArrangedSubviews:@[ _thumbBox, _head ]];
    _top.spacing = 9;
    _top.alignment = UIStackViewAlignmentTop;

    _body = MVCardL(12.5, UIFontWeightRegular, MVCHex(0xBDBDC9));
    _more = [UIButton buttonWithType:UIButtonTypeSystem];
    _more.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    _more.tintColor = MVCHex(0x5DCAA5);
    _more.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [_more addTarget:self action:@selector(_moreTapped) forControlEvents:UIControlEventTouchUpInside];

    // thư mục · nguồn · giờ
    _folder = MVCardL(11.5, UIFontWeightMedium, MVCHex(0x9A9AA8));
    [_folder setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _srcIcon = [UIImageView new];
    _srcIcon.contentMode = UIViewContentModeScaleAspectFit;
    _srcIcon.layer.cornerRadius = 4; _srcIcon.clipsToBounds = YES;
    _srcIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [_srcIcon.widthAnchor constraintEqualToConstant:16].active = YES;
    [_srcIcon.heightAnchor constraintEqualToConstant:16].active = YES;
    _time = [UILabel new];
    _time.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    _time.textColor = MVCHex(0x9A9AA8);
    [_time setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *sp1 = [UIView new];
    [sp1 setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _meta = [[UIStackView alloc] initWithArrangedSubviews:@[ _folder, sp1, _srcIcon, _time ]];
    _meta.spacing = 5;
    _meta.alignment = UIStackViewAlignmentCenter;

    // nút: số · ✓ · chia sẻ … ▲ ▼
    _num = MVCardBtn(0x3B6D11, 0x97C459, 0x0F2205, nil);
    _num.userInteractionEnabled = NO;
    _check = MVCardBtn(0x0F6E56, 0x5DCAA5, 0x062A22, @"checkmark");
    [_check addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    _share = MVCardBtn(0x185FA5, 0x85B7EB, 0x071D36, @"square.and.arrow.up");
    [_share addTarget:self action:@selector(_shareTapped) forControlEvents:UIControlEventTouchUpInside];
    _dl = MVCardBtn(0x0F6E56, 0x5DCAA5, 0x062A22, @"square.and.arrow.down");
    _dl.accessibilityLabel = @"Tải ảnh về máy";
    [_dl addTarget:self action:@selector(_dlTapped) forControlEvents:UIControlEventTouchUpInside];
    _up = MVCardBtn(0x534AB7, 0xCECBF6, 0x1A1640, @"chevron.up");
    [_up addTarget:self action:@selector(_upTapped) forControlEvents:UIControlEventTouchUpInside];
    _down = MVCardBtn(0x534AB7, 0xCECBF6, 0x1A1640, @"chevron.down");
    [_down addTarget:self action:@selector(_downTapped) forControlEvents:UIControlEventTouchUpInside];
    _cTime = [UILabel new];
    _cTime.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    _cTime.textColor = MVCHex(0x9A9AA8);
    _cTime.textAlignment = NSTextAlignmentCenter;
    [_cTime setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    [_cTime setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _actions = [[UIStackView alloc] initWithArrangedSubviews:@[ _num, _check, _share, _dl, _cTime, _up, _down ]];
    _actions.spacing = 5;
    _actions.alignment = UIStackViewAlignmentCenter;
    [_actions setCustomSpacing:6 afterView:_cTime];

    _vstack = [[UIStackView alloc] initWithArrangedSubviews:@[ _grid, _top, _body, _more, _meta, _actions ]];
    _vstack.axis = UILayoutConstraintAxisVertical;
    _vstack.spacing = 6;
    _vstack.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_vstack];

    NSLayoutConstraint *bottom = [_card.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-4];
    bottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [_card.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4], bottom,
        [_card.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:3],
        [_card.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-3],
        [_stripe.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor],
        [_stripe.topAnchor constraintEqualToAnchor:_card.topAnchor],
        [_stripe.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor],
        [_stripe.widthAnchor constraintEqualToConstant:3],
        [_vstack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:8],
        [_vstack.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-8],
        [_vstack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:10],
        [_vstack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-8],
    ]];
    return self;
}

- (void)setAccentColor:(UIColor *)c {
    _accentColor = c;
    _stripe.backgroundColor = c;
    _stripe.hidden = !c;
    _card.layer.borderColor = (c ? [c colorWithAlphaComponent:0.45] : [UIColor colorWithWhite:1 alpha:0.10]).CGColor;
    _folder.textColor = c ?: MVCHex(0x9A9AA8);
}

- (void)setHighlighted:(BOOL)h animated:(BOOL)a {
    [super setHighlighted:h animated:a];
    _card.alpha = h ? 0.75 : 1;
}

- (void)_photoTapped { if (self.onPhotoTap) self.onPhotoTap(); }
- (void)_checkTapped { if (self.onCheck) self.onCheck(); }
- (void)_shareTapped { if (self.onShare) self.onShare(_share); }
- (void)_dlTapped { if (self.onDownload) self.onDownload(); }
- (void)_upTapped { if (self.onMove) self.onMove(-1); }
- (void)_downTapped { if (self.onMove) self.onMove(1); }
- (void)_moreTapped {
    if (!_uid) return;
    if (!gCardOpen) gCardOpen = [NSMutableSet set];
    if ([gCardOpen containsObject:_uid]) [gCardOpen removeObject:_uid]; else [gCardOpen addObject:_uid];
    if (self.onMore) self.onMore();
}

- (void)setMoveUp:(BOOL)up down:(BOOL)down {
    _up.enabled = up; _down.enabled = down;
    _up.alpha = up ? 1 : 0.3; _down.alpha = down ? 1 : 0.3;
}

- (void)setCheckState:(NSInteger)state order:(NSInteger)order {
    _check.hidden = state == 0;
    BOOL on = state == 2;
    _check.backgroundColor = on ? MVCHex(0x1D9E75) : MVCHex(0x062A22);
    _check.tintColor = on ? UIColor.whiteColor : MVCHex(0x5DCAA5);
    if (on && order > 0) {
        [_check setImage:nil forState:UIControlStateNormal];
        [_check setTitle:[NSString stringWithFormat:@"%ld", (long)order] forState:UIControlStateNormal];
        [_check setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    } else {
        [_check setTitle:nil forState:UIControlStateNormal];
        [_check setImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    }
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _thumb.image = _g0.image = _g1.image = _g2.image = nil;
    self.onShare = nil; self.onDownload = nil; self.onCheck = nil; self.onMove = nil; self.onPhotoTap = nil; self.onMore = nil;
}

- (UILabel *)_chip:(NSString *)s {
    UILabel *l = MVCardL(11.5, UIFontWeightMedium, MVCHex(0xD0D0DC));
    l.text = [NSString stringWithFormat:@" %@ ", s];
    l.backgroundColor = MVCHex(0x2C2C36);
    l.layer.cornerRadius = 6; l.clipsToBounds = YES;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [l.heightAnchor constraintEqualToConstant:20].active = YES;
    [l setContentCompressionResistancePriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    return l;
}

- (void)_load:(MVItem *)item index:(NSUInteger)k into:(UIImageView *)iv side:(CGFloat)side {
    if (!item) return;
    NSString *key = [NSString stringWithFormat:@"%@#%lu#%.0f", item.uid, (unsigned long)k, side];
    UIImage *hit = [MVCardThumbs() objectForKey:key];
    if (hit) { iv.image = hit; return; }
    NSString *want = item.uid;
    __weak typeof(self) ws = self;
    __weak UIImageView *wiv = iv;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = k == 0 ? item.image : [item imageAtIndex:k];
        if (!full) return;
        UIImage *thumb = full;
        if (@available(iOS 15.0, *)) {
            CGFloat px = side * UIScreen.mainScreen.scale;
            CGSize s = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
            CGFloat r = MIN(1, MAX(px / MAX(s.width, 1), px / MAX(s.height, 1)));
            thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(s.width * r, s.height * r)] ?: full;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVCardThumbs() setObject:thumb forKey:key];
            __strong typeof(ws) s = ws;
            if (s && [s->_photoUID isEqualToString:want]) wiv.image = thumb;
        });
    });
}

- (void)configureText:(MVItem *)text photos:(MVItem *)photos style:(NSInteger)style
               folder:(NSString *)folderName number:(NSInteger)number {
    MVItem *main = text ?: photos;
    _uid = main.uid;
    _photoUID = photos.uid;
    BOOL compact = style == 2, big = style == 3;
    NSUInteger n = photos.imageCount;

    // ảnh
    _grid.hidden = !(big && n);
    _thumbBox.hidden = big;
    CGFloat side = compact ? 44 : 66;
    _thumbW.constant = _thumbH.constant = side;
    _ph.hidden = n > 0;
    _thumb.hidden = n == 0;
    _count.hidden = n < 2;
    _count.text = [NSString stringWithFormat:@"×%lu", (unsigned long)n];
    if (n && !big) [self _load:photos index:0 into:_thumb side:side];
    if (big && n) {
        _g1.hidden = n < 2; _g2.hidden = n < 3;
        _gMore.hidden = n <= 3;
        _gMore.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(n - 3)];
        [self _load:photos index:0 into:_g0 side:240];
        if (n > 1) [self _load:photos index:1 into:_g1 side:120];
        if (n > 2) [self _load:photos index:2 into:_g2 side:120];
        // 1 ảnh: ảnh to chiếm cả khung
        _g0Part.active = n > 1;
        _g0Full.active = n <= 1;
    }
    _tapThumb.enabled = _tapGrid.enabled = photos && photos != text;

    // tiêu đề, thông số, nội dung
    NSString *rest = nil;
    NSString *title = text ? MVCardTitle(text, &rest) : nil;
    if (!title.length) title = n ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)n] : @"(trống)";
    _title.text = title;
    _title.numberOfLines = compact ? 1 : 2;
    _title.font = [UIFont systemFontOfSize:compact ? 13.5 : 14.5 weight:UIFontWeightSemibold];
    _title.textColor = text.type == MVItemTypeURL ? UIColor.linkColor : MVCHex(0xECECF1);

    NSArray *specs = MVCardSpecs(text.text);
    for (UIView *v in _chips.arrangedSubviews) { [_chips removeArrangedSubview:v]; [v removeFromSuperview]; }
    if (!compact) for (NSString *s in [specs subarrayWithRange:NSMakeRange(0, MIN(specs.count, (NSUInteger)4))]) [_chips addArrangedSubview:[self _chip:s]];
    _chips.hidden = compact || specs.count == 0;
    _specLine.text = [specs componentsJoinedByString:@" · "];
    _specLine.hidden = !compact || specs.count == 0;

    NSMutableArray *lines = [MVCardLines(text.text) mutableCopy];
    if (lines.count) [lines removeObjectAtIndex:0];
    if (rest.length) [lines insertObject:rest atIndex:0];
    NSMutableString *tags = [NSMutableString string];
    if (text.note.length) [tags appendFormat:@"📝 %@\n", text.note];
    if (text.shortcut.length) [tags appendFormat:@"⚡%@  ", text.shortcut];
    NSString *body = [lines componentsJoinedByString:@"\n"];
    if (tags.length) body = [tags stringByAppendingString:body];
    BOOL open = [gCardOpen containsObject:_uid];
    _body.text = body;
    _body.numberOfLines = open ? 0 : gCardLines;
    _body.hidden = body.length == 0;
    NSUInteger approx = 0;
    for (NSString *l in lines) approx += 1 + l.length / 42;
    _more.hidden = body.length == 0 || (!open && approx <= (NSUInteger)gCardLines);
    [_more setTitle:(open ? @"Thu gọn" : @"Xem thêm") forState:UIControlStateNormal];

    // thư mục · nguồn · giờ
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm · dd/MM"; }
    NSString *when = [df stringFromDate:main.date];
    _folder.text = folderName.length ? [@"● " stringByAppendingString:folderName] : nil;
    _folder.hidden = !folderName.length;
    _srcIcon.image = [MVStore iconForBundleID:main.sourceApp] ?: [UIImage systemImageNamed:@"app.dashed"];
    _time.text = when;
    _meta.hidden = compact;
    _cTime.text = compact ? when : nil;
    _cTime.hidden = NO;

    BOOL showNum = number > 0;
    _num.hidden = !showNum;
    [_num setTitle:[NSString stringWithFormat:@"%ld", (long)number] forState:UIControlStateNormal];
    _share.hidden = !(n || text.text.length);
    _dl.hidden = n == 0;
    [_vstack setCustomSpacing:(big ? 8 : 6) afterView:_grid];
}
@end
