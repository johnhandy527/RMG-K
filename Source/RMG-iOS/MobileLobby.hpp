#pragma once

#import <Foundation/Foundation.h>

@protocol MobileLobbyDelegate <NSObject>
- (void)lobbyStatus:(NSString*)status;
- (void)lobbyChanged;
- (void)lobbyStartMatch:(NSString*)address player:(int)player;
- (void)lobbySpectateBegin:(NSString*)game;
- (void)lobbySpectateData:(NSData*)data;
- (BOOL)lobbySpectateCanAcceptKeyframe;
- (void)lobbySpectateKeyframe:(NSData*)data frame:(int)frame;
- (void)lobbySpectateEnded:(NSString*)reason;
@end

@interface MobileLobby : NSObject
@property (nonatomic, weak) id<MobileLobbyDelegate> delegate;
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, readonly) BOOL inRoom;
@property (nonatomic, readonly) BOOL hosting;
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) BOOL spectating;
@property (nonatomic, readonly) NSArray<NSDictionary*>* rooms;
@property (nonatomic, readonly) NSArray<NSDictionary*>* liveMatches;
- (void)connectURL:(NSString*)url nickname:(NSString*)nickname romPath:(NSString*)path
             romName:(NSString*)name romMD5:(NSString*)md5;
- (void)disconnect;
- (void)createRoom;
- (void)joinRoom:(NSNumber*)roomId;
- (void)watchMatch:(NSNumber*)matchId;
- (void)stopSpectating;
- (void)leaveRoom;
- (void)startRoom;
- (void)finishMatch;
- (void)notifyStarted;
- (void)tick;
@end
