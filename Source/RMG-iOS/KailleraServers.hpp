#import <UIKit/UIKit.h>

@interface KailleraServers : UITableViewController
- (instancetype)initWithSelection:(void (^)(NSString* host, NSUInteger port))selection;
@end
