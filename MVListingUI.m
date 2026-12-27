#import "MVListingUI.h"
#import "MVStore.h"
#import "MVFilterSheet.h"

static UIColor *LSHex(unsigned v) { return [UIColor colorWithRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1]; }

static NSString *LSNum(double v) {
    NSString *s = fabs(v - round(v)) < 0.05 ? [NSString stringWithFormat:@"%.0f", v] : [NSString stringWithFormat:@"%.1f", v];
    return [s stringByReplacingOccurrencesOfString:@"." withString:@","];
}

NSAttributedString *MVListingSpecs(MVItem *t, UIFont *font) {
    NSMutableAttributedString *a = [NSMutableAttributedString new];
    if (!t.text.length || t.type == MVItemTypeImage) return a;
    double p = NAN, ar = NAN; NSInteger fl = 0;
    MVParseListing(t, &p, &ar, &fl);
    NSInteger beds = MVBeds(t);
    NSMutableArray *parts = [NSMutableArray array];
    if (!isnan(p) && p > 0) [parts addObject:@[ p >= 1000 ? [LSNum(p / 1000) stringByAppendingString:@" tỷ"] : [LSNum(p) stringByAppendingString:@"tr"], LSHex(0x5DCAA5) ]];
    if (!isnan(ar) && ar > 0) [parts addObject:@[ [LSNum(ar) stringByAppendingString:@"m²"], LSHex(0xAFA9EC) ]];
    if (fl > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldT", (long)fl], LSHex(0xEF9F27) ]];
    else {
        NSString *f = [MVFold(t.text) lowercaseString];
        if ([f containsString:@"cap 4"] || [f containsString:@"cap4"]) [parts addObject:@[ @"C4", LSHex(0xEF9F27) ]];
    }
    if (beds > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldPN", (long)beds], LSHex(0xED93B1) ]];
    UIFont *bold = [UIFont systemFontOfSize:font.pointSize weight:UIFontWeightSemibold];
    for (NSArray *x in parts) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"  ·  " attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: LSHex(0x55555c) }]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:x[0] attributes:@{ NSFontAttributeName: bold, NSForegroundColorAttributeName: x[1] }]];
    }
    return a;
}

void MVListingStyleButton(UIButton *b, UIColor *color, BOOL sep) {
    b.backgroundColor = UIColor.clearColor;
    b.tintColor = color;
    [b setTitleColor:color forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6;
    b.titleLabel.lineBreakMode = NSLineBreakByClipping;
    b.contentEdgeInsets = UIEdgeInsetsMake(3, 1, 3, 1);
    if (sep && ![b viewWithTag:9090]) {
        UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 12)];
        v.tag = 9090;
        v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
        v.userInteractionEnabled = NO;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [b addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [v.leadingAnchor constraintEqualToAnchor:b.leadingAnchor], [v.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
            [v.widthAnchor constraintEqualToConstant:1], [v.heightAnchor constraintEqualToConstant:12]]];
    }
}

NSString *MVListingModeKey(NSString *place) { return [@"MVListingStrip-" stringByAppendingString:place ?: @"x"]; }
BOOL MVListingStripMode(NSString *place) { return [NSUserDefaults.standardUserDefaults boolForKey:MVListingModeKey(place)]; }
void MVListingSetStripMode(NSString *place, BOOL on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:MVListingModeKey(place)]; }

@implementation MVListingStrip {
    MVItem *_item;
    NSUInteger _gen, _tries;
}

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) { self.showsHorizontalScrollIndicator = NO; self.alwaysBounceHorizontal = YES; _side = 80; }
    return self;
}

- (void)showItem:(MVItem *)photo {
    _gen++; _tries = 0;
    _item = photo;
    for (UIView *v in self.subviews.copy) [v removeFromSuperview];
    NSUInteger n = photo.imageCount;
    CGFloat s = _side, gap = 5;
    for (NSUInteger k = 0; k < n; k++) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(k * (s + gap), 0, s, s)];
        iv.tag = 100 + k;
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
        iv.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        iv.userInteractionEnabled = YES;
        [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_tap:)]];
        UILabel *l = [UILabel new];
        l.text = [NSString stringWithFormat:@" %lu/%lu ", (unsigned long)k + 1, (unsigned long)n];
        l.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        l.textColor = UIColor.whiteColor;
        l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        l.layer.cornerRadius = 4; l.clipsToBounds = YES;
        [l sizeToFit];
        l.frame = CGRectMake(s - l.bounds.size.width - 4, s - 18, l.bounds.size.width, 15);
        [iv addSubview:l];
        [self addSubview:iv];
    }
    self.contentSize = CGSizeMake(n ? n * (s + gap) - gap : 0, s);
    if (n) { [[MVStore shared] requestFullImagesForItem:photo]; [self _load:_gen]; }
}

- (void)_load:(NSUInteger)gen {
    if (gen != _gen || !_item) return;
    MVItem *it = _item;
    NSUInteger n = it.imageCount;
    NSMutableArray *need = [NSMutableArray array];
    for (NSUInteger k = 0; k < n; k++) { UIImageView *iv = (UIImageView *)[self viewWithTag:100 + k]; if (!iv.image) [need addObject:@(k)]; }
    if (!need.count) return;
    CGFloat side = _side * UIScreen.mainScreen.scale;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *got = [NSMutableDictionary dictionary];
        for (NSNumber *kk in need) {
            NSUInteger k = kk.unsignedIntegerValue;
            UIImage *im = [[MVStore shared] fullImageForItem:it index:k] ?: [it imageAtIndex:k];
            if (!im) continue;
            CGFloat sc = MAX(side / MAX(im.size.width, 1), side / MAX(im.size.height, 1));
            CGSize sz = CGSizeMake(im.size.width * sc, im.size.height * sc);
            UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat defaultFormat]; fm.scale = 1;
            UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm] imageWithActions:^(__unused id c) { [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
            got[kk] = small;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(ws) s = ws; if (!s || gen != s->_gen) return;
            [got enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, UIImage *im, BOOL *st) { ((UIImageView *)[s viewWithTag:100 + k.unsignedIntegerValue]).image = im; }];
            if (got.count < need.count && ++s->_tries < 20)   // ảnh to từ SpringBoard tới sau: thử lại
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _load:gen]; });
        });
    });
}

- (void)_tap:(UITapGestureRecognizer *)g { if (self.onTap) self.onTap((NSUInteger)(g.view.tag - 100)); }
@end
