#import <UIKit/UIKit.h>

@interface KailleraRoomListController : UITableViewController
- (instancetype)initWithSelection:(void (^)(unsigned int roomID))selection;
- (void)updateRooms:(NSArray<NSDictionary*>*)rooms;
@end

BOOL ProbeKailleraRoomViews(void);

@interface KailleraRoomController : UIViewController
- (instancetype)initWithSend:(void (^)(NSString* text))send
                       start:(void (^)(void))start leave:(void (^)(void))leave;
- (void)updatePlayers:(NSArray<NSString*>*)players messages:(NSArray<NSString*>*)messages host:(BOOL)host;
@end
