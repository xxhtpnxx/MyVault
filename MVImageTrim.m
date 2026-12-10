#import "MVImageTrim.h"
#import "MVStore.h"

@interface MVImageTrimController ()
@property (nonatomic, strong) MVItem *item;
@property (nonatomic, strong) NSMutableIndexSet *picked;
@property (nonatomic, strong) NSCache *thumbs;
@end

@implementation MVImageTrimController

+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host {
    if (item.imageCount < 1) return;
    UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
    l.minimumInteritemSpacing = 6;
    l.minimumLineSpacing = 6;
    l.sectionInset = UIEdgeInsetsMake(10, 10, 10, 10);
    MVImageTrimController *c = [[self alloc] initWithCollectionViewLayout:l];
    c.item = item;
    c.picked = [NSMutableIndexSet indexSet];
    c.thumbs = [NSCache new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [host presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn ảnh cần xoá";
    self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
    [self.collectionView registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"c"];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_close)];
    [self _updateButton];
}

- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_updateButton {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:(self.picked.count ? [NSString stringWithFormat:@"Xoá %lu ảnh", (unsigned long)self.picked.count] : @"Xoá")
                                                          style:UIBarButtonItemStyleDone target:self action:@selector(_delete)];
    b.tintColor = UIColor.systemRedColor;
    b.enabled = self.picked.count > 0;
    self.navigationItem.rightBarButtonItem = b;
}

- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)l sizeForItemAtIndexPath:(NSIndexPath *)ip {
    CGFloat w = floor((cv.bounds.size.width - 20 - 12) / 3);
    return CGSizeMake(w, w);
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return (NSInteger)self.item.imageCount; }

- (UIImage *)_thumbAt:(NSUInteger)k {
    UIImage *img = [self.thumbs objectForKey:@(k)];
    if (img) return img;
    NSString *p = [[MVStore shared] thumbnailPathForItem:self.item index:k];
    img = p ? [UIImage imageWithContentsOfFile:p] : nil;
    if (img) [self.thumbs setObject:img forKey:@(k)];
    return img;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:ip];
    UIImageView *iv = [c.contentView viewWithTag:1];
    UILabel *mark = [c.contentView viewWithTag:2];
    UILabel *num = [c.contentView viewWithTag:3];
    if (!iv) {
        iv = [[UIImageView alloc] initWithFrame:c.contentView.bounds];
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.layer.cornerRadius = 8;
        iv.tag = 1;
        iv.backgroundColor = UIColor.secondarySystemBackgroundColor;
        [c.contentView addSubview:iv];
        mark = [[UILabel alloc] initWithFrame:CGRectMake(c.contentView.bounds.size.width - 30, 6, 24, 24)];
        mark.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        mark.textAlignment = NSTextAlignmentCenter;
        mark.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
        mark.textColor = UIColor.whiteColor;
        mark.layer.cornerRadius = 12;
        mark.layer.borderWidth = 2;
        mark.layer.borderColor = UIColor.whiteColor.CGColor;
        mark.clipsToBounds = YES;
        mark.tag = 2;
        [c.contentView addSubview:mark];
        num = [[UILabel alloc] initWithFrame:CGRectMake(6, 6, 26, 18)];
        num.textAlignment = NSTextAlignmentCenter;
        num.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
        num.textColor = UIColor.whiteColor;
        num.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        num.layer.cornerRadius = 5;
        num.clipsToBounds = YES;
        num.tag = 3;
        [c.contentView addSubview:num];
    }
    NSUInteger k = (NSUInteger)ip.item;
    iv.image = [self _thumbAt:k];
    BOOL on = [self.picked containsIndex:k];
    mark.text = on ? @"✓" : @"";
    mark.backgroundColor = on ? UIColor.systemRedColor : [UIColor colorWithWhite:0 alpha:0.3];
    iv.alpha = on ? 0.55 : 1;
    num.text = [NSString stringWithFormat:@"%lu", (unsigned long)k + 1];
    return c;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
    NSUInteger k = (NSUInteger)ip.item;
    if ([self.picked containsIndex:k]) [self.picked removeIndex:k]; else [self.picked addIndex:k];
    [cv reloadItemsAtIndexPaths:@[ip]];
    [self _updateButton];
}

- (void)_delete {
    if (!self.picked.count) return;
    MVStore *st = [MVStore shared];
    BOOL all = self.picked.count >= self.item.imageCount;
    NSString *msg = all ? @"Bạn chọn hết ảnh: cả tin ảnh sẽ bị xoá." : [NSString stringWithFormat:@"Xoá %lu ảnh đã chọn khỏi tin này?", (unsigned long)self.picked.count];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (all) [st deleteItem:s.item];
        else [st removeImagesAtIndexes:s.picked fromItem:s.item];
        [s _close];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
