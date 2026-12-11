#import "MVCompactPreview.h"
#import "MVCompactCard.h"
#import "MVStore.h"
#import "MVShared.h"

@implementation MVCompactPreview

+ (BOOL)affectsPreview:(NSString *)key {
    return [key hasPrefix:@"cc"] || [key hasPrefix:@"color"] || [key isEqualToString:@"theme"] || [key isEqualToString:@"compactUI"];
}

+ (void)applyPrefs:(NSDictionary *)v {
    if (v[@"theme"]) gMVTheme = [v[@"theme"] intValue];
    for (int k = 0; k < MV_COLOR_ROLES; k++) gMVCustomColor[k] = MVParseHexColor(v[MVCustomColorKeys()[k]]);
    MVApplyCompactPrefs(^id(NSString *key) { return v[key]; });
    [MVCompactCard setChipFont:[v[@"ccChipFont"] doubleValue] actionHeight:[v[@"ccActHeight"] doubleValue]
                      iconSize:[v[@"ccIconSize"] doubleValue] thumbSize:[v[@"ccThumbSize"] doubleValue]];
}

// ảnh mẫu: một căn phòng (tường, sàn, cửa sổ, sofa)
static UIImage *MVPreviewRoom(void) {
    static UIImage *img;
    if (img) return img;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(160, 160)];
    img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.79 green:0.64 blue:0.48 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, 160, 160));
        [[UIColor colorWithRed:0.48 green:0.33 blue:0.21 alpha:1] setFill]; UIRectFill(CGRectMake(0, 112, 160, 48));
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(22, 26, 62, 64) cornerRadius:4] fill];
        [[UIColor colorWithRed:0.75 green:0.89 blue:0.95 alpha:1] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(26, 30, 54, 56) cornerRadius:3] fill];
        [[UIColor colorWithRed:0.55 green:0.29 blue:0.23 alpha:1] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(92, 92, 54, 28) cornerRadius:7] fill];
    }];
    return img;
}

static UIButton *MVPTile(NSString *sym, NSString *title, UIColor *c, BOOL filled) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    if (sym) [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    if (title) [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightHeavy];
    b.contentEdgeInsets = UIEdgeInsetsMake(0, title ? 9 : 0, 0, title ? 9 : 0);
    b.layer.cornerRadius = gMVRadius + 2;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = gMVBorderW;
    b.layer.borderColor = (filled ? [UIColor colorWithWhite:1 alpha:0.85] : c).CGColor;
    b.backgroundColor = filled ? c : MVBtnBG(c);
    b.tintColor = filled ? UIColor.whiteColor : MVBtnFG(c);
    [b setTitleColor:(filled ? UIColor.whiteColor : MVBtnFG(c)) forState:UIControlStateNormal];
    MVKeyfy(b, filled ? c : nil);
    b.userInteractionEnabled = NO;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:30].active = YES;
    if (!title) [b.widthAnchor constraintEqualToConstant:30].active = YES;
    return b;
}

static UIView *MVPChip(NSString *title, UIColor *c, BOOL filled) {
    UILabel *l = [UILabel new];
    l.text = [NSString stringWithFormat:@"  ▤ %@  ", title];
    l.font = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy];
    l.textColor = filled ? MVColorAccentText : MVBtnFG(c);
    l.backgroundColor = filled ? MVColorAccent : MVBtnBG(c);
    l.layer.cornerRadius = gMVRadius + 1;
    l.layer.borderWidth = gMVBorderW;
    l.layer.borderColor = (filled ? UIColor.whiteColor : c).CGColor;
    l.clipsToBounds = YES;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [l.heightAnchor constraintEqualToConstant:26].active = YES;
    return l;
}

- (UIView *)_card:(NSInteger)mode width:(CGFloat)w {
    MVItem *text = [MVItem new];
    text.uid = @"preview-text";
    text.type = MVItemTypeText;
    text.text = @"Cho Thuê Nhà Hà Cầu 5 Tầng 45m2 MT 5m\nGiá 15 triệu/tháng, thang máy, ô tô đỗ cửa, full đồ, 3PN";
    text.date = [NSDate date];
    MVItem *photos = [MVItem new];
    photos.uid = @"preview-photos";
    photos.type = MVItemTypeImage;
    photos.imageNames = @[@"preview-0.jpg", @"preview-1.jpg", @"preview-2.jpg", @"preview-3.jpg", @"preview-4.jpg", @"preview-5.jpg"];
    photos.date = text.date;
    MVCompactCard *c = [[MVCompactCard alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.previewImage = MVPreviewRoom();
    [c configureText:text photos:photos number:12 folder:nil mode:mode picked:@[]];
    [c setCheckState:(mode ? 0 : 1) order:0];
    [c setMoveUp:YES down:YES];
    c.userInteractionEnabled = NO;
    c.frame = CGRectMake(0, 0, w, 200);
    [c layoutIfNeeded];
    CGSize fit = [c.contentView systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                              withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    c.frame = CGRectMake(0, 0, w, ceil(fit.height));
    return c;
}

- (CGFloat)rebuildForWidth:(CGFloat)width {
    for (UIView *v in self.subviews) [v removeFromSuperview];
    CGFloat inner = MAX(200, width - 20);
    UIView *box = [UIView new];
    box.backgroundColor = MVColorCard;
    box.layer.cornerRadius = 16;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 1;
    box.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    box.clipsToBounds = YES;
    [self addSubview:box];

    UILabel *cap = [UILabel new];
    cap.text = @"XEM TRƯỚC · đổi cài đặt bên dưới là thấy ngay";
    cap.font = [UIFont systemFontOfSize:10 weight:UIFontWeightHeavy];
    cap.textColor = MVColorSubText;

    // thanh trên cùng
    UIButton *folder = MVPTile(@"folder.fill", @"NC › Hà Cầu  6 ▾", MVColorBtnFolder, NO);
    folder.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    [folder setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[
        MVPTile(@"list.bullet", nil, MVColorBtnMenu, NO), folder,
        MVPTile(@"gearshape", nil, MVColorBtnGear, NO), MVPTile(nil, @"Xong", MVColorBtnDone, YES) ]];
    top.spacing = 6;
    top.alignment = UIStackViewAlignmentCenter;

    // tab + ô tìm
    UILabel *(^tab)(NSString *, BOOL) = ^UILabel *(NSString *t, BOOL on) {
        UILabel *l = [UILabel new];
        l.text = [NSString stringWithFormat:@"  %@  ", t];
        l.font = [UIFont systemFontOfSize:11 weight:(on ? UIFontWeightHeavy : UIFontWeightSemibold)];
        l.textColor = on ? MVColorAccentText : MVColorSubText;
        l.backgroundColor = on ? MVColorAccent : UIColor.clearColor;
        l.layer.cornerRadius = gMVRadius + 2;
        l.layer.borderWidth = on ? gMVBorderW : 0;
        l.layer.borderColor = UIColor.whiteColor.CGColor;
        l.clipsToBounds = YES;
        l.translatesAutoresizingMaskIntoConstraints = NO;
        [l.heightAnchor constraintEqualToConstant:24].active = YES;
        return l;
    };
    UIStackView *tabs = [[UIStackView alloc] initWithArrangedSubviews:@[ tab(@"Lịch sử", NO), tab(@"★ Thích", YES), tab(@"Kho", NO) ]];
    tabs.spacing = 2;
    tabs.layoutMargins = UIEdgeInsetsMake(3, 3, 3, 3);
    tabs.layoutMarginsRelativeArrangement = YES;
    tabs.backgroundColor = MVColorField;
    tabs.layer.cornerRadius = 9;
    UILabel *search = [UILabel new];
    search.text = @"  🔍 Tìm trong Hà Cầu";
    search.font = [UIFont systemFontOfSize:12];
    search.textColor = MVColorSubText;
    search.backgroundColor = MVColorField;
    search.layer.cornerRadius = 9;
    search.clipsToBounds = YES;
    search.translatesAutoresizingMaskIntoConstraints = NO;
    [search.heightAnchor constraintEqualToConstant:30].active = YES;
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[ tabs, search ]];
    row2.spacing = 6;
    row2.alignment = UIStackViewAlignmentCenter;
    [tabs setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    // ô NC / CC / Khách
    UIView *sp = [UIView new];
    [sp setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *pins = [[UIStackView alloc] initWithArrangedSubviews:@[ MVPChip(@"NC › Hà Cầu ▾", MVColorPin(0), NO), MVPChip(@"CC ▾", MVColorPin(1), NO),
                                                                         MVPChip(@"Khách", MVColorPin(2), NO), sp ]];
    pins.spacing = 5;
    pins.alignment = UIStackViewAlignmentCenter;

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ cap, top, row2, pins ]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 8;
    st.frame = CGRectMake(10, 10, inner - 20, 10);
    [box addSubview:st];
    CGSize sz = [st systemLayoutSizeFittingSize:CGSizeMake(inner - 20, UILayoutFittingCompressedSize.height)
                  withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    st.frame = CGRectMake(10, 10, inner - 20, ceil(sz.height));
    CGFloat y = CGRectGetMaxY(st.frame) + 4;

    // 2 thẻ: thường · đang chọn cả ảnh
    for (NSInteger mode = 0; mode < 2; mode++) {
        UIView *c = [self _card:mode width:inner - 8];
        c.frame = CGRectMake(4, y, inner - 8, c.frame.size.height);
        [box addSubview:c];
        y += c.frame.size.height;
    }
    box.frame = CGRectMake(10, 10, inner, y + 6);
    CGFloat h = CGRectGetMaxY(box.frame) + 6;
    self.frame = CGRectMake(0, 0, width, h);
    return h;
}
@end
