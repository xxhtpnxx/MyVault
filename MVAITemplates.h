#import <UIKit/UIKit.h>

// Mẫu bài cho nút AI trên bàn phím: { name, body }. Trong body, {SĐT} thay bằng số của mình.
NSArray<NSDictionary *> *MVAIDefaultTemplates(void);
NSArray<NSDictionary *> *MVAITemplatesFrom(id raw);   // lọc giá trị đọc từ cài đặt, trống -> mặc định

// Danh sách mẫu bài: thêm / sửa / xoá / kéo đổi thứ tự
@interface MVAITemplateEditor : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *templates;
@property (nonatomic, copy) void (^onSave)(NSArray<NSDictionary *> *templates);
@property (nonatomic, strong) UIColor *cellColor;
@end
