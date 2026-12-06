#import "MVItemCell.h"
#import "MVStore.h"

static CGFloat gThumbHeight = 64;
static CGFloat gFontSize = 16;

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

@implementation MVItemCell {
    UILabel *_imageInfo;
    NSLayoutConstraint *_thumbWidth;
    NSString *_currentUID;
    UIImageView *_icon;
    UILabel *_date;
    UILabel *_text;
    UIImageView *_thumb;
    UILabel *_badge;
    UIImageView *_pin;
    NSLayoutConstraint *_thumbHeight;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    UIView *cv = self.contentView;

    _icon = [UIImageView new];
    _icon.layer.cornerRadius = 10;
    _icon.clipsToBounds = YES;
    _icon.contentMode = UIViewContentModeScaleAspectFit;

    _date = [UILabel new];
    _date.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    _date.textColor = UIColor.secondaryLabelColor;
    _date.numberOfLines = 2;
    _date.textAlignment = NSTextAlignmentCenter;

    _text = [UILabel new];
    _text.font = [UIFont systemFontOfSize:16];
    _text.numberOfLines = 3;

    _thumb = [UIImageView new];
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    _thumb.clipsToBounds = YES;
    _thumb.layer.cornerRadius = 8;

    _badge = [UILabel new];
    _badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _badge.textColor = UIColor.secondaryLabelColor;
    _badge.backgroundColor = [UIColor.systemGray5Color colorWithAlphaComponent:0.9];
    _badge.layer.cornerRadius = 5;
    _badge.clipsToBounds = YES;

    _pin = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"pin.fill"]];
    _pin.tintColor = UIColor.systemOrangeColor;

    _imageInfo = [UILabel new];
    _imageInfo.font = [UIFont systemFontOfSize:13];
    _imageInfo.textColor = UIColor.secondaryLabelColor;
    _imageInfo.numberOfLines = 2;

    for (UIView *v in @[_icon, _date, _text, _thumb, _imageInfo, _badge, _pin]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [cv addSubview:v];
    }

    _thumbHeight = [_thumb.heightAnchor constraintEqualToConstant:gThumbHeight];
    _thumbWidth  = [_thumb.widthAnchor constraintEqualToConstant:gThumbHeight * 1.5];
    NSLayoutConstraint *bottom = [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_date.bottomAnchor constant:8];

    [NSLayoutConstraint activateConstraints:@[
        [_icon.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:10],
        [_icon.topAnchor constraintEqualToAnchor:cv.topAnchor constant:10],
        [_icon.widthAnchor constraintEqualToConstant:42],
        [_icon.heightAnchor constraintEqualToConstant:42],

        [_date.centerXAnchor constraintEqualToAnchor:_icon.centerXAnchor],
        [_date.topAnchor constraintEqualToAnchor:_icon.bottomAnchor constant:4],
        [_date.widthAnchor constraintEqualToConstant:50],
        bottom,

        [_text.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:14],
        [_text.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-10],
        [_text.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_text.bottomAnchor constant:10],

        [_thumb.leadingAnchor constraintEqualToAnchor:_text.leadingAnchor],
        [_thumb.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        _thumbHeight,
        _thumbWidth,
        [_imageInfo.leadingAnchor constraintEqualToAnchor:_thumb.trailingAnchor constant:10],
        [_imageInfo.centerYAnchor constraintEqualToAnchor:_thumb.centerYAnchor],
        [_imageInfo.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-10],
        [cv.bottomAnchor constraintGreaterThanOrEqualToAnchor:_thumb.bottomAnchor constant:8],

        [_badge.topAnchor constraintEqualToAnchor:cv.topAnchor constant:6],
        [_badge.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-8],
        [_badge.widthAnchor constraintLessThanOrEqualToConstant:140],

        [_pin.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:4],
        [_pin.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4],
        [_pin.widthAnchor constraintEqualToConstant:14],
        [_pin.heightAnchor constraintEqualToConstant:14],
    ]];
    return self;
}

- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName {
    static NSDateFormatter *full, *time;
    if (!full) {
        full = [NSDateFormatter new]; full.dateFormat = @"MM-dd\nHH:mm";
        time = [NSDateFormatter new]; time.dateFormat = @"HH:mm";
    }
    // Today: only the time. Older: date + time.
    BOOL today = [NSCalendar.currentCalendar isDateInToday:item.date];
    _date.text = [(today ? time : full) stringFromDate:item.date];

    UIImage *appIcon = [MVStore iconForBundleID:item.sourceApp];
    _icon.image = appIcon ?: [UIImage systemImageNamed:@"app.dashed"];

    // Apply the font size chosen in Settings
    _text.font = [UIFont systemFontOfSize:gFontSize];
    _imageInfo.font = [UIFont systemFontOfSize:MAX(11, gFontSize - 3)];
    _date.font = [UIFont monospacedDigitSystemFontOfSize:MAX(10, gFontSize - 5) weight:UIFontWeightRegular];
    _badge.font = [UIFont systemFontOfSize:MAX(10, gFontSize - 5) weight:UIFontWeightMedium];

    BOOL isImage = item.type == MVItemTypeImage;
    _thumb.hidden = !isImage;
    _imageInfo.hidden = !isImage;
    _thumbHeight.constant = isImage ? gThumbHeight : 0;
    _thumbWidth.constant  = isImage ? round(gThumbHeight * 1.5) : 0;
    _text.hidden = isImage;
    _currentUID = item.uid;
    _thumb.image = nil;
    _imageInfo.text = nil;
    if (isImage) [self _loadThumbnailForItem:item];
    _text.text = isImage ? nil : item.text;
    _text.textColor = item.type == MVItemTypeURL ? UIColor.linkColor : UIColor.labelColor;

    _pin.hidden = !item.pinned;

    if (folderName.length) {
        _badge.hidden = NO;
        _badge.text = [NSString stringWithFormat:@" 📁 %@ ", folderName];
    } else {
        _badge.hidden = YES;
    }
}

+ (void)setFontSize:(CGFloat)size { gFontSize = MIN(MAX(size, 13), 24); }
+ (CGFloat)fontSize { return gFontSize; }

+ (void)setThumbnailHeight:(CGFloat)height {
    if (height != gThumbHeight) [MVThumbCache() removeAllObjects];
    gThumbHeight = height;
}

- (void)_showInfoForUID:(NSString *)uid {
    NSValue *v = MVSizeCache()[uid];
    if (!v) { _imageInfo.text = @"Hình ảnh"; return; }
    CGSize px = v.CGSizeValue;
    _imageInfo.text = [NSString stringWithFormat:@"Hình ảnh\n%.0f × %.0f", px.width, px.height];
}

- (void)_loadThumbnailForItem:(MVItem *)item {
    NSString *uid = item.uid;
    NSString *key = [NSString stringWithFormat:@"%@@%.0f", uid, gThumbHeight];
    UIImage *cached = [MVThumbCache() objectForKey:key];
    if (cached) { _thumb.image = cached; [self _showInfoForUID:uid]; return; }
    _imageInfo.text = @"Hình ảnh";

    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize target = CGSizeMake(round(gThumbHeight * 1.5) * scale, gThumbHeight * scale);
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = item.image;
        if (!full) return;
        CGSize px = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
        UIImage *thumb = nil;
        if (@available(iOS 15.0, *)) {
            // keep aspect ratio, fill the target box
            CGFloat r = MAX(target.width / px.width, target.height / px.height);
            thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(px.width * r, px.height * r)];
        }
        if (!thumb) thumb = full;
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVThumbCache() setObject:thumb forKey:key];
            MVSizeCache()[uid] = [NSValue valueWithCGSize:px];
            __strong typeof(ws) s = ws;
            if (!s || ![s->_currentUID isEqualToString:uid]) return; // cell reused
            s->_thumb.image = thumb;
            [s _showInfoForUID:uid];
        });
    });
}

@end
