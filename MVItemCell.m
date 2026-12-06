#import "MVItemCell.h"
#import "MVStore.h"

@implementation MVItemCell {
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

    for (UIView *v in @[_icon, _date, _text, _thumb, _badge, _pin]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [cv addSubview:v];
    }

    _thumbHeight = [_thumb.heightAnchor constraintEqualToConstant:110];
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
        [_thumb.trailingAnchor constraintEqualToAnchor:_text.trailingAnchor],
        [_thumb.topAnchor constraintEqualToAnchor:cv.topAnchor constant:8],
        _thumbHeight,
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

    BOOL isImage = item.type == MVItemTypeImage;
    _thumb.hidden = !isImage;
    _thumbHeight.constant = isImage ? 110 : 0;
    _text.hidden = isImage;
    _thumb.image = isImage ? item.image : nil;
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

@end
