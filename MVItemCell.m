#import "MVItemCell.h"
#import "MVStore.h"
#import "MVShared.h"

// Label with padding and a background, collapses to zero size when empty
@interface MVPillLabel : UILabel
@end
@implementation MVPillLabel
static const UIEdgeInsets kPillPad = {3, 8, 3, 8};
- (CGSize)intrinsicContentSize {
    if (!self.text.length) return CGSizeZero;
    CGSize s = [super intrinsicContentSize];
    return CGSizeMake(s.width + kPillPad.left + kPillPad.right, s.height + kPillPad.top + kPillPad.bottom);
}
- (CGRect)textRectForBounds:(CGRect)b limitedToNumberOfLines:(NSInteger)n {
    CGRect r = [super textRectForBounds:UIEdgeInsetsInsetRect(b, kPillPad) limitedToNumberOfLines:n];
    return UIEdgeInsetsInsetRect(r, UIEdgeInsetsMake(-kPillPad.top, -kPillPad.left, -kPillPad.bottom, -kPillPad.right));
}
- (void)drawTextInRect:(CGRect)r { [super drawTextInRect:UIEdgeInsetsInsetRect(r, kPillPad)]; }
@end

static CGFloat gThumbHeight = 64;
static CGFloat gFontSizeA[2] = { 13, 13 };        // [0] Lịch sử, [1] Yêu thích
static CGFloat gTitleFontSizeA[2] = { 12, 12 };   // "Cỡ chữ tên mục"
#define gFontSize (gFontSizeA[self.favoritesLayout ? 1 : 0])
#define gTitleFontSize (gTitleFontSizeA[self.favoritesLayout ? 1 : 0])
static CGFloat gTitleHeight = 22;     // "Chiều cao ô tên" (pt)
static CGFloat gTitleOpacity = 0.72;  // "Độ đậm nền ô tên" (0.1–1)
static BOOL gShowNumbers = YES;

// Small downscaled thumbnails + original pixel sizes, so big screenshots don't eat memory
static NSCache *MVThumbCache(void) {
    static NSCache *c; static dispatch_once_t o;
    dispatch_once(&o, ^{ c = [NSCache new]; c.countLimit = 300; });
    return c;
}
static NSMutableDictionary<NSString *, NSValue *> *MVSizeCache(void) {
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

static NSInteger gMetaStyle = 2;
static NSInteger gPhotoCount[2] = { 4, 3 };   // [Lịch sử, Yêu thích]
static const CGFloat kBarCol = 40;                 // cột icon app · giờ · ngày (kiểu thanh)
static NSInteger gGridPosA[2] = {0, 0};           // cụm khung [lịch sử, yêu thích]: 0 phải · 1 trái · 2 thanh trên · 3 thanh dưới
#define gGridPos (gGridPosA[self.favoritesLayout ? 1 : 0])
#define gGridLeft (gGridPos == 1)
static NSInteger gTitleStyle[2] = {3, 3};       // kiểu tiêu đề tin chữ: [Lịch sử, Yêu thích]                       // cụm khung nằm bên trái tin
static CGFloat gGridCell = 26;                  // cỡ ô vuông trong khung bên phải
static CGFloat gPhotoH[2] = { 64, 64 }, gPhotoW[2] = { 66, 66 };
// cạnh ảnh nhỏ cần làm (đủ nét cho cỡ lớn nhất đang dùng)
static CGFloat MVPhotoSide(void) { return MAX(MAX(gPhotoH[0], gPhotoH[1]) * 1.6, 140); }
static NSInteger gContentLines = 4;   // "Số dòng nội dung"

// What the row shows: no blank lines at the start/end, no empty lines in between
// (the pasted text is untouched — this is only the preview)
static NSString *MVDisplayText(NSString *t) {
    if (!t.length) return t;
    static NSRegularExpression *blank;
    if (!blank) blank = [NSRegularExpression regularExpressionWithPattern:@"[ \\t]*\\n(?:[ \\t]*\\n)+" options:0 error:nil];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [blank stringByReplacingMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@"\n"];
}

@interface MVItemCell () <UIGestureRecognizerDelegate>
@end

@implementation MVItemCell {
    UIImageView *_metaIcon;          // bottom-right line: [icon] 07/12 · 18:51
    UILabel *_metaLabel;
    NSLayoutConstraint *_dayWidthC, *_colBottomC, *_textBottomA, *_textBottomB;
    NSLayoutConstraint *_metaToCV, *_metaToTitle, *_metaToShare, *_metaToEdge;
    NSLayoutConstraint *_shareBottomC;
    // "Cột bên phải" (style 2): the date/icon/time column on the right, share button under it
    NSArray<NSLayoutConstraint *> *_leftOnly, *_rightOnly;
    NSLayoutConstraint *_textLeadDay, *_textLeadEdge, *_shareTrailC, *_badgeTrailC, *_titleTrailC, *_infoTrailC;
    UILabel *_imageInfo;
    UILabel *_countBadge;   // "×5" on the thumbnail when several images were copied
    NSLayoutConstraint *_thumbWidth;
    NSString *_currentUID;
    NSUInteger _imageCount;
    UIImageView *_icon;
    UILabel *_number; // 1, 2, 3… in list order
    UIView *_numberDivider; // vertical line between the number and the date/icon column
    UIButton *_shareButton;
    UIView *_cardBG;      // each item sits on its own rounded card
    UIView *_stripe;      // group colour
    NSLayoutConstraint *_textTrailing;
    NSLayoutConstraint *_columnLeading;
    UILabel *_day;    // date, above the icon
    UILabel *_date;   // time, below the icon
    UILabel *_text;
    MVPillLabel *_title;           // user-given name: bold, in its own rounded box
    NSLayoutConstraint *_titleHeightC;
    UIImageView *_thumb;
    UIImageView *_thumb2, *_thumb3, *_thumb4, *_thumb5;   // ảnh 2–5 nằm ngang bên phải ảnh đầu
    NSLayoutConstraint *_w2, *_w3, *_w4, *_w5, *_g2, *_g3, *_g4, *_g5;
    NSUInteger _photoShown;                  // số ô ảnh đang hiện (khung ảnh)
    BOOL _photoRow, _photoNumber;
    CGFloat _photoLaidW;                     // bề ngang dòng lúc tính khung lần cuối
    UIButton *_check;                        // ô tick cạnh cột giờ
    UIView *_sideBox;                        // khung bo góc: ô tick + số thứ tự + icon/ngày giờ (chạm = tick)
    UIView *_sideSep;                        // kẻ mờ giữa ô tick và số thứ tự
    // Khung lưới bên phải (kiểu "cột bên phải"): [ngày][giờ] / [tick][icon] / [số][chia sẻ]
    UIView *_grid;
    NSLayoutConstraint *_cardTopC, *_cardBotC;
    NSLayoutConstraint *_gridTrailC, *_gridLeadC;
    UILabel *_gDate, *_gTime, *_gNum;
    UIImageView *_gIcon;
    UIButton *_gCheck, *_gShare, *_gUp, *_gDown;
    BOOL _gChecked;
    NSArray<NSLayoutConstraint *> *_gridCons;
    NSLayoutConstraint *_textTopC, *_thumbTopC, *_textMidC, *_thumbMidC, *_textMinTopC;
    CGFloat _gridLaidCell, _gridW;
    NSInteger _gridLaidPos;
    CGFloat _barCell, _barArrow, _barDW;
    NSLayoutConstraint *_timeToDateC, *_timeToEdgeC;
    NSLayoutConstraint *_gridMidYC;
    NSLayoutConstraint *_checkW, *_checkRightC, *_checkEdgeC;
    NSLayoutConstraint *_checkUpC, *_checkMidC, *_numBelowC, *_numMidC;
    NSLayoutConstraint *_textTrailRight, *_titleTrailRight, *_infoTrailRight, *_badgeTrailRight;
    UILabel *_badge;
    UIImageView *_pin;
    NSLayoutConstraint *_thumbHeight;
}

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    if (_grid && !_grid.hidden) {
        // ▲▼: vùng chạm rộng hơn nút (nới 6 điểm, chạm hơi lệch vẫn trúng)
        for (UIButton *b in @[_gUp, _gDown]) {
            CGRect r = CGRectInset([self convertRect:b.bounds fromView:b], -6, -4);
            if (b.enabled && CGRectContainsPoint(r, p)) {
                CGRect other = [self convertRect:(b == _gUp ? _gIcon.bounds : _gShare.bounds) fromView:(b == _gUp ? _gIcon : _gShare)];
                if (!CGRectContainsPoint(other, p)) return b;
            }
        }
        if (!_gShare.hidden && CGRectContainsPoint([self convertRect:_gShare.bounds fromView:_gShare], p))
            return _gShare;                               // nút chia sẻ trong khung: chia sẻ, không tick
    }
    // the small share button still takes taps from a 36pt area around it
    if (!_shareButton.hidden && _shareButton.alpha > 0.01 && CGRectContainsPoint(CGRectInset([self convertRect:_shareButton.bounds fromView:_shareButton], -8, -8), p))
        return _shareButton;
    return [super hitTest:p withEvent:e];
}

- (void)setHighlighted:(BOOL)h animated:(BOOL)a {
    [super setHighlighted:h animated:a];
    _cardBG.backgroundColor = (h || self.selected) ? MVColorBadge : MVColorItemCard;
}
- (void)setSelected:(BOOL)sel animated:(BOOL)a {
    [super setSelected:sel animated:a];
    _cardBG.backgroundColor = sel ? MVColorBadge : MVColorItemCard;
}

- (void)setAccentColor:(UIColor *)c {
    _accentColor = c;
    _stripe.backgroundColor = c;
    _stripe.hidden = c == nil;
    if (c) {
        _badge.backgroundColor = [c colorWithAlphaComponent:0.25];
        CGFloat r, g, b, al; [c getRed:&r green:&g blue:&b alpha:&al];
        _badge.textColor = [UIColor colorWithRed:r + (1 - r) * 0.45 green:g + (1 - g) * 0.45 blue:b + (1 - b) * 0.45 alpha:1];
    } else {
        _badge.backgroundColor = MVColorBadge;
        _badge.textColor = UIColor.secondaryLabelColor;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    for (UIView *v = t.view; v && v != _grid; v = v.superview)     // cả hình mũi tên / chữ bên trong nút
        if ([v isKindOfClass:UIControl.class]) return NO;
    return YES;
}

- (void)_moveUpTapped { if (self.onMove) self.onMove(-1); }
- (void)_moveDownTapped { if (self.onMove) self.onMove(1); }

- (void)setMoveUp:(BOOL)up down:(BOOL)down {
    _gUp.enabled = up; _gDown.enabled = down;
    _gUp.alpha = up ? 1 : 0.25; _gDown.alpha = down ? 1 : 0.25;
}

- (void)_checkTapped {
    if (self.onCheck) self.onCheck();
}

// Cột nhỏ cạnh cột giờ: ô tick ở trên, số thứ tự ở dưới (cân đối giữa dòng)
- (void)_updateSideColumn {
    if (gMetaStyle == 2) {                                // khung lưới bên phải thay cho cột cũ
        if (_gridLaidCell != gGridCell || _gridLaidPos != gGridPos) [self _buildGridConstraints];
        BOOL bar = gGridPos >= 2;
        if (bar) {                                        // thanh ngang trên / dưới tin: nội dung dùng hết bề ngang
            _textMidC.active = NO; _thumbMidC.active = NO; _textMinTopC.active = NO; _gridMidYC.active = NO;
            _textTopC.active = gGridPos == 3; _thumbTopC.active = YES;
        } else {
            _textTopC.active = NO; _thumbTopC.active = NO;
            _textMinTopC.active = YES; _textMidC.active = YES; _thumbMidC.active = YES;
        }
        BOOL tickOn = _check.hidden == NO || _gCheck.hidden == NO;
        (void)tickOn;
        _grid.hidden = NO;
        for (UIView *v in @[_day, _icon, _date, _number, _shareButton, _sideBox, _sideSep, _pin]) v.alpha = 0;
        _check.alpha = 0;
        _checkW.constant = 0;
        _checkUpC.active = NO; _numBelowC.active = NO; _checkMidC.active = YES; _numMidC.active = YES;
        _gridTrailC.active = !bar && !gGridLeft; _gridLeadC.active = !bar && gGridLeft;
        CGFloat extra = bar ? 8 + kBarCol + 6 - 48 - 4 : gGridLeft ? 8 - 48 - 4 : 6 + _gridW + 6 - 48 - 4;   // text dừng trước khung (hoặc sát mép phải khi khung bên trái)
        _textTrailRight.constant = -4 - extra;
        _titleTrailRight.constant = -4 - extra;
        _infoTrailRight.constant = -4 - extra;
        _badgeTrailRight.constant = -4 - extra;
        if (_photoRow) [self _layoutPhotos];
        return;
    }
    _grid.hidden = YES;
    if (_gridCons.count) { [NSLayoutConstraint deactivateConstraints:_gridCons]; _gridCons = nil; _gridLaidCell = 0; }
    _textMidC.active = NO; _thumbMidC.active = NO; _textMinTopC.active = NO;
    _textTopC.active = YES; _thumbTopC.active = YES;
    for (UIView *v in @[_day, _icon, _date, _number, _shareButton, _sideBox, _sideSep, _pin, _check]) v.alpha = 1;
    BOOL tick = !_check.hidden, num = !_number.hidden;
    BOOL col = tick || num;
    _checkW.constant = col ? 24 : 0;                  // 24 x 24: tròn đều
    _sideBox.hidden = !tick;
    _sideSep.hidden = !(tick && num);
    _checkUpC.active = tick && num;
    _checkMidC.active = !(tick && num);
    _numBelowC.active = tick && num;
    _numMidC.active = !(tick && num);
    CGFloat extra = tick ? 40 : (col ? 30 : 0);       // chừa chỗ cho khung
    _textTrailRight.constant = -4 - extra;
    _titleTrailRight.constant = -4 - extra;
    _infoTrailRight.constant = -4 - extra;
    _badgeTrailRight.constant = -4 - extra;
    if (gMetaStyle != 2) _textTrailing.constant = MIN(_textTrailing.constant, -8 - extra);
    if (_photoRow) [self _layoutPhotos];
}

- (void)setCheckState:(NSInteger)state order:(NSInteger)order {
    _check.hidden = state <= 0;
    BOOL on = state == 2;
    [_check setImage:nil forState:UIControlStateNormal];
    // Cặp 1: chưa tick = nền xanh ngọc mờ, viền xanh ngọc, ✓ nhạt · đã tick = tô đặc xanh ngọc, số màu tối
    UIColor *teal = [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:1];
    [_check setTitle:(on ? [NSString stringWithFormat:@"%ld", (long)MAX(order, 1)] : @"✓") forState:UIControlStateNormal];
    _check.titleLabel.font = [UIFont systemFontOfSize:(on ? 12 : 12) weight:UIFontWeightBold];
    [_check setTitleColor:(on ? [UIColor colorWithRed:0.016 green:0.204 blue:0.173 alpha:1] : [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.55]) forState:UIControlStateNormal];
    _check.backgroundColor = on ? teal : [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.08];
    _check.layer.borderColor = (on ? teal : [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.6]).CGColor;
    _check.layer.borderWidth = 1.5;
    _check.layer.cornerRadius = 12;
    // khung quanh cụm bên phải: đã tick thì sáng viền và ánh màu
    _gCheck.hidden = state <= 0;
    _gChecked = on;
    [_gCheck setTitle:_check.currentTitle forState:UIControlStateNormal];
    [_gCheck setTitleColor:[_check titleColorForState:UIControlStateNormal] forState:UIControlStateNormal];
    _gCheck.backgroundColor = _check.backgroundColor;
    _gCheck.layer.borderColor = _check.layer.borderColor;
    _grid.backgroundColor = on ? [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.10] : [UIColor colorWithWhite:1 alpha:0.035];
    _grid.layer.borderColor = (on ? [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.75] : [UIColor colorWithWhite:1 alpha:0.16]).CGColor;
    _sideBox.backgroundColor = on ? [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.10] : [UIColor colorWithWhite:1 alpha:0.035];
    _sideBox.layer.borderColor = (on ? [UIColor colorWithRed:0.247 green:0.878 blue:0.773 alpha:0.75] : [UIColor colorWithWhite:1 alpha:0.16]).CGColor;
    [self _updateSideColumn];
}

- (void)_shareTapped {
    if (self.onShare) self.onShare(_shareButton);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onShare = nil;
    self.onCheck = nil;
    self.onMove = nil;
    self.accentColor = nil;
    [self setCheckState:0 order:0];
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    UIView *cv = self.contentView;
    self.backgroundColor = UIColor.clearColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; // stays dark inside the long-press preview too
    UIView *hl = [UIView new];
    hl.backgroundColor = UIColor.clearColor;   // the card itself lights up (see -setHighlighted:)
    self.selectedBackgroundView = hl;
    _cardBG = [UIView new];
    _cardBG.backgroundColor = MVColorItemCard;
    _cardBG.layer.cornerRadius = 10;
    _cardBG.layer.borderWidth = 1;                         // viền mảnh quanh mỗi tin
    _cardBG.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.09].CGColor;
    _cardBG.layer.cornerCurve = kCACornerCurveContinuous;
    _cardBG.clipsToBounds = YES;
    _cardBG.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_cardBG];
    _stripe = [UIView new];
    _stripe.translatesAutoresizingMaskIntoConstraints = NO;
    [_cardBG addSubview:_stripe];
    [NSLayoutConstraint activateConstraints:@[
        [_cardBG.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:3],
        [_cardBG.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-4],
        (_cardTopC = [_cardBG.topAnchor constraintEqualToAnchor:cv.topAnchor constant:2]),
        (_cardBotC = [_cardBG.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-2]),
        [_stripe.leadingAnchor constraintEqualToAnchor:_cardBG.leadingAnchor],
        [_stripe.topAnchor constraintEqualToAnchor:_cardBG.topAnchor],
        [_stripe.bottomAnchor constraintEqualToAnchor:_cardBG.bottomAnchor],
        [_stripe.widthAnchor constraintEqualToConstant:3],
    ]];

    _icon = [UIImageView new];
    _icon.layer.cornerRadius = 5;
    _icon.clipsToBounds = YES;
    _icon.contentMode = UIViewContentModeScaleAspectFit;

    _date = [UILabel new];
    _date.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    _date.textColor = UIColor.secondaryLabelColor;
    _date.textAlignment = NSTextAlignmentCenter;

    _number = [UILabel new];
    // số thứ tự trong vòng tròn tím (kiểu icon chức năng)
    _number.textColor = [UIColor colorWithRed:0x8F / 255.0 green:0xE3 / 255.0 blue:0x9B / 255.0 alpha:1];        // xanh lá
    _number.backgroundColor = [UIColor colorWithRed:0x0D / 255.0 green:0x24 / 255.0 blue:0x10 / 255.0 alpha:1];
    _number.layer.borderColor = [UIColor colorWithRed:0x3A / 255.0 green:0xA0 / 255.0 blue:0x4A / 255.0 alpha:1].CGColor;
    _number.layer.borderWidth = 1.3;
    _number.layer.cornerRadius = 10.5;
    _number.clipsToBounds = YES;
    _number.textAlignment = NSTextAlignmentCenter;
    _number.adjustsFontSizeToFitWidth = YES;
    _number.minimumScaleFactor = 0.6;

    _day = [UILabel new];
    _day.textColor = UIColor.secondaryLabelColor;
    _day.textAlignment = NSTextAlignmentCenter;

    _text = [UILabel new];
    _text.font = [UIFont systemFontOfSize:16];
    _text.numberOfLines = 3;

    _title = [MVPillLabel new];
    _title.numberOfLines = 1;
    _title.textColor = UIColor.whiteColor;
    _title.backgroundColor = [UIColor colorWithRed:0.10 green:0.36 blue:0.78 alpha:0.72]; // softer, still readable
    _title.layer.zPosition = 10;
    _title.layer.cornerRadius = 3;   // nearly square
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _title.layer.cornerCurve = kCACornerCurveContinuous;
    _title.clipsToBounds = YES;

    _thumb = [UIImageView new];
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    _thumb.clipsToBounds = YES;
    _thumb.layer.cornerRadius = 8;
    _thumb.backgroundColor = MVColorBadge;                // ô xám chờ ảnh (như các ô sau)
    _thumb2 = [UIImageView new]; _thumb3 = [UIImageView new]; _thumb4 = [UIImageView new]; _thumb5 = [UIImageView new];
    for (UIImageView *t in @[_thumb2, _thumb3, _thumb4, _thumb5]) {
        t.contentMode = UIViewContentModeScaleAspectFill;
        t.clipsToBounds = YES;
        t.layer.cornerRadius = 8;
        t.backgroundColor = MVColorBadge;
    }
    _check = [UIButton buttonWithType:UIButtonTypeSystem];
    _check.translatesAutoresizingMaskIntoConstraints = NO;
    _check.hidden = YES;
    _check.imageView.contentMode = UIViewContentModeScaleAspectFit;   // tròn hẳn, không bị kéo méo
    _check.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _check.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    [_check addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    _sideBox = [UIView new];
    _sideBox.translatesAutoresizingMaskIntoConstraints = NO;
    _sideBox.layer.cornerRadius = 10;
    _sideBox.layer.cornerCurve = kCACornerCurveContinuous;
    _sideBox.layer.borderWidth = 1.3;
    _sideBox.hidden = YES;
    [_sideBox addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_checkTapped)]];
    _sideSep = [UIView new];
    _sideSep.translatesAutoresizingMaskIntoConstraints = NO;
    _sideSep.userInteractionEnabled = NO;
    _sideSep.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
    _sideSep.hidden = YES;
    _grid = [UIView new];
    _grid.translatesAutoresizingMaskIntoConstraints = NO;
    _grid.layer.cornerRadius = 5;
    _grid.layer.borderWidth = 1.3;
    _grid.hidden = YES;
    UITapGestureRecognizer *gt = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_checkTapped)];
    gt.delegate = self;                                    // chạm vào nút (chia sẻ, ▲▼, tick) thì để nút xử lý
    [_grid addGestureRecognizer:gt];
    UILabel *(^chip)(void) = ^UILabel *{
        UILabel *l = [UILabel new];
        l.translatesAutoresizingMaskIntoConstraints = NO;
        l.textAlignment = NSTextAlignmentCenter;
        l.font = [UIFont monospacedDigitSystemFontOfSize:7.8 weight:UIFontWeightMedium];
        l.textColor = [UIColor colorWithWhite:0.66 alpha:1];
        l.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        l.layer.cornerRadius = 4;
        l.clipsToBounds = YES;
        l.adjustsFontSizeToFitWidth = YES;
        l.minimumScaleFactor = 0.7;
        return l;
    };
    _gDate = chip(); _gTime = chip();
    _gNum = chip();
    _gNum.font = [UIFont monospacedDigitSystemFontOfSize:7.8 weight:UIFontWeightBold];
    _gNum.textColor = [UIColor colorWithRed:0x8F / 255.0 green:0xE3 / 255.0 blue:0x9B / 255.0 alpha:1];
    _gNum.backgroundColor = [UIColor colorWithRed:0x0D / 255.0 green:0x24 / 255.0 blue:0x10 / 255.0 alpha:1];
    _gNum.layer.borderColor = [UIColor colorWithRed:0x3A / 255.0 green:0xA0 / 255.0 blue:0x4A / 255.0 alpha:1].CGColor;
    _gNum.layer.borderWidth = 1.3;
    _gIcon = [UIImageView new];
    _gIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _gIcon.contentMode = UIViewContentModeScaleAspectFill;
    _gIcon.layer.cornerRadius = 4;
    _gIcon.clipsToBounds = YES;
    _gCheck = [UIButton buttonWithType:UIButtonTypeSystem];
    _gCheck.translatesAutoresizingMaskIntoConstraints = NO;
    _gCheck.layer.cornerRadius = 4;
    _gCheck.layer.borderWidth = 1.5;
    _gCheck.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    [_gCheck addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    _gShare = [UIButton buttonWithType:UIButtonTypeSystem];
    _gShare.translatesAutoresizingMaskIntoConstraints = NO;
    [_gShare setImage:[UIImage systemImageNamed:@"square.and.arrow.up" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    _gShare.tintColor = [UIColor colorWithRed:0x6A / 255.0 green:0xA3 / 255.0 blue:1 alpha:1];
    _gShare.backgroundColor = [UIColor colorWithRed:0x0B / 255.0 green:0x1E / 255.0 blue:0x3A / 255.0 alpha:1];
    _gShare.layer.borderColor = [UIColor colorWithRed:0x2F / 255.0 green:0x6F / 255.0 blue:0xE0 / 255.0 alpha:1].CGColor;
    _gShare.layer.borderWidth = 1.3;
    _gShare.layer.cornerRadius = 4;
    [_gShare addTarget:self action:@selector(_shareTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *(^arrow)(NSString *, SEL) = ^UIButton *(NSString *sym, SEL sel) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        b.tintColor = [UIColor colorWithRed:0.79 green:0.76 blue:1.0 alpha:1];
        b.backgroundColor = [UIColor colorWithRed:0.114 green:0.10 blue:0.208 alpha:1];
        b.layer.borderColor = [UIColor colorWithRed:0.357 green:0.31 blue:0.84 alpha:1].CGColor;
        b.layer.borderWidth = 1.2;
        b.layer.cornerRadius = 3;
        [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    _gUp = arrow(@"chevron.up", @selector(_moveUpTapped));
    _gDown = arrow(@"chevron.down", @selector(_moveDownTapped));
    for (UIView *v in @[_gDate, _gTime, _gCheck, _gIcon, _gNum, _gShare, _gUp, _gDown]) [_grid addSubview:v];
    [self _buildGridConstraints];

    _badge = [UILabel new];
    _badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _badge.textColor = UIColor.secondaryLabelColor;
    _badge.backgroundColor = MVColorBadge;
    _badge.layer.cornerRadius = 5;
    _badge.clipsToBounds = YES;

    _pin = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"pin.fill"]];
    _pin.tintColor = UIColor.systemOrangeColor;

    _countBadge = [UILabel new];
    _countBadge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    _countBadge.textColor = UIColor.whiteColor;
    _countBadge.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.6];
    _countBadge.textAlignment = NSTextAlignmentCenter;
    _countBadge.layer.cornerRadius = 6;
    _countBadge.clipsToBounds = YES;
    _countBadge.translatesAutoresizingMaskIntoConstraints = NO;

    _imageInfo = [UILabel new];
    _imageInfo.font = [UIFont systemFontOfSize:13];
    _imageInfo.textColor = UIColor.secondaryLabelColor;
    _imageInfo.numberOfLines = 2;

    _shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightSemibold];
    [_shareButton setImage:[UIImage systemImageNamed:@"square.and.arrow.up" withConfiguration:sc] forState:UIControlStateNormal];
    _shareButton.tintColor = UIColor.systemBlueColor;
    _shareButton.backgroundColor = MVColorBadge;
    _shareButton.layer.cornerRadius = 10;
    _shareButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_shareButton addTarget:self action:@selector(_shareTapped) forControlEvents:UIControlEventTouchUpInside];

    _metaIcon = [UIImageView new];
    _metaIcon.layer.cornerRadius = 3.5;
    _metaIcon.clipsToBounds = YES;
    _metaIcon.contentMode = UIViewContentModeScaleAspectFit;
    _metaIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _metaLabel = [UILabel new];
    _metaLabel.textColor = UIColor.secondaryLabelColor;
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    _numberDivider = [UIView new];
    _numberDivider.backgroundColor = MVColorSeparator;

    for (UIView *v in @[_title, _number, _numberDivider, _day, _icon, _date, _text, _thumb, _thumb2, _thumb3, _thumb4, _thumb5, _imageInfo, _badge, _pin]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [cv addSubview:v];
    }

    [cv insertSubview:_sideBox aboveSubview:_cardBG];      // trên nền thẻ, dưới chữ/icon
    [cv addSubview:_countBadge];
    [cv addSubview:_check];
    [cv addSubview:_sideSep];
    [cv addSubview:_grid];
    [cv addSubview:_shareButton];
    [cv addSubview:_metaIcon];
    [cv addSubview:_metaLabel];
    _thumbHeight = [_thumb.heightAnchor constraintEqualToConstant:gThumbHeight];
    _thumbWidth  = [_thumb.widthAnchor constraintEqualToConstant:gThumbHeight * 1.5];
    NSLayoutConstraint *bottom = [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_date.bottomAnchor constant:4];
    _colBottomC = bottom;

    [NSLayoutConstraint activateConstraints:@[
        // Left column (52pt wide): date / small app icon / time
        [_number.centerXAnchor constraintEqualToAnchor:_check.centerXAnchor],   // dưới ô tick, cạnh cột giờ
        [_number.widthAnchor constraintEqualToConstant:21],
        [_number.heightAnchor constraintEqualToConstant:21],
        [_numberDivider.leadingAnchor constraintEqualToAnchor:_number.trailingAnchor],
        [_numberDivider.widthAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
        [_numberDivider.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4],
        [_numberDivider.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-4],
        (_columnLeading = [_day.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:25]),
        (_dayWidthC = [_day.widthAnchor constraintEqualToConstant:42]),
        [_day.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4],

        [_icon.centerXAnchor constraintEqualToAnchor:_day.centerXAnchor],
        [_icon.topAnchor constraintEqualToAnchor:_day.bottomAnchor constant:1],
        [_icon.widthAnchor constraintEqualToConstant:20],
        [_icon.heightAnchor constraintEqualToConstant:20],

        [_date.centerXAnchor constraintEqualToAnchor:_day.centerXAnchor],
        [_date.topAnchor constraintEqualToAnchor:_icon.bottomAnchor constant:1],
        [_date.widthAnchor constraintEqualToConstant:42],
        bottom,

        (_textLeadDay = [_text.leadingAnchor constraintEqualToAnchor:_day.trailingAnchor constant:6]),
        (_textTrailing = [_text.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8]),
        // Name floats over the bottom of the row (content stays readable at the top);
        // a named row is exactly as tall as an unnamed one
        [_title.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-3],
        [_title.leadingAnchor constraintEqualToAnchor:_text.leadingAnchor constant:-2],
        (_titleTrailC = [_title.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-10]), // full content width
        (_titleHeightC = [_title.heightAnchor constraintEqualToConstant:gTitleHeight]),
        (_textTopC = [_text.topAnchor constraintEqualToAnchor:cv.topAnchor constant:7]),
        (_textBottomA = [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_text.bottomAnchor constant:6]),

        [_thumb.leadingAnchor constraintEqualToAnchor:_text.leadingAnchor],
        (_thumbTopC = [_thumb.topAnchor constraintEqualToAnchor:_text.topAnchor]),
        _thumbHeight,
        _thumbWidth,
        (_g2 = [_thumb2.leadingAnchor constraintEqualToAnchor:_thumb.trailingAnchor constant:0]),
        (_g3 = [_thumb3.leadingAnchor constraintEqualToAnchor:_thumb2.trailingAnchor constant:0]),
        [_thumb2.topAnchor constraintEqualToAnchor:_thumb.topAnchor],
        [_thumb3.topAnchor constraintEqualToAnchor:_thumb.topAnchor],
        (_g4 = [_thumb4.leadingAnchor constraintEqualToAnchor:_thumb3.trailingAnchor constant:0]),
        [_thumb4.topAnchor constraintEqualToAnchor:_thumb.topAnchor],
        [_thumb4.heightAnchor constraintEqualToAnchor:_thumb.heightAnchor],
        (_w4 = [_thumb4.widthAnchor constraintEqualToConstant:0]),
        (_g5 = [_thumb5.leadingAnchor constraintEqualToAnchor:_thumb4.trailingAnchor constant:0]),
        [_thumb5.topAnchor constraintEqualToAnchor:_thumb.topAnchor],
        [_thumb5.heightAnchor constraintEqualToAnchor:_thumb.heightAnchor],
        (_w5 = [_thumb5.widthAnchor constraintEqualToConstant:0]),
        [_thumb2.heightAnchor constraintEqualToAnchor:_thumb.heightAnchor],
        [_thumb3.heightAnchor constraintEqualToAnchor:_thumb.heightAnchor],
        (_w2 = [_thumb2.widthAnchor constraintEqualToConstant:0]),
        (_w3 = [_thumb3.widthAnchor constraintEqualToConstant:0]),
        [_imageInfo.leadingAnchor constraintEqualToAnchor:_thumb5.trailingAnchor constant:8],
        [_countBadge.trailingAnchor constraintEqualToAnchor:_thumb5.trailingAnchor constant:-3],
        [_countBadge.bottomAnchor constraintEqualToAnchor:_thumb.bottomAnchor constant:-3],
        (_checkW = [_check.widthAnchor constraintEqualToConstant:0]),
        (_checkMidC = [_check.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor]),
        (_numMidC = [_number.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor]),
        [_check.heightAnchor constraintEqualToConstant:24],
        [_sideBox.topAnchor constraintEqualToAnchor:cv.topAnchor constant:6],
        [_sideBox.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-6],
        [_sideBox.leadingAnchor constraintEqualToAnchor:_check.leadingAnchor constant:-5],
        [_sideSep.centerXAnchor constraintEqualToAnchor:_check.centerXAnchor],
        [_sideSep.widthAnchor constraintEqualToConstant:18],
        [_sideSep.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
        [_sideSep.topAnchor constraintEqualToAnchor:_check.bottomAnchor constant:4],
        [_countBadge.heightAnchor constraintEqualToConstant:18],
        [_countBadge.widthAnchor constraintGreaterThanOrEqualToConstant:26],
        [_imageInfo.centerYAnchor constraintEqualToAnchor:_thumb.centerYAnchor],
        (_infoTrailC = [_imageInfo.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-10]),
        [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_thumb.bottomAnchor constant:5],

        // share: right edge, level with the photo
        (_shareTrailC = [_shareButton.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8]),
        (_shareBottomC = [_shareButton.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-5]),
        [_shareButton.widthAnchor constraintEqualToConstant:20],
        [_shareButton.heightAnchor constraintEqualToConstant:20],

        [_badge.topAnchor constraintEqualToAnchor:cv.topAnchor constant:3],
        (_badgeTrailC = [_badge.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8]),
        [_badge.widthAnchor constraintLessThanOrEqualToConstant:140],

        [_pin.centerXAnchor constraintEqualToAnchor:_icon.leadingAnchor],
        [_pin.centerYAnchor constraintEqualToAnchor:_icon.topAnchor],
        [_pin.widthAnchor constraintEqualToConstant:12],
        [_pin.heightAnchor constraintEqualToConstant:12],
    ]];
    // bottom-right info line (style 0)
    _textBottomB = [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_text.bottomAnchor constant:22];
    _metaToCV    = [_metaLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-5];
    _metaToTitle = [_metaLabel.bottomAnchor constraintEqualToAnchor:_title.topAnchor constant:-1];
    _metaToShare = [_metaLabel.trailingAnchor constraintEqualToAnchor:_shareButton.leadingAnchor constant:-6];
    _metaToEdge  = [_metaLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-10];
    _textLeadEdge = [_text.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:31];
    _checkRightC = [_check.trailingAnchor constraintEqualToAnchor:_day.leadingAnchor constant:-4];   // ngay bên trái cột giờ
    _checkEdgeC = [_check.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-6];
    _checkUpC = [_check.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor constant:-15];
    // kiểu khung lưới: chữ / ảnh căn giữa chiều cao dòng (ngang khung bên phải)
    _textMidC = [_text.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor];
    _textMidC.priority = UILayoutPriorityDefaultHigh;
    _textMinTopC = [_text.topAnchor constraintGreaterThanOrEqualToAnchor:cv.topAnchor constant:7];
    _thumbMidC = [_thumb.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor];
    _numBelowC = [_number.topAnchor constraintEqualToAnchor:_check.bottomAnchor constant:8];
    _leftOnly = @[[_sideBox.trailingAnchor constraintEqualToAnchor:_check.trailingAnchor constant:5], _columnLeading, _textLeadDay, _textTrailing, _titleTrailC, _infoTrailC, _shareTrailC, _shareBottomC, _badgeTrailC, _checkEdgeC];
    _gridTrailC = [_grid.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-6];
    _gridLeadC = [_grid.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:6];
    _rightOnly = @[
        _textLeadEdge,
        (_gridMidYC = [_grid.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor]),
        [cv.heightAnchor constraintGreaterThanOrEqualToAnchor:_grid.heightAnchor constant:10],
        [_sideBox.trailingAnchor constraintEqualToAnchor:_day.trailingAnchor constant:3],
        _checkRightC,
        [_day.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-6],
        (_textTrailRight = [_text.trailingAnchor constraintEqualToAnchor:_day.leadingAnchor constant:-4]),
        (_titleTrailRight = [_title.trailingAnchor constraintEqualToAnchor:_day.leadingAnchor constant:-4]),
        (_infoTrailRight = [_imageInfo.trailingAnchor constraintLessThanOrEqualToAnchor:_day.leadingAnchor constant:-4]),
        (_badgeTrailRight = [_badge.trailingAnchor constraintEqualToAnchor:_day.leadingAnchor constant:-4]),
        [_shareButton.centerXAnchor constraintEqualToAnchor:_day.centerXAnchor],
        [_shareButton.topAnchor constraintEqualToAnchor:_date.bottomAnchor constant:3],
        [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_shareButton.bottomAnchor constant:4],
    ];
    [NSLayoutConstraint activateConstraints:@[
        [_metaIcon.trailingAnchor constraintEqualToAnchor:_metaLabel.leadingAnchor constant:-4],
        [_metaIcon.centerYAnchor constraintEqualToAnchor:_metaLabel.centerYAnchor],
        [_metaIcon.widthAnchor constraintEqualToConstant:14],
        [_metaIcon.heightAnchor constraintEqualToConstant:14],
    ]];
    return self;
}

- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName {
    [self configureWithItem:item folderName:folderName number:0];
}

- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName number:(NSInteger)number {
    BOOL showNumber = gShowNumbers && number > 0;
    _number.hidden = !showNumber;
    [self _updateSideColumn];
    _numberDivider.hidden = YES;                      // vòng tròn thay cho vạch ngăn
    _number.text = showNumber ? [NSString stringWithFormat:@"%ld", (long)number] : nil;
    _number.font = [UIFont monospacedDigitSystemFontOfSize:(number >= 100 ? 7.5 : 9) weight:UIFontWeightBold];
    _columnLeading.constant = 3;                       // số thứ tự đã sang cột bên phải

    static NSDateFormatter *day, *year, *time;
    if (!day) {
        day  = [NSDateFormatter new]; day.dateFormat  = @"dd/MM";
        year = [NSDateFormatter new]; year.dateFormat = @"dd/MM/yy";
        time = [NSDateFormatter new]; time.dateFormat = @"HH:mm";
    }
    // Always show the date (above the icon) and the time (below)
    BOOL thisYear = [NSCalendar.currentCalendar isDate:item.date equalToDate:[NSDate date] toUnitGranularity:NSCalendarUnitYear];
    _day.text = [(thisYear ? day : year) stringFromDate:item.date];
    _date.text = [time stringFromDate:item.date];

    UIImage *appIcon = [MVStore iconForBundleID:item.sourceApp];
    _icon.image = appIcon ?: [UIImage systemImageNamed:@"app.dashed"];

    // "Vị trí ngày giờ": 0 = one small line at the bottom right, content gets the full width
    BOOL corner = gMetaStyle == 0;
    _day.hidden = _icon.hidden = _date.hidden = corner;
    _metaIcon.hidden = _metaLabel.hidden = !corner;
    _dayWidthC.constant = corner ? 0 : 42;
    _colBottomC.active = !corner;
    _metaIcon.image = _icon.image;
    _metaLabel.font = [UIFont monospacedDigitSystemFontOfSize:MAX(6, gFontSize - 4) weight:UIFontWeightRegular];
    _metaLabel.text = [NSString stringWithFormat:@"%@ · %@", _day.text, _date.text];

    // Apply the font size chosen in Settings
    _text.font = [UIFont systemFontOfSize:gFontSize];
    _imageInfo.font = [UIFont systemFontOfSize:MAX(6, gFontSize - 2)];
    _date.font = [UIFont monospacedDigitSystemFontOfSize:MAX(6, gFontSize - 4) weight:UIFontWeightRegular];
    _day.font = [UIFont monospacedDigitSystemFontOfSize:MAX(6, gFontSize - 4) weight:UIFontWeightSemibold];
    _badge.font = [UIFont systemFontOfSize:MAX(6, gFontSize - 3) weight:UIFontWeightMedium];

    BOOL isImage = item.type == MVItemTypeImage;
    _thumb.hidden = !isImage;
    _shareButton.hidden = item.imageCount == 0 && item.text.length == 0;   // tin chữ cũng có nút chia sẻ
    _gDate.text = _day.text;
    _gTime.text = _date.text;
    _gIcon.image = _icon.image;
    _gNum.text = showNumber ? [NSString stringWithFormat:@"%ld", (long)number] : nil;
    _gNum.hidden = !showNumber;
    _gShare.hidden = _shareButton.hidden;
    // the share button sits at the bottom right; in the corner style the date line goes left of it
    _textTrailing.constant = (!_shareButton.hidden && !corner) ? -30 : -8;
    _textBottomA.active = !corner || isImage;
    _textBottomB.active = corner && !isImage;
    BOOL hasTitle = item.title.length > 0;
    _metaToCV.active = corner && !hasTitle;
    _metaToTitle.active = corner && hasTitle;
    _metaToShare.active = corner && !_shareButton.hidden;
    _metaToEdge.active = corner && _shareButton.hidden;
    _shareBottomC.constant = (corner && hasTitle) ? -(gTitleHeight + 4) : -5;

    // style 2: column on the right (share button under it), content starts at the left edge
    BOOL right = gMetaStyle == 2;
    _textLeadEdge.constant = (right && gGridLeft) ? 6 + _gridW + 6 : 3 + 8;
    if (right) {
        [NSLayoutConstraint deactivateConstraints:_leftOnly];
        [NSLayoutConstraint activateConstraints:_rightOnly];
        _gridMidYC.active = gGridPos < 2;
    } else {
        _gridTrailC.active = _gridLeadC.active = NO;
        [NSLayoutConstraint deactivateConstraints:_rightOnly];
        [NSLayoutConstraint activateConstraints:_leftOnly];
        _textTrailing.constant = (!_shareButton.hidden && !corner) ? -30 : -8;
    }
    _imageInfo.hidden = !isImage;
    _imageCount = isImage ? item.imageCount : 0;
    _countBadge.hidden = _imageCount < 2;
    _countBadge.text = [NSString stringWithFormat:@" ×%lu ", (unsigned long)_imageCount];
    _thumbHeight.constant = isImage ? gThumbHeight : 0;
    int tab = self.favoritesLayout ? 1 : 0;              // "Khung ảnh" riêng từng tab
    NSUInteger shown3 = isImage ? MIN(_imageCount, (NSUInteger)gPhotoCount[tab]) : 0;
    _photoShown = shown3; _photoRow = isImage; _photoNumber = showNumber;
    _thumbHeight.constant = isImage ? gPhotoH[tab] : 0;
    [self _layoutPhotos];
    _thumb2.hidden = shown3 < 2;
    _thumb3.hidden = shown3 < 3;
    _thumb4.hidden = shown3 < 4;
    _thumb5.hidden = shown3 < 5;
    if (isImage) _imageInfo.hidden = shown3 >= 2;      // khung nhiều ảnh: chỉ để nhãn ×n trên ảnh
    _thumb2.image = _thumb3.image = _thumb4.image = _thumb5.image = nil;
    _text.hidden = isImage;
    _currentUID = item.uid;
    _thumb.image = nil;
    _imageInfo.text = nil;
    if (isImage) [self _loadThumbnailForItem:item];
    NSString *shown = isImage ? nil : MVDisplayText(item.text);
    _text.text = shown;
    BOOL named = item.title.length > 0;
    _title.text = named ? item.title : nil;
    _title.font = [UIFont systemFontOfSize:gTitleFontSize weight:UIFontWeightBold];
    _title.hidden = !named;
    _titleHeightC.constant = gTitleHeight;
    _title.backgroundColor = [UIColor colorWithRed:0.10 green:0.36 blue:0.78 alpha:gTitleOpacity];
    [_title invalidateIntrinsicContentSize];
    _text.numberOfLines = gContentLines;
    [self.contentView bringSubviewToFront:_title];
    _text.textColor = item.type == MVItemTypeURL ? UIColor.linkColor : UIColor.labelColor;
    // Small markers in front of the text: 📎 photos attached, 📝 private note, {} template, ⚡ shortcut
    if (!isImage) {
        NSMutableString *tags = [NSMutableString string];
        if (item.isBundle) [tags appendFormat:@"📎%lu ảnh  ", (unsigned long)item.imageCount];
        if (item.templateFields.count) [tags appendString:@"{mẫu}  "];
        if (item.shortcut.length) [tags appendFormat:@"⚡%@  ", item.shortcut];
        if (item.note.length) [tags appendString:@"📝  "];
        NSDictionary *base = @{ NSFontAttributeName: _text.font, NSForegroundColorAttributeName: _text.textColor };
        BOOL styled = gTitleStyle[self.favoritesLayout ? 1 : 0] > 0 && item.type != MVItemTypeURL;
        if (tags.length || styled) {
            NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:tags attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:MAX(7, gFontSize - 2) weight:UIFontWeightSemibold],
                NSForegroundColorAttributeName: UIColor.systemTealColor }];
            [a appendAttributedString:(styled ? [self _styledText:shown base:base]
                                              : [[NSAttributedString alloc] initWithString:shown ?: @"" attributes:base])];
            _text.attributedText = a;
        }
    }

    _pin.hidden = !item.pinned;

    if (folderName.length) {
        _badge.hidden = NO;
        _badge.text = [NSString stringWithFormat:@" 📁 %@ ", folderName];
    } else {
        _badge.hidden = YES;
    }
}

+ (void)setMetaStyle:(NSInteger)style { gMetaStyle = style; }
+ (void)setContentLines:(NSInteger)n { gContentLines = MIN(MAX(n, 1), 12); }
+ (void)setShowNumbers:(BOOL)show { gShowNumbers = show; }

+ (void)setFontSize:(CGFloat)size { gFontSizeA[0] = MIN(MAX(size, 7), 15); }
+ (void)setTitleFontSize:(CGFloat)size { gTitleFontSizeA[0] = MIN(MAX(size, 7), 18); }
+ (void)setFontSize:(CGFloat)size favorites:(BOOL)fav { gFontSizeA[fav ? 1 : 0] = MIN(MAX(size, 7), 15); }
+ (void)setTitleFontSize:(CGFloat)size favorites:(BOOL)fav { gTitleFontSizeA[fav ? 1 : 0] = MIN(MAX(size, 7), 18); }
+ (void)setTitleHeight:(CGFloat)h { gTitleHeight = MIN(MAX(h, 14), 40); }
+ (void)setTitleOpacity:(CGFloat)percent { gTitleOpacity = MIN(MAX(percent, 10), 100) / 100.0; }
+ (CGFloat)fontSize { return gFontSizeA[0]; }

// Lưới bên phải theo cỡ ô trong Cài đặt ("Cỡ ô khung bên phải")
- (void)_buildGridConstraints {
    const CGFloat P = 5, S = gGridCell, G = 5, C2 = P + S + G, D = MAX(13, round(S * 0.58));
    const CGFloat A = MAX(16, round(S * 0.7)), C3 = C2 + S + G;         // cột ▲▼ (to hơn cho dễ bấm)
    const CGFloat W = C3 + A + P, DW = floor((W - 2 * P - G) / 2);       // ngày / giờ chia đều cả bề ngang
    if (gGridPos >= 2 && (_grid.superview != self.contentView || _text.superview != self.contentView)) {
        _gridLaidCell = 0;      // thanh trên / dưới cần khung đã nằm trong ô: dựng lại sau (khi cấu hình ô)
        return;
    }
    _gridLaidCell = S;
    _gridLaidPos = gGridPos;
    [NSLayoutConstraint deactivateConstraints:_gridCons ?: @[]];
    _timeToEdgeC.active = NO; _timeToEdgeC = nil; _timeToDateC = nil;
    _gDate.hidden = _gTime.hidden = NO;
    if (gGridPos < 2) for (UIView *v in @[_gIcon, _gTime, _gDate]) if (v.superview != _grid) [_grid addSubview:v];
    if (gGridPos >= 2) { [self _buildBarConstraints]; return; }
    _gridW = W;
    _gridCons = @[
        [_grid.widthAnchor constraintEqualToConstant:W],
        [_grid.heightAnchor constraintEqualToConstant:P + D + G + S + G + S + P],
        [_gDate.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:P],
        [_gTime.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:P + DW + G],
        [_gUp.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:C3],
        [_gDown.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:C3],
        [_gUp.topAnchor constraintEqualToAnchor:_gCheck.topAnchor],
        [_gDown.topAnchor constraintEqualToAnchor:_gNum.topAnchor],
        [_gUp.widthAnchor constraintEqualToConstant:A], [_gUp.heightAnchor constraintEqualToConstant:S],
        [_gDown.widthAnchor constraintEqualToConstant:A], [_gDown.heightAnchor constraintEqualToConstant:S],
        [_gDate.topAnchor constraintEqualToAnchor:_grid.topAnchor constant:P],
        [_gTime.topAnchor constraintEqualToAnchor:_grid.topAnchor constant:P],
        [_gDate.widthAnchor constraintEqualToConstant:DW], [_gDate.heightAnchor constraintEqualToConstant:D],
        [_gTime.widthAnchor constraintEqualToConstant:DW], [_gTime.heightAnchor constraintEqualToConstant:D],
        [_gCheck.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:P],
        [_gIcon.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:C2],
        [_gCheck.topAnchor constraintEqualToAnchor:_gDate.bottomAnchor constant:G],
        [_gIcon.topAnchor constraintEqualToAnchor:_gDate.bottomAnchor constant:G],
        [_gNum.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:P],
        [_gShare.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:C2],
        [_gNum.topAnchor constraintEqualToAnchor:_gCheck.bottomAnchor constant:G],
        [_gShare.topAnchor constraintEqualToAnchor:_gCheck.bottomAnchor constant:G],
        [_gCheck.widthAnchor constraintEqualToConstant:S], [_gCheck.heightAnchor constraintEqualToConstant:S],
        [_gIcon.widthAnchor constraintEqualToConstant:S], [_gIcon.heightAnchor constraintEqualToConstant:S],
        [_gNum.widthAnchor constraintEqualToConstant:S], [_gNum.heightAnchor constraintEqualToConstant:S],
        [_gShare.widthAnchor constraintEqualToConstant:S], [_gShare.heightAnchor constraintEqualToConstant:S],
    ];
    [NSLayoutConstraint activateConstraints:_gridCons];
    CGFloat fs = MAX(6.5, S * 0.3);
    _gDate.font = _gTime.font = [UIFont monospacedDigitSystemFontOfSize:fs weight:UIFontWeightMedium];
    _gNum.font = [UIFont monospacedDigitSystemFontOfSize:fs weight:UIFontWeightBold];
    _gCheck.titleLabel.font = [UIFont systemFontOfSize:MAX(9, S * 0.46) weight:UIFontWeightBold];
}

// Khung ảnh: các ảnh chia đều bề ngang còn lại của dòng (đổi theo khi kéo cột thư mục)
- (void)_layoutPhotos {
    CGFloat rowW = self.bounds.size.width > 50 ? self.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    _photoLaidW = rowW;
    NSArray<NSLayoutConstraint *> *ws = @[_w2, _w3, _w4, _w5], *gs = @[_g2, _g3, _g4, _g5];
    for (NSLayoutConstraint *c in ws) c.constant = 0;
    for (NSLayoutConstraint *c in gs) c.constant = 0;
    if (!_photoRow) { _thumbWidth.constant = 0; return; }
    CGFloat frameW = gMetaStyle == 2 && gGridPos >= 2 ? rowW - 11 - 14 - kBarCol - 6
                   : gMetaStyle == 2 ? rowW - 11 - (_gridW + 12) - 6
                                     : rowW - 11 - 52 - (_checkW.constant > 0 ? (_sideBox.hidden ? 30 : 40) : 4) - 10;   // lề · khung / cột giờ · lề
    NSUInteger n = MAX(_photoShown, (NSUInteger)1);
    if (n == 1) {                                         // 1 ảnh: khung rộng 1,5 lần chiều cao, chừa chỗ cho chữ
        _thumbWidth.constant = floor(MIN(_thumbHeight.constant * 1.5, frameW - 90));
        return;
    }
    CGFloat w = MAX(24, floor((frameW - 3 * (n - 1)) / n));
    _thumbWidth.constant = w;
    for (NSUInteger k = 1; k < n; k++) { ws[k - 1].constant = w; gs[k - 1].constant = 3; }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (gGridPos >= 2 && gMetaStyle == 2) {
        BOOL dh = _gDate.hidden, th = _gTime.hidden;
        [self _fitBarDates];
        if (dh != _gDate.hidden || th != _gTime.hidden) [self setNeedsLayout];
    }
    if (_photoRow && fabs(self.bounds.size.width - _photoLaidW) > 0.5) {   // bề ngang đổi (kéo cột thư mục, xoay…)
        [self _layoutPhotos];
        [self setNeedsLayout];
    }
}

+ (void)setGridOnLeft:(BOOL)left { gGridPosA[0] = gGridPosA[1] = left ? 1 : 0; }
+ (void)setGridPosition:(NSInteger)pos { gGridPosA[0] = gGridPosA[1] = MIN(MAX(pos, 0), 3); }
+ (void)setGridPosition:(NSInteger)pos favorites:(BOOL)fav { gGridPosA[fav ? 1 : 0] = MIN(MAX(pos, 0), 3); }

// Kiểu thanh (trên / dưới tin): thanh gồm [STT][tick][chia sẻ] ……… [▲][▼]
// và một cột nhỏ bên phải nội dung: icon app, giờ, ngày xếp dọc.
- (void)_buildBarConstraints {
    UIView *cv = self.contentView;
    const CGFloat S = round(gGridCell * 0.85), P = 3, G = 4, A = MAX(24, round(S * 1.1)), DH = MAX(16, round(S * 0.75));
    _gridW = 0;
    _barCell = S; _barArrow = A; _barDW = kBarCol;
    _timeToDateC = nil; _timeToEdgeC = nil;
    for (UIView *v in @[_gIcon, _gTime, _gDate]) { [cv addSubview:v]; v.hidden = NO; }   // cột bên phải nằm ngoài thanh
    NSMutableArray *c = [NSMutableArray arrayWithArray:@[
        [_grid.heightAnchor constraintEqualToConstant:S + 2 * P],
        [_grid.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:8],
        [_grid.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8],
        (gGridPos == 2 ? [_grid.topAnchor constraintEqualToAnchor:cv.topAnchor constant:6]
                       : [_grid.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-6]),
        [_gNum.leadingAnchor constraintEqualToAnchor:_grid.leadingAnchor constant:P],
        [_gCheck.leadingAnchor constraintEqualToAnchor:_gNum.trailingAnchor constant:G],
        [_gShare.leadingAnchor constraintEqualToAnchor:_gCheck.trailingAnchor constant:G],
        [_gDown.trailingAnchor constraintEqualToAnchor:_grid.trailingAnchor constant:-P],
        [_gUp.trailingAnchor constraintEqualToAnchor:_gDown.leadingAnchor constant:-G],
        // cột phải
        [_gIcon.centerXAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8 - kBarCol / 2],
        (gGridPos == 2 ? [_gIcon.topAnchor constraintEqualToAnchor:_grid.bottomAnchor constant:6]
                       : [_gIcon.topAnchor constraintEqualToAnchor:cv.topAnchor constant:7]),
        [_gIcon.widthAnchor constraintEqualToConstant:S], [_gIcon.heightAnchor constraintEqualToConstant:S],
        [_gTime.topAnchor constraintEqualToAnchor:_gIcon.bottomAnchor constant:3],
        [_gDate.topAnchor constraintEqualToAnchor:_gTime.bottomAnchor constant:3],
    ]];
    for (UIView *v in @[_gTime, _gDate]) {
        [c addObject:[v.centerXAnchor constraintEqualToAnchor:_gIcon.centerXAnchor]];
        [c addObject:[v.widthAnchor constraintEqualToConstant:kBarCol]];
        [c addObject:[v.heightAnchor constraintEqualToConstant:DH]];
    }
    for (UIView *v in @[_gCheck, _gNum, _gShare]) {
        [c addObject:[v.widthAnchor constraintEqualToConstant:S]];
        [c addObject:[v.heightAnchor constraintEqualToConstant:S]];
        [c addObject:[v.centerYAnchor constraintEqualToAnchor:_grid.centerYAnchor]];
    }
    for (UIView *v in @[_gUp, _gDown]) {
        [c addObject:[v.widthAnchor constraintEqualToConstant:A]];
        [c addObject:[v.heightAnchor constraintEqualToConstant:S]];
        [c addObject:[v.centerYAnchor constraintEqualToAnchor:_grid.centerYAnchor]];
    }
    if (gGridPos == 2) {
        [c addObject:[_text.topAnchor constraintEqualToAnchor:_grid.bottomAnchor constant:6]];
        [c addObject:[cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_gDate.bottomAnchor constant:6]];
    } else {
        [c addObject:[_grid.topAnchor constraintGreaterThanOrEqualToAnchor:_text.bottomAnchor constant:6]];
        [c addObject:[_grid.topAnchor constraintGreaterThanOrEqualToAnchor:_thumb.bottomAnchor constant:6]];
        [c addObject:[_grid.topAnchor constraintGreaterThanOrEqualToAnchor:_gDate.bottomAnchor constant:6]];
    }
    _gridCons = c;
    [NSLayoutConstraint activateConstraints:_gridCons];
    _gDate.font = _gTime.font = [UIFont monospacedDigitSystemFontOfSize:MAX(7.5, DH * 0.5) weight:UIFontWeightSemibold];
    _gNum.font = [UIFont monospacedDigitSystemFontOfSize:MAX(6.5, S * 0.32) weight:UIFontWeightBold];
    _gCheck.titleLabel.font = [UIFont systemFontOfSize:MAX(9, S * 0.48) weight:UIFontWeightBold];
}

// Chật thì ẩn ngày trước, rồi đến giờ — không bao giờ đè lên các nút
- (void)_fitBarDates {
    if (gGridPos < 2 || _grid.hidden || !_timeToDateC) return;
    CGFloat w = _grid.bounds.size.width > 50 ? _grid.bounds.size.width : self.contentView.bounds.size.width - 16;
    CGFloat used = 3 + _barCell * 4 + _barArrow * 2 + 4 * 5 + 3;
    CGFloat room = w - used;
    BOOL showDate = room >= 2 * (_barDW + 4) + 4, showTime = room >= _barDW + 8;
    _gDate.hidden = !showDate;
    _gTime.hidden = !showTime;
    _timeToDateC.active = showDate;
    _timeToEdgeC.active = !showDate;
}

#pragma mark - Kiểu tiêu đề (dòng đầu của tin chữ)

// 0 thường · 1 đậm · 2 icon + chữ màu · 3 ô màu có viền · 4 ô màu + tiêu đề xanh ngọc · 5 ô màu đặc
static NSArray<NSString *> *gPlaceNames;
+ (void)setTitleStyle:(NSInteger)style favorites:(BOOL)fav { gTitleStyle[fav ? 1 : 0] = MIN(MAX(style, 0), 5); }
+ (void)setPlaceNames:(NSArray<NSString *> *)names {
    // tên dài trước để "Mỗ Lao" không ăn mất "KĐT Mỗ Lao"
    gPlaceNames = [names sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return a.length > b.length ? NSOrderedAscending : a.length < b.length ? NSOrderedDescending : NSOrderedSame; }];
}

static UIColor *MVHexC(unsigned int h) { return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1]; }

// Ô màu nhỏ (icon + số liệu) vẽ thành ảnh để chèn vào dòng chữ
static NSTextAttachment *MVPill(NSString *s, unsigned int fg, unsigned int bg, unsigned int border, BOOL solid, UIFont *font) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSString *key = [NSString stringWithFormat:@"%@|%x|%d|%.1f", s, fg, solid, font.pointSize];
    UIImage *img = [cache objectForKey:key];
    UIFont *f = [UIFont systemFontOfSize:MAX(7, font.pointSize - 1) weight:UIFontWeightBold];
    UIColor *fill = solid ? MVHexC(border) : MVHexC(bg), *ink = solid ? UIColor.whiteColor : MVHexC(fg);
    if (!img) {
        NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: ink };
        CGSize ts = [s sizeWithAttributes:at];
        CGSize size = CGSizeMake(ceil(ts.width) + 10, ceil(f.lineHeight) + 2);
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectInset((CGRect){CGPointZero, size}, 0.5, 0.5) cornerRadius:3];
            [fill setFill]; [p fill];
            if (!solid) { [MVHexC(border) setStroke]; p.lineWidth = 1; [p stroke]; }
            [s drawAtPoint:CGPointMake(5, (size.height - ts.height) / 2) withAttributes:at];
        }];
        [cache setObject:img forKey:key];
    }
    NSTextAttachment *a = [NSTextAttachment new];
    a.image = img;
    a.bounds = CGRectMake(0, round((font.capHeight - img.size.height) / 2), img.size.width, img.size.height);
    return a;
}

typedef struct { NSRange r; int kind; } MVHit;   // 0 giá, 1 m², 2 tầng, 3 khu vực

- (NSAttributedString *)_styledText:(NSString *)shown base:(NSDictionary *)base {
    NSInteger st = gTitleStyle[self.favoritesLayout ? 1 : 0];
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:shown ?: @"" attributes:base];
    if (st == 0 || !shown.length) return out;
    NSRange nl = [shown rangeOfString:@"\n"];
    NSRange line = NSMakeRange(0, nl.location == NSNotFound ? shown.length : nl.location);
    NSString *title = [shown substringWithRange:line];
    UIFont *bf = base[NSFontAttributeName];
    UIFont *tf = [UIFont systemFontOfSize:bf.pointSize + 1 weight:UIFontWeightBold];
    UIColor *titleColor = st == 4 ? MVHexC(0x3FE0C5) : UIColor.whiteColor;
    // các dòng sau mờ đi một chút để tiêu đề nổi lên
    if (line.length < shown.length)
        [out addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.68 alpha:1] range:NSMakeRange(NSMaxRange(line), shown.length - NSMaxRange(line))];
    [out addAttributes:@{ NSFontAttributeName: tf, NSForegroundColorAttributeName: titleColor } range:line];
    if (st == 1) return out;

    static NSRegularExpression *rx[3];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSRegularExpressionOptions o = NSRegularExpressionCaseInsensitive;
        rx[0] = [NSRegularExpression regularExpressionWithPattern:@"\\d+(?:[.,]\\d+)?\\s*(?:triệu|tr|tỷ|tỉ)\\d?(?:\\s*/\\s*(?:tháng|th))?(?![\\p{L}\\d])" options:o error:nil];
        rx[1] = [NSRegularExpression regularExpressionWithPattern:@"\\d+(?:[.,]\\d+)?\\s*(?:m²|m2|m\\^2)(?![\\p{L}\\d])" options:o error:nil];
        rx[2] = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\d.,])\\d{1,2}(?:[.,]5)?\\s*(?:tầng|t)(?![\\p{L}\\d])" options:o error:nil];
    });
    MVHit hits[8]; int n = 0;
    for (int k = 0; k < 3 && n < 8; k++) {
        NSTextCheckingResult *m = [rx[k] firstMatchInString:title options:0 range:NSMakeRange(0, title.length)];
        if (m) hits[n++] = (MVHit){ m.range, k };
    }
    for (NSString *p in gPlaceNames) {
        if (n >= 8) break;
        if (p.length < 3) continue;
        NSRange r = [title rangeOfString:p options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
        if (r.location != NSNotFound) { hits[n++] = (MVHit){ r, 3 }; break; }
    }
    // sắp theo vị trí, bỏ chỗ chồng nhau, thay từ cuối lên để không lệch vị trí
    for (int i = 0; i < n; i++) for (int j = i + 1; j < n; j++) if (hits[j].r.location < hits[i].r.location) { MVHit t = hits[i]; hits[i] = hits[j]; hits[j] = t; }
    static const unsigned int FG[4] = { 0x8FE39B, 0x6AA3FF, 0xC9C2FF, 0xFFA45C };
    static const unsigned int BG[4] = { 0x0D2410, 0x0B1E3A, 0x1D1A35, 0x2B1606 };
    static const unsigned int BD[4] = { 0x3AA04A, 0x2F6FE0, 0x5B4FD6, 0xD9772A };
    NSArray *icons = @[@"💰", @"📐", @"🏢", @"📍"];
    NSUInteger lastEnd = NSUIntegerMax;
    for (int i = n - 1; i >= 0; i--) {
        NSRange r = hits[i].r;
        if (i + 1 < n && NSMaxRange(r) > hits[i + 1].r.location) continue;    // chồng lên chỗ sau
        (void)lastEnd;
        int k = hits[i].kind;
        NSString *txt = [NSString stringWithFormat:@"%@ %@", icons[k], [title substringWithRange:r]];
        if (st == 2) {
            [out replaceCharactersInRange:r withAttributedString:[[NSAttributedString alloc] initWithString:txt attributes:@{
                NSFontAttributeName: tf, NSForegroundColorAttributeName: MVHexC(FG[k]) }]];
        } else {
            NSTextAttachment *a = MVPill(txt, FG[k], BG[k], BD[k], st == 5, tf);
            [out replaceCharactersInRange:r withAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        }
    }
    return out;
}


// Ghép cặp: 1 = tin trên của cặp, 2 = tin dưới (2 thẻ dính liền, viền hồng), 3 = chỗ lệch cặp (viền đỏ)
- (void)setPairState:(NSInteger)st {
    _pairState = st;
    _cardTopC.constant = st == 2 ? 0 : 2;
    _cardBotC.constant = st == 1 ? 0 : -2;
    CACornerMask top = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner, bot = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    _cardBG.layer.maskedCorners = st == 1 ? top : st == 2 ? bot : (top | bot);
    if (st == 1 || st == 2) {
        _cardBG.layer.borderWidth = 1.2;
        _cardBG.layer.borderColor = [UIColor colorWithRed:0.88 green:0.34 blue:0.48 alpha:0.55].CGColor;
    } else if (st == 3) {
        _cardBG.layer.borderWidth = 1.6;
        _cardBG.layer.borderColor = [UIColor colorWithRed:1.0 green:0.30 blue:0.30 alpha:0.9].CGColor;
    } else {
        _cardBG.layer.borderWidth = 1;
        _cardBG.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.09].CGColor;
    }
}

+ (void)setGridCellSize:(CGFloat)size { gGridCell = MIN(MAX(size, 20), 34); }

+ (void)setPhotoCount:(NSInteger)count height:(CGFloat)h width:(CGFloat)w favorites:(BOOL)fav {
    int k = fav ? 1 : 0;
    gPhotoCount[k] = MIN(MAX(count, 1), 5);
    gPhotoH[k] = MIN(MAX(h, 30), 160);
    gPhotoW[k] = MIN(MAX(w, 24), 200);
    [MVThumbCache() removeAllObjects];
}

+ (void)setThumbnailHeight:(CGFloat)height {
    if (height != gThumbHeight) [MVThumbCache() removeAllObjects];
    gThumbHeight = height;
}

- (void)_showInfoForUID:(NSString *)uid {
    NSValue *v = MVSizeCache()[uid];
    NSString *title = _imageCount > 1 ? [NSString stringWithFormat:@"%lu hình ảnh", (unsigned long)_imageCount] : @"Hình ảnh";
    if (!v) { _imageInfo.text = title; return; }
    CGSize px = v.CGSizeValue;
    _imageInfo.text = [NSString stringWithFormat:@"%@\n%.0f × %.0f", title, px.width, px.height];
}

- (void)_loadExtraThumb:(NSUInteger)k forItem:(MVItem *)item into:(UIImageView *)view {
    [self _loadExtraThumb:k forItem:item into:view tries:0];
}

- (void)_loadExtraThumb:(NSUInteger)k forItem:(MVItem *)item into:(UIImageView *)view tries:(int)tries {
    NSString *uid = item.uid;
    NSString *key = [NSString stringWithFormat:@"%@#%lu@%.0f", uid, (unsigned long)k, MVPhotoSide()];
    UIImage *cached = [MVThumbCache() objectForKey:key];
    if (cached) { view.image = cached; return; }
    CGFloat side = MVPhotoSide() * UIScreen.mainScreen.scale;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = [item imageAtIndex:k];
        if (!full) {
            if (tries < 4) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(ws) s = ws;
                if (s && [s->_currentUID isEqualToString:uid]) [s _loadExtraThumb:k forItem:item into:view tries:tries + 1];
            });
            return;
        }
        CGSize px = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
        UIImage *thumb = nil;
        if (@available(iOS 15.0, *)) {
            CGFloat r = MAX(side / px.width, side / px.height);
            if (r < 1) thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(px.width * r, px.height * r)];
        }
        if (!thumb) thumb = full;
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVThumbCache() setObject:thumb forKey:key];
            __strong typeof(ws) s = ws;
            if (!s || ![s->_currentUID isEqualToString:uid]) return;
            view.image = thumb;
        });
    });
}

- (void)_loadThumbnailForItem:(MVItem *)item {
    if (!_thumb2.hidden) [self _loadExtraThumb:1 forItem:item into:_thumb2];
    if (!_thumb3.hidden) [self _loadExtraThumb:2 forItem:item into:_thumb3];
    if (!_thumb4.hidden) [self _loadExtraThumb:3 forItem:item into:_thumb4];
    if (!_thumb5.hidden) [self _loadExtraThumb:4 forItem:item into:_thumb5];
    NSString *uid = item.uid;
    NSString *key = [NSString stringWithFormat:@"%@@%.0f", uid, MVPhotoSide()];
    UIImage *cached = [MVThumbCache() objectForKey:key];
    if (cached) { _thumb.image = cached; [self _showInfoForUID:uid]; return; }
    _imageInfo.text = _imageCount > 1 ? [NSString stringWithFormat:@"%lu hình ảnh", (unsigned long)_imageCount] : @"Hình ảnh";

    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize target = CGSizeMake(MVPhotoSide() * scale, MVPhotoSide() * scale);
    [self _loadFirstThumb:item key:key target:target tries:0];
}

// Ảnh chưa có (đang được làm): thử lại vài lần, mỗi lần cách 1,5 giây
- (void)_loadFirstThumb:(MVItem *)item key:(NSString *)key target:(CGSize)target tries:(int)tries {
    NSString *uid = item.uid;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = item.image;
        if (!full) {
            if (tries < 4) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(ws) s = ws;
                if (s && [s->_currentUID isEqualToString:uid]) [s _loadFirstThumb:item key:key target:target tries:tries + 1];
            });
            return;
        }
        CGSize px = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
        CGSize real = item.pixelSize.width > 0 ? item.pixelSize : px; // in-app panel only has a thumbnail
        UIImage *thumb = nil;
        if (@available(iOS 15.0, *)) {
            // keep aspect ratio, fill the target box
            CGFloat r = MAX(target.width / px.width, target.height / px.height);
            thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(px.width * r, px.height * r)];
        }
        if (!thumb) thumb = full;
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVThumbCache() setObject:thumb forKey:key];
            MVSizeCache()[uid] = [NSValue valueWithCGSize:real];
            __strong typeof(ws) s = ws;
            if (!s || ![s->_currentUID isEqualToString:uid]) return; // cell reused
            s->_thumb.image = thumb;
            [s _showInfoForUID:uid];
        });
    });
}

@end
