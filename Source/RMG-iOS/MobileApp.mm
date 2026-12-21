#import <UIKit/UIKit.h>
#import <QuartzCore/CAEAGLLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "MobileLobby.hpp"
#import "KailleraServers.hpp"
#import "KailleraRoomViews.hpp"
#import "PickerCompatibility.hpp"
#import "MobileReplayViews.hpp"
#include "MobileReplay.hpp"
#include "MobileVideo.hpp"
#include "PeerTraversal.hpp"
#include "KailleraRooms.hpp"

#include <RMG-Core/CachedRomHeaderAndSettings.hpp>
#include <RMG-Core/Core.hpp>
#include <RMG-Core/Cheats.hpp>
#include <RMG-Core/GameOptions.hpp>
#include <RMG-Core/NetplaySave.hpp>
#include <RMG-Core/RomSettings.hpp>
#include <RMG-Core/Directories.hpp>
#include <RMG-Core/Emulation.hpp>
#include <RMG-Core/Error.hpp>
#include <RMG-Core/Kaillera.hpp>
#include <RMG-Core/Plugins.hpp>
#include <RMG-Core/Version.hpp>
#define CORE_INTERNAL
#include <RMG-Core/Settings.hpp>
#undef CORE_INTERNAL
#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#include <kcore/kaillera_core.h>
#include <kcore/kaillera_compatibility.h>
#include <core/p2p_core.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <n02_client.h>
#include <peer_identity.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <memory>
#include <map>
#include <string>
#include <thread>

namespace
{
struct RoomPlayer
{
    std::string name;
    int ping;
};

NSString* display(const std::string& value)
{
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding] ?: @"";
}

std::string bytes(NSString* value)
{
    const char* data = value.UTF8String;
    return data ? data : "";
}

std::uint64_t nowMillis()
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

std::string traversalAddress()
{
    addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    addrinfo* results = nullptr;
    if (getaddrinfo("nat.smash64.net", nullptr, &hints, &results) != 0 || !results) return {};
    char address[INET_ADDRSTRLEN]{};
    const auto* peer = reinterpret_cast<const sockaddr_in*>(results->ai_addr);
    const bool ok = inet_ntop(AF_INET, &peer->sin_addr, address, sizeof(address)) != nullptr;
    freeaddrinfo(results);
    return ok ? address : std::string{};
}
}

@interface GameView : UIView
@end

@implementation GameView
+ (Class)layerClass { return CAEAGLLayer.class; }
@end

@interface MobileController : UIViewController <UIDocumentPickerDelegate, MobileLobbyDelegate>
- (void)setGameActive:(BOOL)active;
- (void)updateControls;
- (void)beginDirect:(BOOL)hosting;
- (void)endDirect;
- (void)directPeerJoined;
- (void)directPeerLeft;
- (void)directHostedGame:(NSString*)game;
- (void)directMessage:(NSString*)message;
- (void)directPeerVersion:(NSString*)version;
- (void)refreshKailleraRooms;
- (void)refreshKailleraRoom;
- (void)showKailleraRoom;
- (void)probeKailleraRooms;
- (void)probeReplays;
@end

@implementation MobileController
{
    UIStackView* _menu;
    UIScrollView* _menuScroll;
    UISegmentedControl* _networkMode;
    MobileLobby* _lobby;
    GameView* _game;
    UILabel* _status;
    UITextField* _server;
    UITextField* _port;
    UITextField* _nickname;
    UIButton* _connect;
    UIButton* _browseServers;
    UIButton* _kailleraPresetButton;
    int _kailleraPreset;
    UIButton* _choose;
    UIButton* _pickerOptions;
    UIButton* _play;
    UIButton* _host;
    UIButton* _join;
    UIButton* _start;
    UIButton* _leave;
    UIButton* _stop;
    UIButton* _watch;
    UIButton* _replays;
    UIButton* _recordReplays;
    NSURL* _replaysDirectory;
    NSTimer* _timer;
    NSURL* _scopedROM;
    std::filesystem::path _rom;
    std::string _gameName;
    std::string _romMd5;
    std::map<unsigned int, KailleraRoom> _rooms;
    std::atomic<std::uint64_t> _kailleraGeneration;
    std::atomic<std::uint64_t> _kailleraRoomGeneration;
    std::map<unsigned short, RoomPlayer> _roomPlayers;
    NSMutableArray<NSString*>* _roomMessages;
    __weak KailleraRoomListController* _roomList;
    __weak KailleraRoomController* _roomView;
    std::unique_ptr<PeerTraversal> _traversal;
    std::string _traversalAddress;
    std::uint64_t _nextP2PPing;
    std::uint64_t _directCompatibilityDeadline;
    bool _probeSpectate;
    bool _probeSpectateRequested;
    bool _probeSpectateKeyframe;
    bool _probeLobby;
    bool _probeLobbyRequested;
    bool _lobbyMatch;
    bool _replayPlaying;
    bool _watching;
    bool _spectateCleanupPending;
    NSString* _watchGame;
    bool _direct;
    bool _directPeer;
    bool _directModeKnown;
    bool _directGameMatches;
    bool _directPeerCompatible;
    bool _directReady;
    bool _initialized;
    bool _importing;
    bool _pickerAsCopy;
    bool _connecting;
    bool _connected;
    bool _pendingRoom;
    bool _inRoom;
    bool _hosting;
    bool _playing;
    bool _stopRequested;
    bool _active;
}

- (UIButton*)button:(NSString*)title action:(SEL)action
{
    UIButton* button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UITextField*)field:(NSString*)placeholder value:(NSString*)value
{
    UITextField* field = [[UITextField alloc] init];
    field.placeholder = placeholder;
    field.text = value;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    return field;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _kailleraGeneration.store(0);
    _kailleraRoomGeneration.store(0);
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _game = [[GameView alloc] initWithFrame:self.view.bounds];
    _game.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _game.hidden = YES;
    _game.layer.opaque = YES;
    _game.layer.contentsScale = 1.0;
    ((CAEAGLLayer*)_game.layer).drawableProperties = @{ kEAGLDrawablePropertyColorFormat: kEAGLColorFormatRGBA8 };
    [self.view addSubview:_game];

    _stop = [self button:@"Stop" action:@selector(stopGame)];
    _stop.hidden = YES;
    _stop.backgroundColor = UIColor.systemBackgroundColor;
    _stop.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_stop];

    _networkMode = [[UISegmentedControl alloc] initWithItems:@[@"Server rooms", @"Direct code", @"Rollback"]];
    _networkMode.selectedSegmentIndex = 0;
    _lobby = [[MobileLobby alloc] init];
    _roomMessages = [NSMutableArray array];
    _lobby.delegate = self;
    [_networkMode addTarget:self action:@selector(networkModeChanged) forControlEvents:UIControlEventValueChanged];

    _status = [[UILabel alloc] init];
    _status.numberOfLines = 3;
    _status.text = @"Open an N64 ROM and connect a game controller.";
    _server = [self field:@"Kaillera server address" value:@""];
    _server.keyboardType = UIKeyboardTypeURL;
    _port = [self field:@"Port" value:@"27888"];
    [_port.widthAnchor constraintEqualToConstant:90].active = YES;
    _port.keyboardType = UIKeyboardTypeNumberPad;
    _nickname = [self field:@"Nickname" value:@"Player"];
    _choose = [self button:@"Open ROM" action:@selector(chooseROM)];
    _pickerOptions = [self button:@"Picker fixes" action:@selector(pickerOptions:)];
    _replays = [self button:@"Replays" action:@selector(showReplays)];
    _watch = [self button:@"Watch live" action:@selector(watchLive:)];
    _recordReplays = [self button:@"" action:@selector(toggleReplayRecording)];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ @"RMGRecordKailleraReplays": @YES }];
    _play = [self button:@"Play offline" action:@selector(playOffline)];
    _connect = [self button:@"Connect" action:@selector(toggleConnection)];
    _browseServers = [self button:@"Servers" action:@selector(browseServers)];
    _kailleraPreset = kailleraNormalizePreset(static_cast<int>(
        [NSUserDefaults.standardUserDefaults integerForKey:@"RMGKailleraConnectionPreset"]));
    _kailleraPresetButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _kailleraPresetButton.accessibilityLabel = @"Kaillera compatibility";
    _kailleraPresetButton.showsMenuAsPrimaryAction = YES;
    [self updateKailleraPresetMenu];
    _host = [self button:@"Host room" action:@selector(hostRoom)];
    _join = [self button:@"Join room" action:@selector(joinRoom:)];
    _start = [self button:@"Start match" action:@selector(startRoom)];
    _leave = [self button:@"Leave room" action:@selector(leaveRoom)];

    UIStackView* address = [[UIStackView alloc] initWithArrangedSubviews:@[_server, _port, _browseServers]];
    address.spacing = 8;
    UIStackView* actions = [[UIStackView alloc] initWithArrangedSubviews:@[_choose, _pickerOptions, _play, _connect]];
    actions.distribution = UIStackViewDistributionFillEqually;
    UIStackView* replayActions = [[UIStackView alloc] initWithArrangedSubviews:@[_recordReplays, _replays, _watch]];
    replayActions.distribution = UIStackViewDistributionFillEqually;
    UIStackView* roomActions = [[UIStackView alloc] initWithArrangedSubviews:@[_host, _join, _start, _leave]];
    roomActions.distribution = UIStackViewDistributionFillEqually;
    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[_status, _networkMode, address, _nickname, _kailleraPresetButton, actions, roomActions, replayActions]];
    _menu.axis = UILayoutConstraintAxisVertical;
    _menu.spacing = 8;
    _menu.translatesAutoresizingMaskIntoConstraints = NO;
    _menuScroll = [[UIScrollView alloc] init];
    _menuScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_menuScroll addSubview:_menu];
    [self.view addSubview:_menuScroll];

    UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_menuScroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_menuScroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_menuScroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [_menuScroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [_menu.leadingAnchor constraintEqualToAnchor:_menuScroll.contentLayoutGuide.leadingAnchor constant:16],
        [_menu.trailingAnchor constraintEqualToAnchor:_menuScroll.contentLayoutGuide.trailingAnchor constant:-16],
        [_menu.topAnchor constraintEqualToAnchor:_menuScroll.contentLayoutGuide.topAnchor constant:12],
        [_menu.bottomAnchor constraintEqualToAnchor:_menuScroll.contentLayoutGuide.bottomAnchor constant:-12],
        [_menu.widthAnchor constraintEqualToAnchor:_menuScroll.frameLayoutGuide.widthAnchor constant:-32],
        [_stop.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
        [_stop.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8]
    ]];

    SDL_SetMainReady();
    if (!SDL_Init(SDL_INIT_GAMEPAD | SDL_INIT_AUDIO))
    {
        [self finishInitialization:NO message:display(SDL_GetError())];
        return;
    }
    if (!CoreInit() || !CoreApplyPluginSettings() || !CoreArePluginsReady() || !CoreInitKaillera())
    {
        [self finishInitialization:NO message:display(CoreGetError())];
        return;
    }
    SDL_AddGamepadMappingsFromFile((CoreGetSharedDataDirectory() / "gamecontrollerdb.txt").c_str());
    n02::activateMode(1);
    NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    _replaysDirectory = [documents URLByAppendingPathComponent:@"Replays" isDirectory:YES];
    NSError* replayError = nil;
    if (!documents || ![NSFileManager.defaultManager createDirectoryAtURL:_replaysDirectory
        withIntermediateDirectories:YES attributes:nil error:&replayError])
    {
        _replaysDirectory = nil;
    }
    else
    {
        n02::setRecordsDirectory(_replaysDirectory.fileSystemRepresentation);
    }
    CoreSettingsSetValue("Video-GLideN64", "ThreadedVideo", false);
    [self installKailleraCallbacks];
    [self finishInitialization:YES message:@""];
    __weak MobileController* weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.016 repeats:YES block:^(NSTimer*) {
        [weakSelf tick];
    }];
}

- (void)finishInitialization:(BOOL)success message:(NSString*)message
{
    _initialized = success;
    if (!success)
        _status.text = [@"RMG-K startup failed: " stringByAppendingString:message];
    [self updateControls];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--probe-bundle"])
    {
        NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        NSString* result = success ? @"PASS\n" : [NSString stringWithFormat:@"FAIL: %@\n", message];
        [result writeToURL:[documents URLByAppendingPathComponent:@"bundle-probe.txt"]
                atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    }
    NSArray<NSString*>* arguments = NSProcessInfo.processInfo.arguments;
    if ([arguments containsObject:@"--probe-picker-compat"])
    {
        NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        NSString* result = success && ProbeLegacyPickerCopy() ? @"PASS\n" : @"FAIL\n";
        [result writeToURL:[documents URLByAppendingPathComponent:@"picker-probe.txt"]
                atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    }
    if (success && [arguments containsObject:@"--probe-kaillera-rooms"]) [self probeKailleraRooms];
    if (success && [arguments containsObject:@"--probe-replays"]) [self probeReplays];
    NSUInteger spectateIndex = [arguments indexOfObject:@"--probe-spectate"];
    if (success && spectateIndex != NSNotFound && spectateIndex + 1 < arguments.count)
    {
        _probeSpectate = true;
        _rom = "/dev/null"; _gameName = "Fixture"; _romMd5 = "0123456789abcdef0123456789abcdef";
        _networkMode.selectedSegmentIndex = 2;
        NSString* url = [NSString stringWithFormat:@"ws://127.0.0.1:%@/ws", arguments[spectateIndex + 1]];
        [_lobby connectURL:url nickname:@"CIPlayer" romPath:@"/dev/null" romName:@"Fixture"
                    romMD5:@"0123456789abcdef0123456789abcdef"];
    }
    NSUInteger index = [arguments indexOfObject:@"--probe-lobby"];
    if (success && index != NSNotFound && index + 1 < arguments.count)
    {
        _probeLobby = true;
        NSString* url = [NSString stringWithFormat:@"ws://127.0.0.1:%@/ws", arguments[index + 1]];
        [_lobby connectURL:url nickname:@"CIPlayer" romPath:@"/dev/null" romName:@"Fixture"
                    romMD5:@"0123456789abcdef0123456789abcdef"];
    }
}

- (void)probeKailleraRooms
{
    _kailleraGeneration.fetch_add(1);
    _connected = _inRoom = true;
    _rooms.clear(); _roomPlayers.clear(); [_roomMessages removeAllObjects];
    _rom = "/fixture.z64"; _gameName = "Fixture";
    auto& callbacks = n02::getUICallbacks();
    std::string app = CoreGetKailleraServerAppName();
    char game[] = "Fixture", other[] = "Other", host[] = "Host", users[] = "1/4", message[] = "Hello";
    callbacks.kailleraGameAddCallback(game, 1, app.data(), host, users, 0);
    callbacks.kailleraGameAddCallback(other, 2, app.data(), host, users, 0);
    callbacks.kailleraGameStatusChangeCallback(1, 0, 2, 4);
    callbacks.kailleraPlayerAddCallback(host, 12, 7, 1);
    callbacks.kailleraGameChatCallback(host, message);
    dispatch_async(dispatch_get_main_queue(), ^{
        auto room = self->_rooms.find(1);
        BOOL passed = self->_rooms.size() == 2 && room != self->_rooms.end() && room->second.players == "2/4" &&
            roomCompatibility(room->second, self->_gameName, CoreGetKailleraServerAppName()) == KailleraRoomCompatibility::Compatible &&
            self->_roomPlayers.count(7) == 1 && self->_roomMessages.count == 1 &&
            [self->_roomMessages.firstObject isEqualToString:@"Host: Hello"] && ProbeKailleraRoomViews();
        auto& cb = n02::getUICallbacks();
        cb.kailleraPlayerLeftCallback(nullptr, 7);
        cb.kailleraGameCloseCallback(2);
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL removed = passed && self->_roomPlayers.empty() && self->_rooms.size() == 1;
            char stale[] = "Stale", owner[] = "Host", users[] = "1/4";
            std::string version = CoreGetKailleraServerAppName();
            n02::getUICallbacks().kailleraGameAddCallback(stale, 99, version.data(), owner, users, 0);
            self->_kailleraGeneration.fetch_add(1);
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL result = removed && self->_rooms.count(99) == 0;
                self->_connected = self->_inRoom = false;
                self->_rooms.clear(); self->_roomPlayers.clear(); [self->_roomMessages removeAllObjects];
                self->_rom.clear(); self->_gameName.clear();
                [self updateControls];
                NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
                [(result ? @"PASS\n" : @"FAIL\n") writeToURL:[documents URLByAppendingPathComponent:@"kaillera-rooms-probe.txt"]
                    atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
            });
        });
    });
}

- (void)installKailleraCallbacks
{
    __weak MobileController* weakSelf = self;
    n02::UICallbacks callbacks{};
    callbacks.p2pPeerJoinedCallback = [weakSelf] {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf directPeerJoined]; });
    };
    callbacks.p2pPeerLeftCallback = [weakSelf] {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf directPeerLeft]; });
    };
    callbacks.p2pPeerInfoCallback = [weakSelf](char*, char* app) {
        NSString* value = display(app ? app : "");
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf directPeerVersion:value]; });
    };
    callbacks.p2pHostedGameCallback = [weakSelf](char* game) {
        NSString* value = display(game ? game : "");
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf directHostedGame:value]; });
    };
    callbacks.p2pChatCallback = [weakSelf](char*, char* message) {
        NSString* value = display(message ? message : "");
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf directMessage:value]; });
    };
    callbacks.p2pEndGameCallback = [weakSelf] {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf stopGame]; });
    };
    callbacks.p2pSsrvPacketRecvCallback = [weakSelf](char* data, int length, void* source) {
        if (!data || !source || length <= 0 || length > 2048) return;
        const auto address = *static_cast<sockaddr_in*>(source);
        const std::string packet(data, static_cast<std::size_t>(length));
        MobileController* controller = weakSelf;
        if (!controller || !controller->_traversal || address.sin_family != AF_INET ||
            ntohs(address.sin_port) != 6364) return;
        in_addr expected{};
        if (inet_pton(AF_INET, controller->_traversalAddress.c_str(), &expected) != 1 ||
            expected.s_addr != address.sin_addr.s_addr) return;
        controller->_traversal->receive(packet, nowMillis());
        [controller updateControls];
    };
    callbacks.kailleraGameAddCallback = [weakSelf](char* name, unsigned int id, char* emulator, char* owner, char* users, char status) {
        [weakSelf setRoom:id name:name emulator:emulator owner:owner users:users status:status];
    };
    callbacks.kailleraGameCreateCallback = [weakSelf](char* name, unsigned int id, char* emulator, char* owner) {
        [weakSelf setRoom:id name:name emulator:emulator owner:owner users:"1/?" status:0];
    };
    callbacks.kailleraGameCloseCallback = [weakSelf](unsigned int id) { [weakSelf removeRoom:id]; };
    callbacks.kailleraGameStatusChangeCallback = [weakSelf](unsigned int id, char status, int players, int maxPlayers) {
        [weakSelf updateRoom:id status:status players:players maximum:maxPlayers];
    };
    callbacks.kailleraPlayerAddCallback = [weakSelf](char* name, int ping, unsigned short id, char) {
        [weakSelf setRoomPlayer:id name:name ping:ping];
    };
    callbacks.kailleraPlayerJoinedCallback = [weakSelf](char* name, int ping, unsigned short id, char) {
        [weakSelf setRoomPlayer:id name:name ping:ping];
    };
    callbacks.kailleraPlayerLeftCallback = [weakSelf](char*, unsigned short id) { [weakSelf removeRoomPlayer:id]; };
    callbacks.kailleraGameChatCallback = [weakSelf](char* name, char* message) {
        [weakSelf roomChatFrom:name message:message];
    };
    callbacks.kailleraUserGameCreateCallback = [weakSelf] { [weakSelf setInRoom:YES]; };
    callbacks.kailleraUserGameJoinedCallback = [weakSelf] { [weakSelf setInRoom:YES]; };
    callbacks.kailleraUserGameClosedCallback = [weakSelf] { [weakSelf setInRoom:NO]; };
    callbacks.kailleraUserKickedCallback = [weakSelf] { [weakSelf setInRoom:NO]; };
    callbacks.kailleraEndGameCallback = [weakSelf] {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf stopGame]; });
    };
    n02::setUICallbacks(callbacks);
    CoreSetKailleraAppInfo(CoreGetKailleraServerAppName(), "");
    CoreSetKailleraCallbacks([weakSelf](const std::string& name, int player, int players) {
        MobileController* controller = weakSelf;
        if (controller)
            [controller startMatch:display(name) player:player players:players];
    }, {}, {}, {});
}

- (void)setRoom:(unsigned int)roomID name:(const char*)name emulator:(const char*)emulator
          owner:(const char*)owner users:(const char*)users status:(int)status
{
    // All n02 callbacks for room metadata run on the polling thread.
    // During login that is the worker; during lobby polling it is the UI thread.
    KailleraRoom room{name ? name : "", emulator ? emulator : "", owner ? owner : "", users ? users : "", status};
    const auto generation = _kailleraGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation || self->_networkMode.selectedSegmentIndex != 0 ||
            (!self->_connecting && !self->_connected)) return;
        self->_rooms[roomID] = room;
        [self refreshKailleraRooms];
    });
}

- (void)removeRoom:(unsigned int)roomID
{
    const auto generation = _kailleraGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation) return;
        self->_rooms.erase(roomID); [self refreshKailleraRooms];
    });
}

- (void)updateRoom:(unsigned int)roomID status:(int)status players:(int)players maximum:(int)maximum
{
    const auto generation = _kailleraGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation) return;
        auto room = self->_rooms.find(roomID);
        if (room == self->_rooms.end()) return;
        room->second.status = status;
        room->second.players = std::to_string(players) + "/" + (maximum > 0 ? std::to_string(maximum) : "?");
        [self refreshKailleraRooms];
    });
}

- (void)setRoomPlayer:(unsigned short)playerID name:(const char*)name ping:(int)ping
{
    RoomPlayer player{name ? name : "", ping};
    const auto generation = _kailleraGeneration.load();
    const auto roomGeneration = _kailleraRoomGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation || self->_kailleraRoomGeneration.load() != roomGeneration ||
            !self->_connected || (!self->_inRoom && !self->_pendingRoom)) return;
        self->_roomPlayers[playerID] = player;
        [self refreshKailleraRoom];
    });
}

- (void)removeRoomPlayer:(unsigned short)playerID
{
    const auto generation = _kailleraGeneration.load();
    const auto roomGeneration = _kailleraRoomGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation || self->_kailleraRoomGeneration.load() != roomGeneration) return;
        self->_roomPlayers.erase(playerID);
        [self refreshKailleraRoom];
    });
}

- (void)roomChatFrom:(const char*)name message:(const char*)message
{
    NSString* sender = display(name ? name : "");
    NSString* text = display(message ? message : "");
    const auto generation = _kailleraGeneration.load();
    const auto roomGeneration = _kailleraRoomGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation || self->_kailleraRoomGeneration.load() != roomGeneration ||
            !self->_connected || (!self->_inRoom && !self->_pendingRoom)) return;
        [self->_roomMessages addObject:[NSString stringWithFormat:@"%@: %@", sender, text]];
        if (self->_roomMessages.count > 200) [self->_roomMessages removeObjectAtIndex:0];
        [self refreshKailleraRoom];
    });
}

- (void)setInRoom:(BOOL)inRoom
{
    const auto generation = _kailleraGeneration.load();
    const auto roomGeneration = _kailleraRoomGeneration.load();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_kailleraGeneration.load() != generation || self->_kailleraRoomGeneration.load() != roomGeneration || !self->_connected)
            return;
        BOOL wasInRoom = self->_inRoom;
        self->_inRoom = inRoom;
        self->_pendingRoom = false;
        if (!inRoom)
        {
            self->_hosting = false;
            self->_roomPlayers.clear();
            [self->_roomMessages removeAllObjects];
            if (wasInRoom) [self->_roomView dismissViewControllerAnimated:YES completion:nil];
        }
        self->_status.text = inRoom ? @"In the Kaillera room. Tap Room for chat and players." : @"Connected to the Kaillera server.";
        [self updateControls];
        if (inRoom && !self.presentedViewController && !self->_playing) [self showKailleraRoom];
    });
}

- (void)networkModeChanged
{
    [self.view endEditing:YES];
    _server.text = @"";
    _status.text = _networkMode.selectedSegmentIndex == 1 ?
        @"Open a ROM, then host a code or join a desktop peer." :
        (_networkMode.selectedSegmentIndex == 2 ? @"Open a ROM and connect to the rollback lobby." :
            @"Open an N64 ROM and connect a game controller.");
    [self updateControls];
}

- (void)updateKailleraPresetMenu
{
    NSString* selected = @(kailleraConnectionPresets[_kailleraPreset]);
    [_kailleraPresetButton setTitle:selected forState:UIControlStateNormal];
    _kailleraPresetButton.accessibilityValue = selected;
    NSMutableArray<UIAction*>* actions = [NSMutableArray array];
    __weak MobileController* weakSelf = self;
    for (int preset = 0; preset < static_cast<int>(kailleraConnectionPresets.size()); ++preset)
    {
        UIAction* action = [UIAction actionWithTitle:@(kailleraConnectionPresets[preset]) image:nil identifier:nil
            handler:^(UIAction*) {
                MobileController* controller = weakSelf;
                if (!controller || !controller->_kailleraPresetButton.enabled ||
                    controller->_kailleraPresetButton.hidden) return;
                controller->_kailleraPreset = preset;
                [NSUserDefaults.standardUserDefaults setInteger:preset forKey:@"RMGKailleraConnectionPreset"];
                [controller updateKailleraPresetMenu];
            }];
        action.state = preset == _kailleraPreset ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    _kailleraPresetButton.menu = [UIMenu menuWithTitle:@"Kaillera compatibility" children:actions];
}

- (void)updateControls
{
    const bool directMode = _networkMode.selectedSegmentIndex == 1;
    const bool lobbyMode = _networkMode.selectedSegmentIndex == 2;
    _networkMode.enabled = !_connected && !_connecting && !_playing;
    _server.placeholder = directMode ? @"Connect code" : (lobbyMode ? @"Lobby URL (optional)" : @"Kaillera server address");
    _port.hidden = directMode || lobbyMode;
    _browseServers.hidden = directMode || lobbyMode;
    _kailleraPresetButton.hidden = directMode || lobbyMode;
    _kailleraPresetButton.enabled = _initialized && !_connected && !_connecting && !_playing && !_importing;
    _browseServers.enabled = _initialized && !_connected && !_connecting && !_playing;
    _connect.hidden = directMode;
    _watch.hidden = !lobbyMode;
    _watch.enabled = lobbyMode && _connected && !_inRoom && !_playing && !_lobby.busy && !_importing;
    [_host setTitle:directMode ? (_direct && _hosting ? @"Copy code" : @"Host code") : @"Host room" forState:UIControlStateNormal];
    [_join setTitle:directMode ? @"Join code" : (lobbyMode ? @"Join room" : (_inRoom ? @"Room" : @"Rooms")) forState:UIControlStateNormal];
    [_start setTitle:directMode ? (_directReady ? @"Not ready" : @"Ready") : @"Start match" forState:UIControlStateNormal];
    [_leave setTitle:directMode ? @"Disconnect" : @"Leave room" forState:UIControlStateNormal];
    _pickerOptions.enabled = _initialized && !_playing && !_connecting && !_inRoom && !_pendingRoom && !_importing;
    const bool replayAvailable = _initialized && _replaysDirectory && !_playing && !_connected && !_connecting && !_importing;
    _replays.enabled = replayAvailable;
    _recordReplays.enabled = replayAvailable;
    BOOL recording = [NSUserDefaults.standardUserDefaults boolForKey:@"RMGRecordKailleraReplays"];
    [_recordReplays setTitle:recording ? @"Record rooms: On" : @"Record rooms: Off" forState:UIControlStateNormal];
    if (_importing)
    {
        _networkMode.enabled = _choose.enabled = _play.enabled = _connect.enabled = NO;
        _browseServers.enabled = NO;
        _host.enabled = _join.enabled = _start.enabled = _leave.enabled = NO;
        _server.enabled = _port.enabled = _nickname.enabled = NO;
        return;
    }
    if (lobbyMode)
    {
        _choose.enabled = _initialized && !_playing && !_connected && !_connecting;
        _play.enabled = _choose.enabled && !_rom.empty();
        _server.enabled = _nickname.enabled = !_connected && !_connecting;
        _connect.enabled = _initialized && !_connecting && !_playing && (!_lobby.busy || _lobby.spectating) && (!_rom.empty() || _connected);
        [_connect setTitle:_connected ? @"Disconnect" : @"Connect" forState:UIControlStateNormal];
        _host.enabled = _join.enabled = _connected && !_inRoom && !_playing && !_lobby.busy;
        _start.enabled = _connected && _inRoom && _hosting && !_playing;
        _leave.enabled = _connected && _inRoom && !_playing && !_lobby.busy;
        return;
    }
    if (directMode)
    {
        _choose.enabled = _initialized && !_playing && !_connected && !_connecting;
        _play.enabled = _choose.enabled && !_rom.empty();
        _server.enabled = _nickname.enabled = !_connected && !_connecting;
        _join.enabled = _initialized && !_playing && !_connected && !_connecting && !_rom.empty();
        _host.enabled = _join.enabled || (_direct && _hosting && _traversal && _traversal->isOpen() && !_playing);
        _start.enabled = _direct && _directPeer && _directModeKnown && _directGameMatches && _directPeerCompatible && !_playing;
        _leave.enabled = _direct && !_playing;
        return;
    }
    _choose.enabled = _initialized && !_playing && !_inRoom && !_pendingRoom && !_connecting;
    _play.enabled = _choose.enabled && !_rom.empty() && !_connected;
    _connect.enabled = _initialized && !_connecting && !_playing;
    _server.enabled = _port.enabled = _nickname.enabled = !_connected && !_connecting;
    _host.enabled = _connected && !_inRoom && !_pendingRoom && !_rom.empty();
    _join.enabled = _connected && !_pendingRoom && !_playing;
    _start.enabled = _connected && _inRoom && _hosting && !_playing;
    _leave.enabled = _connected && (_inRoom || _pendingRoom) && !_playing;
    [_connect setTitle:_connected ? @"Disconnect" : @"Connect" forState:UIControlStateNormal];
}

- (void)probeReplays
{
    NSURL* probeDirectory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"replay-probe"] isDirectory:YES];
    NSFileManager* files = NSFileManager.defaultManager;
    [files removeItemAtURL:probeDirectory error:nil];
    BOOL ok = _replaysDirectory && [files createDirectoryAtURL:probeDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    const bool previous = n02_kaillera_recording_enabled;
    n02_kaillera_recording_enabled = true;
    n02::setRecordsDirectory(probeDirectory.fileSystemRepresentation);
    n02::recordingSetPlayerName(0, "Probe");
    const std::string app = CoreGetKailleraServerAppName();
    n02::recordingOpen(app.c_str(), "Replay Probe", 1, 1);
    const unsigned char input[4] = {1, 2, 3, 4};
    for (int i = 0; i < 4; ++i) n02::recordingWriteInputs(input, sizeof(input));
    n02::recordingClose();
    MobileReplayListController* list = [[MobileReplayListController alloc] initWithDirectory:probeDirectory selection:^(NSURL*) {}];
    [list loadViewIfNeeded];
    NSArray<NSURL*>* entries = [files contentsOfDirectoryAtURL:probeDirectory includingPropertiesForKeys:nil options:0 error:nil];
    MobileReplayInfo info;
    ok = ok && entries.count == 1 && [list tableView:list.tableView numberOfRowsInSection:0] == 1 &&
        readMobileReplayInfo(entries.firstObject.fileSystemRepresentation, info) && info.game == "Replay Probe" && info.emulator == app;
    const bool playbackMode = ok && n02::activateMode(2);
    if (playbackMode) ok = n02::playbackLoad(entries.firstObject.fileSystemRepresentation) &&
        n02::playbackGetTotalFrames() == 4;
    else ok = NO;
    if (playbackMode) n02::endGame();
    n02::resetStateMachine();
    n02::activateMode(1);
    n02_kaillera_recording_enabled = previous;
    if (_replaysDirectory) n02::setRecordsDirectory(_replaysDirectory.fileSystemRepresentation);
    [files removeItemAtURL:probeDirectory error:nil];
    NSURL* documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    [(ok ? @"PASS\n" : @"FAIL\n") writeToURL:[documents URLByAppendingPathComponent:@"replays-probe.txt"]
        atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)toggleReplayRecording
{
    if (!_recordReplays.enabled) return;
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    BOOL enabled = [defaults boolForKey:@"RMGRecordKailleraReplays"];
    [defaults setBool:!enabled forKey:@"RMGRecordKailleraReplays"];
    [self updateControls];
}

- (void)showReplays
{
    if (!_replays.enabled) return;
    __weak MobileController* weakSelf = self;
    MobileReplayListController* list = [[MobileReplayListController alloc] initWithDirectory:_replaysDirectory
        selection:^(NSURL* url) { [weakSelf chooseReplay:url]; }];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:list] animated:YES completion:nil];
}

- (void)chooseReplay:(NSURL*)url
{
    if (!_replays.enabled) return;
    MobileReplayInfo replay;
    if (!readMobileReplayInfo(url.fileSystemRepresentation, replay))
    {
        _status.text = @"This replay is invalid or too large.";
        return;
    }
    if (_rom.empty() || replay.game != _gameName)
    {
        _status.text = @"Open the same ROM used for this replay first.";
        return;
    }
    if (replay.emulator != CoreGetKailleraServerAppName())
    {
        UIAlertController* warning = [UIAlertController alertControllerWithTitle:@"Different replay build"
            message:@"This replay was recorded with a different build or CPU mode. It may not play correctly."
            preferredStyle:UIAlertControllerStyleAlert];
        [warning addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        __weak MobileController* weakSelf = self;
        [warning addAction:[UIAlertAction actionWithTitle:@"Play" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            [weakSelf beginReplay:url];
        }]];
        [self presentViewController:warning animated:YES completion:nil];
        return;
    }
    [self beginReplay:url];
}

- (void)beginReplay:(NSURL*)url
{
    if (!_replays.enabled || !_active) return;
    n02::resetStateMachine();
    if (!n02::activateMode(2) || !n02::playbackLoad(url.fileSystemRepresentation))
    {
        n02::activateMode(1);
        _status.text = @"Could not load this replay.";
        return;
    }
    if (n02::playbackGetTotalFrames() == 0)
    {
        n02::endGame();
        n02::resetStateMachine();
        n02::activateMode(1);
        _status.text = @"This replay has no input frames.";
        return;
    }
    _replayPlaying = true;
    n02::processStateMachineStep();
    if (!_playing && _replayPlaying)
    {
        CoreEndKailleraGame();
        n02::resetStateMachine();
        n02::activateMode(1);
        _replayPlaying = false;
        _status.text = @"Could not start this replay.";
    }
}

- (void)browseServers
{
    if (!_browseServers.enabled) return;
    [self.view endEditing:YES];
    __weak MobileController* weakSelf = self;
    KailleraServers* servers = [[KailleraServers alloc] initWithSelection:^(NSString* host, NSUInteger port) {
        MobileController* strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_browseServers.enabled) return;
        strongSelf->_server.text = host;
        strongSelf->_port.text = [NSString stringWithFormat:@"%lu", (unsigned long)port];
        strongSelf->_status.text = @"Server selected. Connect to see its rooms.";
    }];
    UINavigationController* navigation = [[UINavigationController alloc] initWithRootViewController:servers];
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)pickerOptions:(UIButton*)sender
{
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    BOOL hostFix = [defaults boolForKey:@"RMGPickerHostFix"];
    BOOL legacyFix = [defaults boolForKey:@"RMGLegacyPickerFix"];
    UIAlertController* options = [UIAlertController alertControllerWithTitle:@"Picker fixes"
        message:@"For apps running inside Strata or LiveContainer." preferredStyle:UIAlertControllerStyleActionSheet];
    [options addAction:[UIAlertAction actionWithTitle:hostFix ? @"Fix File Picker: On" : @"Fix File Picker: Off"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            NSString* error = nil;
            if (SetPickerHostFixEnabled(!hostFix, &error))
                [defaults setBool:!hostFix forKey:@"RMGPickerHostFix"];
            else self->_status.text = error ?: @"The host picker fix is unavailable.";
        }]];
    [options addAction:[UIAlertAction actionWithTitle:legacyFix ? @"Legacy Fix File Picker: On" : @"Legacy Fix File Picker: Off"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            [defaults setBool:!legacyFix forKey:@"RMGLegacyPickerFix"];
        }]];
    [options addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
    options.popoverPresentationController.sourceView = sender;
    options.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:options animated:YES completion:nil];
}

- (void)chooseROM
{
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    NSString* error = nil;
    if (!SetPickerHostFixEnabled([defaults boolForKey:@"RMGPickerHostFix"], &error))
    {
        _status.text = error ?: @"The host picker fix is unavailable.";
        return;
    }
    _pickerAsCopy = [defaults boolForKey:@"RMGLegacyPickerFix"];
    if (_pickerAsCopy && !PrepareLegacyPickerInbox(&error))
    {
        _status.text = error ?: @"Could not prepare the picker Inbox.";
        return;
    }
    UIDocumentPickerViewController* picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:_pickerAsCopy];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController*)controller didPickDocumentsAtURLs:(NSArray<NSURL*>*)URLs
{
    NSURL* url = URLs.firstObject;
    if (!url.isFileURL)
        return;
    if (_pickerAsCopy)
    {
        _importing = true;
        _status.text = @"Importing ROM…";
        [self updateControls];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool
            {
                NSError* error = nil;
                NSURL* directory = nil;
                NSURL* copied = CopyPickedROMToDocuments(url, &directory, &error);
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_importing = false;
                    if (copied) [self acceptROM:copied importedDirectory:directory];
                    else self->_status.text = error.localizedDescription ?: @"Could not import that ROM.";
                    [self updateControls];
                });
            }
        });
        return;
    }
    [self acceptROM:url importedDirectory:nil];
}

- (void)acceptROM:(NSURL*)url importedDirectory:(NSURL*)directory
{
    const bool scoped = [url startAccessingSecurityScopedResource];
    const std::filesystem::path candidate(url.fileSystemRepresentation);
    CoreRomType type;
    CoreRomSettings settings;
    if (!CoreGetCachedRomHeaderAndSettings(candidate, &type, nullptr, &settings, nullptr) ||
        type != CoreRomType::Cartridge)
    {
        if (scoped)
            [url stopAccessingSecurityScopedResource];
        if (directory) [NSFileManager.defaultManager removeItemAtURL:directory error:nullptr];
        _status.text = @"Could not open that N64 cartridge ROM.";
        return;
    }
    [_scopedROM stopAccessingSecurityScopedResource];
    _scopedROM = scoped ? url : nil;
    _rom = candidate;
    _gameName = settings.GoodName;
    _romMd5 = settings.MD5;
    const std::string suffix = " (unknown rom)";
    if (_gameName.ends_with(suffix))
        _gameName.resize(_gameName.size() - suffix.size());
    if (_gameName.empty())
        _gameName = _rom.stem().string();
    _status.text = display(_gameName);
    [self updateControls];
}

- (void)toggleConnection
{
    [self.view endEditing:YES];
    if (_networkMode.selectedSegmentIndex == 2)
    {
        if (_connected) { [_lobby disconnect]; return; }
        if (_rom.empty() || _romMd5.empty() || bytes(_nickname.text).empty() || bytes(_nickname.text).size() > 20)
        { _status.text = @"Open a ROM and enter a nickname of up to 20 bytes."; return; }
        _connecting = true;
        [self updateControls];
        [_lobby connectURL:_server.text nickname:_nickname.text romPath:display(_rom.string())
                    romName:display(_gameName) romMD5:display(_romMd5)];
        return;
    }
    if (_connected)
    {
        _kailleraGeneration.fetch_add(1);
        _kailleraRoomGeneration.fetch_add(1);
        kaillera_disconnect(nullptr);
        kaillera_core_cleanup();
        n02::resetStateMachine();
        _connected = _inRoom = _pendingRoom = _hosting = false;
        _rooms.clear();
        _roomPlayers.clear();
        [_roomMessages removeAllObjects];
        [_roomList dismissViewControllerAnimated:YES completion:nil];
        [_roomView dismissViewControllerAnimated:YES completion:nil];
        _status.text = @"Disconnected.";
        [self updateControls];
        return;
    }

    std::string address = bytes(_server.text);
    std::string nickname = bytes(_nickname.text);
    NSString* portText = _port.text;
    int port = portText.intValue;
    NSCharacterSet* invalid = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    if (address.empty() || address.size() > 253 || nickname.empty() || nickname.size() > 31 ||
        port < 1 || port > 65535 || [portText rangeOfCharacterFromSet:invalid].location != NSNotFound)
    {
        _status.text = @"Enter a server address, valid port, and nickname (up to 31 bytes).";
        return;
    }

    n02_kaillera_recording_enabled = _replaysDirectory &&
        [NSUserDefaults.standardUserDefaults boolForKey:@"RMGRecordKailleraReplays"];
    _kailleraGeneration.fetch_add(1);
    _connecting = true;
    _rooms.clear();
    _status.text = @"Connecting to Kaillera…";
    const char connectionType = kailleraConnectionType(_kailleraPreset);
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool
        {
            std::string app = CoreGetKailleraServerAppName();
            std::string host = address;
            std::string user = nickname;
            const bool success = kaillera_core_initialize(0, app.data(), user.data(), connectionType) &&
                kaillera_core_connect(host.data(), port) && kaillera_core_finish_login(5000);
            NSString* message = display(kaillera_core_get_last_error());
            if (!success)
                kaillera_core_cleanup();
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_connecting = false;
                self->_connected = success;
                self->_status.text = success ? @"Connected. Open a ROM to host or join an Interpreter room." :
                    (message.length ? message : @"Kaillera login failed.");
                [self updateControls];
            });
        }
    });
}

- (void)beginDirect:(BOOL)hosting
{
    if (!_initialized || _connecting || _connected || _rom.empty()) return;
    [self.view endEditing:YES];
    const std::string nickname = bytes(_nickname.text);
    const std::string game = _gameName;
    const std::string code = PeerTraversal::normalizeCode(bytes(_server.text));
    if (nickname.empty() || nickname.size() > 31 || game.empty() || game.size() > 127 || (!hosting && code.empty()))
    {
        _status.text = @"Enter a nickname and a valid connect code; open the same ROM as your peer.";
        return;
    }
    _connecting = true;
    _status.text = @"Finding the connect-code service…";
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const std::string address = traversalAddress();
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_connecting = false;
            if (!self->_active || address.empty())
            {
                self->_status.text = @"Could not find the connect-code service.";
                [self updateControls];
                return;
            }
            std::string app = CoreGetKailleraServerAppName();
            std::string user = nickname;
            std::string selectedGame = hosting ? game : std::string{};
            n02::resetStateMachine();
            n02_kaillera_recording_enabled = false;
            n02::activateMode(0);
            if (!p2p_core_initialize(hosting, 0, app.data(), selectedGame.data(), user.data()))
            {
                n02::activateMode(1);
                self->_status.text = @"Could not open the peer-to-peer socket.";
                [self updateControls];
                return;
            }
            self->_traversalAddress = address;
            self->_direct = self->_connected = true;
            self->_hosting = hosting;
            self->_directPeer = self->_directReady = self->_directPeerCompatible = false;
            self->_directModeKnown = self->_directGameMatches = hosting;
            __weak MobileController* weakSelf = self;
            self->_traversal = std::make_unique<PeerTraversal>(
                [weakSelf](const std::string& message) {
                    MobileController* controller = weakSelf;
                    if (!controller) return;
                    std::string packet = message, server = controller->_traversalAddress;
                    p2p_send_ssrv_packet(packet.data(), static_cast<int>(packet.size()), server.data(), 6364);
                },
                [](const std::string& ip, int port, const std::string& token) {
                    in_addr parsed{};
                    if (inet_pton(AF_INET, ip.c_str(), &parsed) != 1) return;
                    std::string address = ip, packet = "N02TRAV1|PUNCH|" + token;
                    for (int i = 0; i < 10; ++i)
                        p2p_send_ssrv_packet(packet.data(), static_cast<int>(packet.size()), address.data(), port);
                },
                [](const std::string& ip, int port) {
                    in_addr parsed{};
                    if (inet_pton(AF_INET, ip.c_str(), &parsed) != 1) return false;
                    std::string address = ip;
                    return p2p_core_connect(address.data(), port);
                },
                [](const std::string& savedCode, const std::string& token) {
                    CoreSettingsSetValue(SettingsID::Kaillera_P2PStaticCode, savedCode);
                    CoreSettingsSetValue(SettingsID::Kaillera_P2PStaticCodeOwnerToken, token);
                    CoreSettingsSave();
                });
            if (hosting)
                self->_traversal->host(CoreSettingsGetStringValue(SettingsID::Kaillera_P2PStaticCode),
                    CoreSettingsGetStringValue(SettingsID::Kaillera_P2PStaticCodeOwnerToken), nowMillis());
            else self->_traversal->join(code, nowMillis());
            self->_status.text = hosting ? @"Getting a connect code…" : @"Connecting to the host…";
            [self updateControls];
        });
    });
}

- (void)endDirect
{
    if (!_direct || _playing) return;
    if (_traversal) _traversal->close();
    _traversal.reset();
    p2p_disconnect();
    p2p_core_cleanup();
    n02::resetStateMachine();
    n02::activateMode(1);
    _traversalAddress.clear();
    _direct = _connected = _hosting = _directPeer = _directReady = false;
    _directModeKnown = _directGameMatches = _directPeerCompatible = false;
    _status.text = @"Disconnected.";
    [self updateControls];
}

- (void)directPeerJoined
{
    if (!_direct) return;
    _directPeer = true;
    _directCompatibilityDeadline = nowMillis() + 5000;
    if (_hosting)
    {
        char mode[] = "RMGK:MODE:STD";
        p2p_send_chat(mode);
        std::string identity = peer_identity::message(CoreGetVersion());
        p2p_send_chat(identity.data());
    }
    _status.text = _directPeerCompatible ? @"Peer connected. Both players must select Ready." :
        @"Waiting for the peer's build confirmation.";
    [self updateControls];
}

- (void)directPeerLeft
{
    if (!_direct) return;
    _directPeer = _directReady = _directPeerCompatible = false;
    _directModeKnown = _directGameMatches = _hosting;
    if (_playing) [self stopGame];
    _status.text = @"Peer disconnected.";
    [self updateControls];
}

- (void)directPeerVersion:(NSString*)version
{
    if (!_direct || !_hosting) return;
    _directPeerCompatible = bytes(version) == CoreGetKailleraServerAppName();
    if (!_directPeerCompatible)
        _status.text = @"The peer must use this RMG-K build with Apple crossplay enabled.";
    [self updateControls];
}

- (void)directHostedGame:(NSString*)game
{
    if (!_direct || _hosting) return;
    _directGameMatches = bytes(game) == _gameName;
    if (!_directGameMatches) _status.text = @"The host selected a different ROM.";
    [self updateControls];
}

- (void)directMessage:(NSString*)message
{
    if (!_direct || _hosting) return;
    if ([message hasPrefix:@"RMGK:APPLE:"])
    {
        _directPeerCompatible = peer_identity::matches(bytes(message), CoreGetVersion());
        if (!_directPeerCompatible && _directReady) { p2p_set_ready(false); _directReady = false; }
        _status.text = _directPeerCompatible ? @"Build confirmed. Both players must select Ready." :
            @"The host must use this RMG-K build with Apple crossplay enabled.";
    }
    else if ([message isEqualToString:@"RMGK:MODE:STD"])
    {
        _directModeKnown = true;
        _status.text = _directPeerCompatible ? @"Standard netplay selected. Both players must select Ready." :
            @"Waiting for the host's build confirmation.";
    }
    else if ([message isEqualToString:@"RMGK:MODE:RB"])
    {
        _directModeKnown = false;
        if (_directReady) { p2p_set_ready(false); _directReady = false; }
        _status.text = @"Ask the host to select Standard netplay for iOS.";
    }
    [self updateControls];
}

- (void)hostRoom
{
    if (_networkMode.selectedSegmentIndex == 2) { [_lobby createRoom]; return; }
    if (_networkMode.selectedSegmentIndex == 1)
    {
        if (_direct && _hosting && _traversal && _traversal->isOpen())
        {
            UIPasteboard.generalPasteboard.string = display(_traversal->code());
            _status.text = @"Connect code copied.";
        }
        else [self beginDirect:YES];
        return;
    }
    if (!_host.enabled || _gameName.empty() || _gameName.size() > 127)
        return;
    _roomPlayers.clear();
    [_roomMessages removeAllObjects];
    _kailleraRoomGeneration.fetch_add(1);
    _hosting = _pendingRoom = true;
    kaillera_create_game(_gameName.data());
    _status.text = @"Creating room…";
    [self updateControls];
}

- (void)joinRoom:(UIButton*)sender
{
    if (_networkMode.selectedSegmentIndex == 2) { [self joinRollbackRoom:sender]; return; }
    if (_networkMode.selectedSegmentIndex == 1) { [self beginDirect:NO]; return; }
    if (_inRoom) { [self showKailleraRoom]; return; }
    if (!_join.enabled) return;
    __weak MobileController* weakSelf = self;
    KailleraRoomListController* list = [[KailleraRoomListController alloc] initWithSelection:^(unsigned int roomID) {
        [weakSelf joinKailleraRoom:roomID confirmedEmulator:nil];
    }];
    _roomList = list;
    [self refreshKailleraRooms];
    UINavigationController* navigation = [[UINavigationController alloc] initWithRootViewController:list];
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)joinKailleraRoom:(unsigned int)roomID confirmedEmulator:(NSString*)confirmedEmulator
{
    if (_networkMode.selectedSegmentIndex != 0 || !_connected || _inRoom || _pendingRoom ||
        _playing || _importing || _rom.empty()) return;

    const auto current = _rooms.find(roomID);
    const auto compatibility = current == _rooms.end() ? KailleraRoomCompatibility::DifferentBuild :
        roomCompatibility(current->second, _gameName, CoreGetKailleraServerAppName(), _kailleraPreset);
    if (compatibility == KailleraRoomCompatibility::ConfirmExternal && !confirmedEmulator)
    {
        NSString* emulator = display(current->second.emulator);
        UIAlertController* warning = [UIAlertController alertControllerWithTitle:@"Different emulator"
            message:[NSString stringWithFormat:@"The host uses %@. Use the same ROM and connection type. "
                @"The server may refuse to start, and the match may desync.", emulator]
            preferredStyle:UIAlertControllerStyleAlert];
        [warning addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        __weak MobileController* weakSelf = self;
        const auto generation = _kailleraGeneration.load();
        [warning addAction:[UIAlertAction actionWithTitle:@"Try joining" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            MobileController* controller = weakSelf;
            if (controller && controller->_kailleraGeneration.load() == generation)
                [controller joinKailleraRoom:roomID confirmedEmulator:emulator];
        }]];
        [self presentViewController:warning animated:YES completion:nil];
        return;
    }

    const bool join = confirmedEmulator ?
        compatibility == KailleraRoomCompatibility::ConfirmExternal && bytes(confirmedEmulator) == current->second.emulator :
        compatibility == KailleraRoomCompatibility::Compatible;
    if (!join)
    {
        _status.text = @"That room changed or closed. Open Rooms again.";
        return;
    }
    _roomPlayers.clear();
    [_roomMessages removeAllObjects];
    _kailleraRoomGeneration.fetch_add(1);
    _hosting = false;
    _pendingRoom = true;
    kaillera_join_game(roomID, _gameName.c_str());
    _status.text = @"Joining room…";
    [self updateControls];
}

- (void)refreshKailleraRooms
{
    KailleraRoomListController* list = _roomList;
    if (!list) return;
    NSMutableArray<NSDictionary*>* entries = [NSMutableArray arrayWithCapacity:_rooms.size()];
    const std::string app = CoreGetKailleraServerAppName();
    for (const auto& entry : _rooms)
    {
        const auto& room = entry.second;
        const auto compatibility = roomCompatibility(room, _rom.empty() ? std::string_view{} : std::string_view(_gameName), app, _kailleraPreset);
        NSString* reason = @"Room availability is unknown.";
        switch (compatibility)
        {
            case KailleraRoomCompatibility::NoROM: reason = @"Open a ROM to compare the game name."; break;
            case KailleraRoomCompatibility::DifferentBuild: reason = @"Requires the same RMG-K build and Apple crossplay mode."; break;
            case KailleraRoomCompatibility::DifferentROM: reason = @"The game name differs. Open the host's ROM."; break;
            case KailleraRoomCompatibility::ConfirmExternal: reason = @"Same game name. Confirm before trying a different emulator."; break;
            case KailleraRoomCompatibility::Compatible: reason = @"Matching game name and build. Use identical ROM files; the server decides availability."; break;
        }
        NSString* status = room.status == 0 ? @"Waiting" : (room.status == 1 || room.status == 2 ? @"Playing" : @"Unknown status");
        NSString* owner = room.owner.empty() ? @"Unknown host" : display(room.owner);
        NSString* players = room.players.empty() ? @"? players" : display(room.players);
        NSString* detail = [NSString stringWithFormat:@"%@ · %@ · %@\n%@\n%@", owner, players, status, display(room.emulator), reason];
        [entries addObject:@{ @"id": @(entry.first), @"name": display(room.name), @"detail": detail,
            @"reason": reason, @"compatible": @(compatibility == KailleraRoomCompatibility::Compatible ||
                compatibility == KailleraRoomCompatibility::ConfirmExternal) }];
    }
    [list updateRooms:entries];
}

- (void)refreshKailleraRoom
{
    KailleraRoomController* view = _roomView;
    if (!view) return;
    NSMutableArray<NSString*>* players = [NSMutableArray arrayWithCapacity:_roomPlayers.size()];
    for (const auto& entry : _roomPlayers)
        [players addObject:[NSString stringWithFormat:@"%@ · %d ms", display(entry.second.name), entry.second.ping]];
    [view updatePlayers:players messages:_roomMessages host:_hosting && _inRoom && !_playing];
}

- (void)showKailleraRoom
{
    if (!_connected || !_inRoom || _playing || self.presentedViewController) return;
    __weak MobileController* weakSelf = self;
    KailleraRoomController* view = [[KailleraRoomController alloc] initWithSend:^(NSString* text) {
        MobileController* controller = weakSelf;
        if (!controller || !controller->_connected || !controller->_inRoom || controller->_playing) return;
        NSData* data = [text dataUsingEncoding:NSUTF8StringEncoding];
        std::string message(data.length ? static_cast<const char*>(data.bytes) : "", data.length);
        if (validRoomChat(message)) kaillera_game_chat_send(message.data());
    } start:^{
        MobileController* controller = weakSelf;
        if (controller && controller->_connected && controller->_inRoom && controller->_hosting && !controller->_playing)
            [controller startRoom];
    } leave:^{
        MobileController* controller = weakSelf;
        if (controller && controller->_connected && controller->_inRoom && !controller->_playing) [controller leaveRoom];
    }];
    _roomView = view;
    [self refreshKailleraRoom];
    UINavigationController* navigation = [[UINavigationController alloc] initWithRootViewController:view];
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)startRoom
{
    if (_networkMode.selectedSegmentIndex == 2) { [_lobby startRoom]; return; }
    if (_direct)
    {
        if (!_start.enabled) return;
        _directReady = !_directReady;
        p2p_set_ready(_directReady);
        _status.text = _directReady ? @"Ready. Waiting for the other player." : @"Not ready.";
        [self updateControls];
    }
    else kaillera_start_game();
}

- (void)leaveRoom
{
    if (_networkMode.selectedSegmentIndex == 2) { [_lobby leaveRoom]; return; }
    if (_direct) { [self endDirect]; return; }
    _kailleraRoomGeneration.fetch_add(1);
    kaillera_leave_game();
    [self setInRoom:NO];
}

- (void)joinRollbackRoom:(UIButton*)sender
{
    UIAlertController* picker = [UIAlertController alertControllerWithTitle:@"Rollback rooms"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary* room in _lobby.rooms)
    {
        NSNumber* roomId = room[@"id"];
        if (![roomId isKindOfClass:NSNumber.class]) continue;
        NSString* title = [room[@"name"] isKindOfClass:NSString.class] ? room[@"name"] : @"Room";
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            [self->_lobby joinRoom:roomId];
        }]];
    }
    if (_lobby.rooms.count == 0) picker.message = @"No compatible rooms match this ROM and build.";
    [picker addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)watchLive:(UIButton*)sender
{
    if (!_watch.enabled) return;
    UIAlertController* picker = [UIAlertController alertControllerWithTitle:@"Live matches"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary* room in _lobby.liveMatches)
    {
        NSNumber* matchId = room[@"matchId"];
        if (![matchId isKindOfClass:NSNumber.class]) continue;
        NSString* title = [room[@"name"] isKindOfClass:NSString.class] ? room[@"name"] : @"Match";
        __weak MobileController* weakSelf = self;
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
            MobileController* controller = weakSelf;
            if (controller && controller->_watch.enabled) [controller->_lobby watchMatch:matchId];
        }]];
    }
    if (!_lobby.liveMatches.count) picker.message = @"No live matches match this ROM and build.";
    [picker addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)lobbySpectateBegin:(NSString*)game
{
    _spectateCleanupPending = true;
    if (!_active || _playing || _rom.empty() || !game.length)
    {
        [_lobby stopSpectating];
        return;
    }
    _watching = true;
    _watchGame = [game copy];
    _replayPlaying = true;
    n02::resetStateMachine();
    n02::activateMode(2);
    CoreClearSpectateKeyframe();
    if (!n02::playbackBeginStream()) [_lobby stopSpectating];
    else _status.text = @"Buffering live replay…";
    [self updateControls];
}

- (void)lobbySpectateData:(NSData*)data
{
    if (!_watching) return;
    if (!n02::playbackAppendBytes(data.bytes, static_cast<int>(data.length)))
    {
        [_lobby stopSpectating];
        return;
    }
    if (_probeSpectate && n02::playbackGetTotalFrames() >= n02::LIVE_REPLAY_BUFFER_FRAMES)
    {
        const BOOL pass = _probeSpectateKeyframe && n02::playbackHeaderReady() &&
            n02::playbackGetTotalFrames() == n02::LIVE_REPLAY_BUFFER_FRAMES;
        NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [(pass ? @"PASS\n" : @"FAIL\n") writeToURL:[documents URLByAppendingPathComponent:@"spectate-probe.txt"]
            atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
        _probeSpectate = false;
        [_lobby stopSpectating];
    }
}

- (BOOL)lobbySpectateCanAcceptKeyframe
{
    return _watching && n02::playbackGetTotalFrames() == 0;
}

- (void)lobbySpectateKeyframe:(NSData*)data frame:(int)frame
{
    if (!_watching || !data.length || frame < 0) return;
    if (_probeSpectate) _probeSpectateKeyframe = frame == 7 && data.length == 11;
    CoreStageSpectateKeyframe(static_cast<const unsigned char*>(data.bytes), static_cast<int>(data.length), frame);
}

- (void)clearSpectateSession
{
    if (!_spectateCleanupPending) return;
    _spectateCleanupPending = false;
    CoreSetNetplayCheats({});
    CoreClearNetplaySaveData();
    CoreClearNetplayGameOptions();
    CoreClearNetplayRomSettings();
    CoreClearSpectateKeyframe();
}

- (void)lobbySpectateEnded:(NSString*)reason
{
    if (!_watching)
    {
        if (!_playing) [self clearSpectateSession];
        _status.text = reason;
        return;
    }
    _watching = false;
    _watchGame = nil;
    n02::playbackStopStream();
    if (_playing)
    {
        _stopRequested = true;
        if ((CoreIsEmulationRunning() || CoreIsEmulationPaused()) && CoreStopEmulation())
            _stopRequested = false;
    }
    else
    {
        CoreMarkKailleraGameInactive();
        [self clearSpectateSession];
        n02::resetStateMachine();
        n02::activateMode(1);
        _replayPlaying = false;
    }
    _status.text = reason;
    [self updateControls];
}

- (void)lobbyStatus:(NSString*)status
{
    _status.text = status;
    if (_probeLobby)
    {
        NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [status writeToURL:[documents URLByAppendingPathComponent:@"lobby-probe-status.txt"]
                atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    }
}
- (void)lobbyChanged
{
    _connecting = false; _connected = _lobby.connected; _inRoom = _lobby.inRoom; _hosting = _lobby.hosting;
    if (_probeSpectate && _connected && !_probeSpectateRequested && _lobby.liveMatches.count)
    {
        _probeSpectateRequested = true;
        [_lobby watchMatch:_lobby.liveMatches.firstObject[@"matchId"]];
    }
    if (_probeLobby && _connected && !_probeLobbyRequested)
    {
        _probeLobbyRequested = true;
        [_lobby createRoom];
    }
    if (_probeLobby && _inRoom && _hosting)
    {
        NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [@"PASS\n" writeToURL:[documents URLByAppendingPathComponent:@"lobby-probe.txt"]
                  atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
        _probeLobby = false;
        [_lobby disconnect];
    }
    [self updateControls];
}
- (void)lobbyStartMatch:(NSString*)address player:(int)player
{
    if (!_active || _rom.empty() || _playing) { [_lobby finishMatch]; return; }
    _lobbyMatch = true;
    [self launchGame:player address:address port:0];
}

- (void)playOffline { [self launchGame:0]; }

- (void)startMatch:(NSString*)name player:(int)player players:(int)players
{
    const bool gameMatches = _watching ? [name isEqualToString:_watchGame] : bytes(name) == _gameName;
    if (!_active || _rom.empty() || !gameMatches || player < 1 || player > players || players > 4 ||
        (_direct && (!_directPeer || !_directModeKnown || !_directGameMatches || !_directPeerCompatible)))
    {
        CoreEndKailleraGame();
        if (_watching) [_lobby stopSpectating];
        _status.text = @"Could not start: the room must use the currently open ROM.";
        return;
    }
    [_roomView dismissViewControllerAnimated:NO completion:nil];
    [self launchGame:player];
}

- (void)launchGame:(int)player
{
    [self launchGame:player address:player ? @"KAILLERA" : @"" port:-1];
}

- (void)launchGame:(int)player address:(NSString*)address port:(int)port
{
    if (_playing)
        return;

    _playing = true;
    _stopRequested = false;
    _menuScroll.hidden = YES;
    _game.hidden = NO;
    _stop.hidden = NO;
    [self.view endEditing:YES];
    [self.view layoutIfNeeded];
    const int width = static_cast<int>(_game.bounds.size.width);
    const int height = static_cast<int>(_game.bounds.size.height);
    CoreSettingsSetValue("Video-General", "ScreenWidth", width);
    CoreSettingsSetValue("Video-General", "ScreenHeight", height);
    if (!MobileVideoInit((CAEAGLLayer*)_game.layer, width, height))
    {
        [self finishGame:display(CoreGetError()) online:player != 0];
        return;
    }

    const auto rom = _rom;
    const std::string netAddress = bytes(address);
    std::thread([self, rom, player, netAddress, port] {
        @autoreleasepool
        {
            NSString* error = CoreStartEmulation(rom, {}, netAddress, port, player) ?
                nil : display(CoreGetError());
            dispatch_async(dispatch_get_main_queue(), ^{ [self finishGame:error online:player != 0]; });
        }
    }).detach();
}

- (void)finishGame:(NSString*)error online:(BOOL)online
{
    if (_watching) [_lobby stopSpectating];
    if (_lobbyMatch) { [_lobby finishMatch]; _lobbyMatch = false; }
    else if (online)
    {
        CoreEndKailleraGame();
        n02::resetStateMachine();
    }
    if (_replayPlaying)
    {
        _replayPlaying = false;
        CoreClearSpectateKeyframe();
        n02::activateMode(1);
    }
    _playing = _stopRequested = false;
    [self clearSpectateSession];
    if (_direct) _directReady = false;
    _stop.hidden = _game.hidden = YES;
    _menuScroll.hidden = NO;
    _status.text = error ?: @"Game ended.";
    [self updateControls];
    if (!_active && _direct) [self endDirect];
    if (!_active && _networkMode.selectedSegmentIndex == 2) [_lobby disconnect];
}

- (void)stopGame
{
    if (_watching) { [_lobby stopSpectating]; return; }
    if (_playing)
    {
        _stopRequested = true;
        if (_direct) p2p_request_game_abort();
        else if (_connected && !_lobbyMatch) kaillera_request_game_abort();
        if ((CoreIsEmulationRunning() || CoreIsEmulationPaused()) && CoreStopEmulation())
            _stopRequested = false;
    }
}

- (void)tick
{
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_EVENT_FIRST, SDL_EVENT_LAST);
    if (_networkMode.selectedSegmentIndex == 2)
    {
        [_lobby tick];
        if (_lobbyMatch && CoreIsEmulationRunning()) [_lobby notifyStarted];
    }
    // A header can arrive before its keyframe. Wait for the input tail so a
    // staged keyframe is visible before the emulation thread's first poll.
    if (_watching && !_playing && !_probeSpectate && n02::playbackGetTotalFrames() > 0)
        n02::processStateMachineStep();
    if (_playing)
    {
        if (_stopRequested && (CoreIsEmulationRunning() || CoreIsEmulationPaused()) && CoreStopEmulation())
            _stopRequested = false;
    }
    else if (_connected && _active && _networkMode.selectedSegmentIndex != 2)
    {
        n02::processStateMachineStep();
        if (_direct && _traversal)
        {
            const auto now = nowMillis();
            _traversal->tick(now, p2p_is_connected());
            if (!_traversal->error().empty()) _status.text = display(_traversal->error());
            else if (_hosting && !_directPeer && _traversal->isOpen())
                _status.text = [@"Share connect code: " stringByAppendingString:display(_traversal->code())];
            if (_directPeer && !_directPeerCompatible && now >= _directCompatibilityDeadline)
                _status.text = @"The peer must use this RMG-K build with Apple crossplay enabled.";
            if (_directPeer && now >= _nextP2PPing) { p2p_ping(); _nextP2PPing = now + 1000; }
        }
    }
}

- (void)setGameActive:(BOOL)active
{
    _active = active;
    MobileVideoSetActive(active);
    if (!active)
    {
        if (_lobby.spectating) [_lobby stopSpectating];
        [self stopGame];
        if (_direct && !_playing) [self endDirect];
        if (_networkMode.selectedSegmentIndex == 2 && !_playing) [_lobby disconnect];
    }
}

@end

@interface MobileScene : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow* window;
@end

@implementation MobileScene
- (void)scene:(UIScene*)scene willConnectToSession:(UISceneSession*)session options:(UISceneConnectionOptions*)options
{
    if (![scene isKindOfClass:UIWindowScene.class])
        return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene*)scene];
    self.window.rootViewController = [[MobileController alloc] init];
    [self.window makeKeyAndVisible];
}

- (void)sceneDidBecomeActive:(UIScene*)scene
{
    [(MobileController*)self.window.rootViewController setGameActive:YES];
}

- (void)sceneWillResignActive:(UIScene*)scene
{
    [(MobileController*)self.window.rootViewController setGameActive:NO];
}
@end

@interface MobileDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation MobileDelegate
@end

int main(int argc, char** argv)
{
    @autoreleasepool
    {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(MobileDelegate.class));
    }
}
