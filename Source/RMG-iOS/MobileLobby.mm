#import "MobileLobby.hpp"

#include "LobbyManifest.hpp"
#include "LobbySync.hpp"
#include "MobileSpectate.hpp"
#include <RMG-Core/LobbyIce.hpp>
#include <RMG-Core/GameOptions.hpp>
#include <RMG-Core/Version.hpp>
#define CORE_INTERNAL
#include <RMG-Core/Settings.hpp>
#undef CORE_INTERNAL
#include <RMG-Core/rmgk_gekko.hpp>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>
#include <utility>

namespace
{
std::uint64_t nowMillis()
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
std::string bytes(NSString* value) { return value.UTF8String ? value.UTF8String : ""; }
NSString* text(const std::string& value)
{
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding] ?: @"";
}
NSDictionary* dict(id value) { return [value isKindOfClass:NSDictionary.class] ? value : @{}; }
NSArray* array(id value) { return [value isKindOfClass:NSArray.class] ? value : @[]; }
NSString* string(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
std::uint64_t number(id value) { return [value isKindOfClass:NSNumber.class] ? [value unsignedLongLongValue] : 0; }
bool boolean(id value) { return [value isKindOfClass:NSNumber.class] && [value boolValue]; }
std::string version() { return ("I:" + CoreGetVersion()).substr(0, 32); }
struct MatchPeer { std::uint64_t user = 0, peer = 0; int slot = 0; bool ice = false; };
}

@interface MobileLobby ()
- (void)endSpectating:(NSString*)reason notifyServer:(BOOL)notifyServer;
@end

@implementation MobileLobby
{
    NSURLSessionWebSocketTask* _socket;
    NSString* _nickname;
    NSString* _romName;
    NSString* _romMd5;
    std::filesystem::path _rom;
    NSArray<NSDictionary*>* _roomList;
    std::map<std::uint64_t, std::string> _versions;
    std::map<std::uint64_t, std::uint32_t> _generations;
    std::set<std::uint64_t> _icePeers;
    std::vector<MatchPeer> _matchPeers;
    std::unique_ptr<LobbySync> _sync;
    std::uint64_t _userId, _roomId, _hostId, _matchId, _nextHeartbeat, _matchDeadline, _connectDeadline;
    std::uint64_t _spectateId, _spectateOffset, _spectateDeadline;
    NSString* _spectateGame;
    MobileSpectateKeyframe _spectateKeyframe;
    bool _spectateArmed;
    int _prediction, _pacing, _player;
    bool _connected, _inRoom, _hosting, _matchWaiting, _matchActive, _matchReported;
}

- (BOOL)connected { return _connected; }
- (BOOL)inRoom { return _inRoom; }
- (BOOL)hosting { return _hosting; }
- (BOOL)busy { return _matchWaiting || _matchActive || _spectateId != 0; }
- (BOOL)spectating { return _spectateId != 0; }

- (NSArray<NSDictionary*>*)rooms
{
    NSMutableArray* matches = [NSMutableArray array];
    for (id item in _roomList)
    {
        NSDictionary* room = dict(item);
        const auto host = number(room[@"hostId"]);
        const auto it = _versions.find(host);
        const auto rom = dict(room[@"rom"]);
        if (it == _versions.end() || it->second != version() ||
            [string(rom[@"md5"]) caseInsensitiveCompare:_romMd5] != NSOrderedSame ||
            boolean(room[@"hasPassword"]) || boolean(room[@"private"]) ||
            boolean(room[@"wiredOnly"]) || number(room[@"maxPing"]) > 0 ||
            number(room[@"players"]) >= number(room[@"maxPlayers"]) ||
            ![string(room[@"state"]) isEqualToString:@"waiting"]) continue;
        [matches addObject:room];
    }
    return matches;
}

- (NSArray<NSDictionary*>*)liveMatches
{
    NSMutableArray* matches = [NSMutableArray array];
    for (id item in _roomList)
    {
        NSDictionary* room = dict(item);
        const auto host = _versions.find(number(room[@"hostId"]));
        const auto rom = dict(room[@"rom"]);
        if (host == _versions.end() || host->second != version() ||
            !string(rom[@"md5"]).length ||
            [string(rom[@"md5"]) caseInsensitiveCompare:_romMd5] != NSOrderedSame ||
            ![string(room[@"state"]) isEqualToString:@"in_game"] ||
            !boolean(room[@"broadcasting"]) || !number(room[@"matchId"]) ||
            boolean(room[@"private"]) || boolean(room[@"hasPassword"])) continue;
        [matches addObject:room];
    }
    return matches;
}

- (void)connectURL:(NSString*)url nickname:(NSString*)nickname romPath:(NSString*)path
             romName:(NSString*)name romMD5:(NSString*)md5
{
    if (_socket || nickname.length == 0 || path.length == 0 || md5.length == 0) return;
    NSString* selected = url.length ? url : @"ws://216.128.157.98:8080/ws";
    NSURL* endpoint = [NSURL URLWithString:selected];
    if (!endpoint || (![[endpoint.scheme lowercaseString] isEqualToString:@"ws"] &&
                      ![[endpoint.scheme lowercaseString] isEqualToString:@"wss"]) || !endpoint.host.length)
    {
        [self.delegate lobbyStatus:@"Enter a valid WebSocket lobby URL."];
        [self.delegate lobbyChanged];
        return;
    }
    _nickname = [nickname copy]; _romName = [name copy]; _romMd5 = [md5 copy];
    _rom = std::filesystem::path(bytes(path));
    _roomList = @[];
    _socket = [NSURLSession.sharedSession webSocketTaskWithURL:endpoint];
    _socket.maximumMessageSize = 2 * 1024 * 1024;
    _connectDeadline = nowMillis() + 15000;
    [_socket resume];
    [self receiveNext:_socket];
    [self send:@"HELLO" data:@{ @"username": _nickname, @"clientVersion": text(version()),
        @"romHashes": @[_romMd5], @"iceSupported": @YES, @"saveData": @YES,
        @"gameOptions": @YES, @"gameOptionsMax": @(CoreGameOptionsMaxOptions) } id:@"hello-1"];
    [self.delegate lobbyStatus:@"Connecting to rollback lobby…"];
}

- (void)send:(NSString*)type data:(NSDictionary*)data id:(NSString*)identifier
{
    if (!_socket) return;
    NSMutableDictionary* envelope = [@{ @"type": type } mutableCopy];
    if (data.count) envelope[@"data"] = data;
    if (identifier.length) envelope[@"id"] = identifier;
    NSData* json = [NSJSONSerialization dataWithJSONObject:envelope options:0 error:nullptr];
    if (!json) return;
    NSString* value = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSURLSessionWebSocketMessage* message = [[NSURLSessionWebSocketMessage alloc] initWithString:value];
    __weak MobileLobby* weakSelf = self;
    NSURLSessionWebSocketTask* task = _socket;
    [task sendMessage:message completionHandler:^(NSError* error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            MobileLobby* lobby = weakSelf;
            if (lobby && lobby->_socket == task) [lobby connectionFailed:error];
        });
    }];
}

- (void)receiveNext:(NSURLSessionWebSocketTask*)task
{
    __weak MobileLobby* weakSelf = self;
    [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage* message, NSError* error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MobileLobby* lobby = weakSelf;
            if (!lobby || lobby->_socket != task) return;
            if (error) { [lobby connectionFailed:error]; return; }
            NSData* data = message.type == NSURLSessionWebSocketMessageTypeString ?
                [message.string dataUsingEncoding:NSUTF8StringEncoding] : message.data;
            if (data && data.length <= 2 * 1024 * 1024)
            {
                id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr];
                if ([object isKindOfClass:NSDictionary.class]) [lobby handle:object];
            }
            if (lobby->_socket == task) [lobby receiveNext:task];
        });
    }];
}

- (void)connectionFailed:(NSError*)error
{
    if (!_socket) return;
    [_socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeGoingAway reason:nil];
    _socket = nil;
    _connected = false;
    if (_spectateId) [self endSpectating:@"Lobby connection closed." notifyServer:NO];
    if (!_matchActive)
    {
        LobbyIce::reset(); _icePeers.clear(); _generations.clear(); _versions.clear(); _roomList = @[];
        _inRoom = _hosting = _matchWaiting = false; _roomId = _hostId = _matchId = 0; _sync.reset();
    }
    [self.delegate lobbyStatus:error.localizedDescription ?: @"Lobby connection closed."];
    [self.delegate lobbyChanged];
}

- (void)disconnect
{
    if (_matchActive) return;
    if (_spectateId) [self stopSpectating];
    if (_inRoom) [self leaveRoom];
    [_socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    _socket = nil;
    LobbyIce::reset(); _icePeers.clear(); _generations.clear(); _versions.clear(); _sync.reset();
    _connected = _inRoom = _hosting = _matchWaiting = false;
    _userId = _roomId = _hostId = _matchId = 0;
    _roomList = @[];
    [self.delegate lobbyStatus:@"Disconnected from rollback lobby."];
    [self.delegate lobbyChanged];
}

- (void)updatePresence:(NSArray*)users remove:(BOOL)remove
{
    for (id item in users)
    {
        if (remove) { _versions.erase(number(item)); continue; }
        NSDictionary* user = dict(item);
        const auto userId = number(user[@"id"]);
        if (userId) _versions[userId] = bytes(string(user[@"clientVersion"]));
    }
}

- (void)handle:(NSDictionary*)envelope
{
    NSString* type = string(envelope[@"type"]);
    NSDictionary* data = dict(envelope[@"data"]);
    if ([type isEqualToString:@"HELLO_OK"])
    {
        _userId = number(data[@"userId"]);
        NSDictionary* ice = dict(data[@"ice"]), *stun = dict(ice[@"stun"]);
        std::string host = bytes(string(stun[@"host"]));
        if (host.empty()) host = "stun.l.google.com";
        auto port = number(stun[@"port"]); if (!port || port > 65535) port = 19302;
        std::vector<LobbyIceTurnServer> turns;
        for (id value in array(ice[@"turn"]))
        {
            NSDictionary* turn = dict(value);
            LobbyIceTurnServer server;
            server.host = bytes(string(turn[@"host"])); server.username = bytes(string(turn[@"username"]));
            server.password = bytes(string(turn[@"password"]));
            const auto p = number(turn[@"port"]); if (p && p <= 65535) server.port = static_cast<std::uint16_t>(p);
            if (!server.host.empty()) turns.push_back(std::move(server));
        }
        if (!_userId || !LobbyIce::configure(_userId, host, static_cast<std::uint16_t>(port), turns))
        {
            [self connectionFailed:[NSError errorWithDomain:@"RMG-K" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Could not initialize lobby networking."}]];
            return;
        }
        _connected = true; _nextHeartbeat = 0;
        [self.delegate lobbyStatus:@"Connected. Host or join an Apple-compatible rollback room."];
        [self.delegate lobbyChanged];
    }
    else if ([type isEqualToString:@"HELLO_FAIL"])
    {
        NSString* reason = string(data[@"reason"]);
        [self connectionFailed:[NSError errorWithDomain:@"RMG-K" code:1 userInfo:@{NSLocalizedDescriptionKey:reason.length ? reason : @"Lobby login failed."}]];
    }
    else if ([type isEqualToString:@"ROOM_JOIN_FAIL"] || [type isEqualToString:@"ROOM_CREATE_FAIL"])
        [self.delegate lobbyStatus:string(data[@"reason"]).length ? string(data[@"reason"]) : @"The lobby request failed."];
    else if ([type isEqualToString:@"PRESENCE_FULL"])
    {
        _versions.clear(); [self updatePresence:array(data[@"users"]) remove:NO]; [self.delegate lobbyChanged];
    }
    else if ([type isEqualToString:@"PRESENCE_DELTA"])
    {
        [self updatePresence:array(data[@"added"]) remove:NO]; [self updatePresence:array(data[@"updated"]) remove:NO];
        [self updatePresence:array(data[@"removed"]) remove:YES]; [self.delegate lobbyChanged];
    }
    else if ([type isEqualToString:@"ROOM_LIST"])
    {
        _roomList = array(data[@"rooms"]); [self.delegate lobbyChanged];
    }
    else if ([type isEqualToString:@"ROOM_STATE"] || [type isEqualToString:@"ROOM_JOIN_OK"])
        [self updateRoom:data];
    else if ([type isEqualToString:@"ROOM_LEFT"])
    {
        if (!_matchActive) { LobbyIce::reset(); _icePeers.clear(); _generations.clear(); }
        _roomId = _hostId = 0; _inRoom = _hosting = _matchWaiting = false; _sync.reset();
        [self.delegate lobbyStatus:@"Left the rollback room."]; [self.delegate lobbyChanged];
    }
    else if ([type isEqualToString:@"SPECTATE_BEGIN"])
    {
        if (!_spectateId || number(data[@"matchId"]) != _spectateId || _spectateArmed) return;
        NSData* manifest = [[NSData alloc] initWithBase64EncodedString:string(data[@"manifest"]) options:0];
        if (!manifest.length || manifest.length > 512 * 1024 ||
            !lobbyApplyManifest(std::string(static_cast<const char*>(manifest.bytes), manifest.length), ""))
        { [self endSpectating:@"Invalid live replay settings." notifyServer:YES]; return; }
        _spectateArmed = true;
        _spectateDeadline = nowMillis() + 30000;
        [self.delegate lobbySpectateBegin:_spectateGame];
    }
    else if ([type isEqualToString:@"SPECTATE_DATA"])
    {
        if (!_spectateId || number(data[@"matchId"]) != _spectateId || !_spectateArmed) return;
        NSData* chunk = [[NSData alloc] initWithBase64EncodedString:string(data[@"data"]) options:0];
        id offset = data[@"offset"];
        if (_spectateKeyframe.pending() || !chunk.length || chunk.length > 1024 * 1024 ||
            (offset && (![offset isKindOfClass:NSNumber.class] ||
                [offset doubleValue] != static_cast<double>(_spectateOffset))))
        { [self endSpectating:@"Invalid or missing live replay data." notifyServer:YES]; return; }
        _spectateOffset += chunk.length;
        _spectateDeadline = nowMillis() + 30000;
        [self.delegate lobbySpectateData:chunk];
    }
    else if ([type isEqualToString:@"SPECTATE_KEYFRAME"])
    {
        if (!_spectateId || number(data[@"matchId"]) != _spectateId || !_spectateArmed) return;
        NSData* chunk = [[NSData alloc] initWithBase64EncodedString:string(data[@"data"]) options:0];
        if (![self.delegate lobbySpectateCanAcceptKeyframe]) return;
        if (!chunk.length || ![data[@"frame"] isKindOfClass:NSNumber.class] ||
            ![data[@"chunkIndex"] isKindOfClass:NSNumber.class] ||
            ![data[@"chunkCount"] isKindOfClass:NSNumber.class])
        { [self endSpectating:@"Invalid live replay keyframe." notifyServer:YES]; return; }
        _spectateDeadline = nowMillis() + 30000;
        const int frame = [data[@"frame"] intValue];
        std::vector<unsigned char> decoded;
        auto result = _spectateKeyframe.append(frame, [data[@"chunkIndex"] intValue],
            [data[@"chunkCount"] intValue], chunk.bytes, chunk.length, decoded);
        if (result == MobileSpectateKeyframe::Result::Invalid)
        { [self endSpectating:@"Invalid live replay keyframe." notifyServer:YES]; return; }
        if (result == MobileSpectateKeyframe::Result::Complete)
            [self.delegate lobbySpectateKeyframe:[NSData dataWithBytes:decoded.data() length:decoded.size()] frame:frame];
    }
    else if ([type isEqualToString:@"SPECTATE_END"] || [type isEqualToString:@"SPECTATE_FAIL"])
    {
        if (_spectateId && number(data[@"matchId"]) == _spectateId)
            [self endSpectating:string(data[@"reason"]).length ? string(data[@"reason"]) : @"Live replay ended."
                   notifyServer:NO];
    }
    else if ([type isEqualToString:@"ICE_SIGNAL"]) [self receiveSignal:data];
    else if ([type isEqualToString:@"MATCH_BEGIN"]) [self beginMatch:data];
}

- (void)updateRoom:(NSDictionary*)room
{
    const auto roomId = number(room[@"id"]);
    if (!roomId || (_matchActive && roomId != _roomId)) return;
    if ([string(dict(room[@"rom"])[@"md5"]) caseInsensitiveCompare:_romMd5] != NSOrderedSame)
    {
        [self.delegate lobbyStatus:@"The room uses a different ROM."]; [self leaveRoom]; return;
    }
    _roomId = roomId; _hostId = number(room[@"hostId"]);
    _hosting = _hostId == _userId; _inRoom = true;
    _prediction = std::clamp(static_cast<int>(number(room[@"prediction"])), 1, 9);
    if (!number(room[@"prediction"])) _prediction = 7;
    _pacing = number(room[@"pacing"]) == 1 ? 1 : 0;
    std::set<std::uint64_t> desired;
    for (id value in array(room[@"players"]))
    {
        NSDictionary* player = dict(value);
        auto peer = number(player[@"peerId"]); if (!peer) peer = number(player[@"userId"]);
        if (!peer || peer == _userId || !boolean(player[@"iceSupported"])) continue;
        desired.insert(peer);
        if (!_icePeers.count(peer) && LobbyIce::add_peer(peer)) { _icePeers.insert(peer); _generations[peer] = 0; }
    }
    if (!_matchActive)
    {
        for (auto it = _icePeers.begin(); it != _icePeers.end();)
        {
            if (!desired.count(*it)) { LobbyIce::remove_peer(*it); _generations.erase(*it); it = _icePeers.erase(it); }
            else ++it;
        }
    }
    [self.delegate lobbyStatus:_hosting ? @"Rollback room open. Start when peers are ready." : @"Joined rollback room."];
    [self.delegate lobbyChanged];
}

- (void)receiveSignal:(NSDictionary*)data
{
    if (boolean(data[@"probe"]) || number(data[@"roomId"]) != _roomId || !_roomId) return;
    const auto peer = number(data[@"fromUserId"]), generation = number(data[@"generation"]);
    if (!peer || peer == _userId || generation > UINT32_MAX) return;
    NSString* kind = string(data[@"kind"]);
    auto& current = _generations[peer];
    if (generation < current || (_matchActive && generation > current)) return;
    if (generation > current)
    {
        if (_icePeers.count(peer)) { LobbyIce::remove_peer(peer); LobbyIce::add_peer(peer); }
        current = static_cast<std::uint32_t>(generation);
    }
    if ([kind isEqualToString:@"restart"]) return;
    if (![kind isEqualToString:@"description"] && ![kind isEqualToString:@"candidate"] &&
        ![kind isEqualToString:@"gathering_done"]) return;
    LobbyIce::handle_remote_signal(peer, bytes(kind), bytes(string(data[@"value"])));
}

- (void)createRoom
{
    if (!_connected || _inRoom) return;
    [self send:@"ROOM_CREATE" data:@{ @"name": [_nickname stringByAppendingString:@" [Interpreter]"],
        @"rom": @{ @"name": _romName, @"md5": _romMd5, @"region": @"" },
        @"maxPlayers": @2, @"delay": @2, @"prediction": @7, @"pacing": @0 } id:nil];
}

- (void)joinRoom:(NSNumber*)roomId
{
    if (!_connected || _inRoom) return;
    BOOL found = NO;
    for (NSDictionary* room in self.rooms) if ([room[@"id"] isEqual:roomId]) { found = YES; break; }
    if (found) [self send:@"ROOM_JOIN" data:@{ @"roomId": roomId } id:nil];
}
- (void)watchMatch:(NSNumber*)matchId
{
    if (!_connected || _inRoom || self.busy || !number(matchId)) return;
    for (NSDictionary* room in self.liveMatches)
    {
        if (number(room[@"matchId"]) != number(matchId)) continue;
        _spectateId = number(matchId);
        _spectateOffset = 0;
        _spectateDeadline = nowMillis() + 15000;
        _spectateArmed = false;
        _spectateKeyframe.clear();
        _spectateGame = [string(dict(room[@"rom"])[@"name"]) copy];
        [self send:@"SPECTATE_START" data:@{ @"matchId": matchId } id:nil];
        [self.delegate lobbyStatus:@"Connecting to live replay…"];
        [self.delegate lobbyChanged];
        return;
    }
    [self.delegate lobbyStatus:@"That live replay is no longer available."];
}

- (void)endSpectating:(NSString*)reason notifyServer:(BOOL)notifyServer
{
    if (!_spectateId) return;
    const auto oldId = _spectateId;
    _spectateId = _spectateOffset = 0;
    _spectateGame = nil;
    _spectateArmed = false;
    _spectateKeyframe.clear();
    if (notifyServer) [self send:@"SPECTATE_STOP" data:@{ @"matchId": @(oldId) } id:nil];
    [self.delegate lobbySpectateEnded:reason];
    [self.delegate lobbyChanged];
}

- (void)stopSpectating { [self endSpectating:@"Live replay stopped." notifyServer:YES]; }

- (void)leaveRoom { if (_inRoom) [self send:@"ROOM_LEAVE" data:@{} id:nil]; }
- (void)startRoom { if (_inRoom && _hosting && !_matchWaiting && !_matchActive) [self send:@"ROOM_START" data:@{} id:nil]; }

- (void)abortMatch:(NSString*)reason
{
    if (_matchId) [self send:@"MATCH_FINISHED" data:@{ @"matchId": @(_matchId) } id:nil];
    _matchWaiting = false; _matchId = 0; _sync.reset();
    [self.delegate lobbyStatus:reason]; [self.delegate lobbyChanged];
}

- (void)beginMatch:(NSDictionary*)data
{
    if (!_inRoom || _matchWaiting || _matchActive) return;
    _matchId = number(data[@"matchId"]); _matchPeers.clear(); _player = 0;
    for (id value in array(data[@"peers"]))
    {
        NSDictionary* item = dict(value);
        MatchPeer peer;
        peer.user = number(item[@"userId"]); peer.peer = number(item[@"peerId"]);
        if (!peer.peer) peer.peer = peer.user;
        peer.slot = static_cast<int>(number(item[@"slot"])); peer.ice = boolean(item[@"iceSupported"]);
        if (!peer.user || !peer.peer || peer.slot < 1 || peer.slot > 4 || !peer.ice)
        { [self abortMatch:@"The match contains an unsupported peer."]; return; }
        if (peer.user == _userId) _player = peer.slot;
        else if (peer.peer == _userId) { [self abortMatch:@"Multiple local players are not supported on iOS."]; return; }
        else
        {
            auto it = _versions.find(peer.peer);
            if (it == _versions.end() || it->second != version())
            { [self abortMatch:@"Every player needs the same build with Apple crossplay enabled."]; return; }
        }
        _matchPeers.push_back(peer);
    }
    if (!_matchId || !_player || !_hostId || _matchPeers.size() < 2)
    { [self abortMatch:@"The lobby did not provide a complete match."]; return; }
    _matchWaiting = true; _matchDeadline = nowMillis() + 15000; _sync.reset();
    [self.delegate lobbyStatus:@"Connecting peers for rollback…"];
    [self.delegate lobbyChanged];
}

- (void)notifyStarted
{
    if (_matchActive && !_matchReported && _matchId)
    {
        [self send:@"MATCH_CONNECTED" data:@{ @"matchId": @(_matchId), @"peerUserId": @0 } id:nil];
        _matchReported = true;
    }
}

- (void)finishMatch
{
    if (_matchId) [self send:@"MATCH_FINISHED" data:@{ @"matchId": @(_matchId) } id:nil];
    _matchActive = _matchWaiting = _matchReported = false; _matchId = 0; _sync.reset();
    if (!_connected || !_inRoom)
    {
        LobbyIce::reset(); _icePeers.clear();
        if (!_connected) { _inRoom = _hosting = false; _roomId = _hostId = 0; }
    }
    [self.delegate lobbyChanged];
}

- (void)tick
{
    const auto now = nowMillis();
    if (_socket && !_connected && now >= _connectDeadline)
    {
        [self connectionFailed:[NSError errorWithDomain:@"RMG-K" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Lobby connection timed out."}]];
        return;
    }
    if (_spectateId && now >= _spectateDeadline)
    {
        [self endSpectating:@"Live replay connection timed out." notifyServer:YES];
    }
    if (_connected && now >= _nextHeartbeat)
    {
        [self send:@"HEARTBEAT" data:@{ @"away": @NO } id:nil]; _nextHeartbeat = now + 15000;
    }
    if (_connected && _roomId)
    {
        for (const auto& signal : LobbyIce::take_local_signals())
        {
            NSMutableDictionary* data = [@{ @"targetUserId": @(signal.peerUserId), @"roomId": @(_roomId),
                @"kind": text(signal.kind), @"generation": @(_generations[signal.peerUserId]) } mutableCopy];
            if (!signal.value.empty()) data[@"value"] = text(signal.value);
            [self send:@"ICE_SIGNAL" data:data id:nil];
        }
    }
    if (!_matchWaiting) return;
    if (now >= _matchDeadline) { [self abortMatch:@"Peer connection timed out."]; return; }
    std::vector<std::uint64_t> peers;
    for (const auto& peer : _matchPeers)
        if (peer.peer != _userId && std::find(peers.begin(), peers.end(), peer.peer) == peers.end()) peers.push_back(peer.peer);
    for (auto peer : peers) if (!LobbyIce::peer_connected(peer)) return;
    if (!_sync)
    {
        std::string manifest;
        if (_hostId == _userId && !lobbyBuildManifest(_rom, manifest))
        { [self abortMatch:@"Could not prepare match settings."]; return; }
        const auto md5 = bytes(_romMd5);
        _sync = std::make_unique<LobbySync>(_userId, _hostId, peers, manifest,
            [](std::uint64_t peer, const std::string& packet) {
                LobbyIce::send(peer, LobbyIceChannel::Prematch, packet.data(), packet.size());
            }, [md5](const std::string& value) { return lobbyApplyManifest(value, md5); }, now);
        _matchDeadline = now + 10000;
    }
    for (const auto& packet : LobbyIce::take_packets(LobbyIceChannel::Prematch))
        _sync->receive(packet.peerUserId, std::string(packet.data.begin(), packet.data.end()));
    _sync->tick(now);
    if (!_sync->error().empty()) { [self abortMatch:text(_sync->error())]; return; }
    if (!_sync->done()) return;
    std::string address = "LOBBY|2|" + std::to_string(_prediction);
    for (const auto& peer : _matchPeers)
        if (peer.peer != _userId) address += "|" + std::to_string(peer.slot) + ",ice," + std::to_string(peer.peer);
    address += "|match=" + std::to_string(_matchId);
    CoreSettingsSetValue(SettingsID::Rollback_PacingMode, _pacing);
    rmgk_gekko::set_live_local_delay(2);
    rmgk_gekko::set_live_prediction_window(_prediction);
    _matchWaiting = false; _matchActive = true; _matchReported = false; _sync.reset();
    [self.delegate lobbyStartMatch:text(address) player:_player];
}
@end
