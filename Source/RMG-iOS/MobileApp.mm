#import <UIKit/UIKit.h>
#import <QuartzCore/CAEAGLLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "MobileVideo.hpp"

#include <RMG-Core/CachedRomHeaderAndSettings.hpp>
#include <RMG-Core/Core.hpp>
#include <RMG-Core/Directories.hpp>
#include <RMG-Core/Emulation.hpp>
#include <RMG-Core/Error.hpp>
#include <RMG-Core/Kaillera.hpp>
#include <RMG-Core/Plugins.hpp>
#define CORE_INTERNAL
#include <RMG-Core/Settings.hpp>
#undef CORE_INTERNAL
#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#include <kcore/kaillera_core.h>
#include <n02_client.h>

#include <algorithm>
#include <map>
#include <string>
#include <thread>

namespace
{
struct Room
{
    std::string name;
    std::string emulator;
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
}

@interface GameView : UIView
@end

@implementation GameView
+ (Class)layerClass { return CAEAGLLayer.class; }
@end

@interface MobileController : UIViewController <UIDocumentPickerDelegate>
- (void)setGameActive:(BOOL)active;
@end

@implementation MobileController
{
    UIStackView* _menu;
    GameView* _game;
    UILabel* _status;
    UITextField* _server;
    UITextField* _port;
    UITextField* _nickname;
    UIButton* _connect;
    UIButton* _choose;
    UIButton* _play;
    UIButton* _host;
    UIButton* _join;
    UIButton* _start;
    UIButton* _leave;
    UIButton* _stop;
    NSTimer* _timer;
    NSURL* _scopedROM;
    std::filesystem::path _rom;
    std::string _gameName;
    std::map<unsigned int, Room> _rooms;
    bool _initialized;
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
    _play = [self button:@"Play offline" action:@selector(playOffline)];
    _connect = [self button:@"Connect" action:@selector(toggleConnection)];
    _host = [self button:@"Host room" action:@selector(hostRoom)];
    _join = [self button:@"Join room" action:@selector(joinRoom:)];
    _start = [self button:@"Start match" action:@selector(startRoom)];
    _leave = [self button:@"Leave room" action:@selector(leaveRoom)];

    UIStackView* address = [[UIStackView alloc] initWithArrangedSubviews:@[_server, _port]];
    address.spacing = 8;
    UIStackView* actions = [[UIStackView alloc] initWithArrangedSubviews:@[_choose, _play, _connect]];
    actions.distribution = UIStackViewDistributionFillEqually;
    UIStackView* roomActions = [[UIStackView alloc] initWithArrangedSubviews:@[_host, _join, _start, _leave]];
    roomActions.distribution = UIStackViewDistributionFillEqually;
    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[_status, address, _nickname, actions, roomActions]];
    _menu.axis = UILayoutConstraintAxisVertical;
    _menu.spacing = 8;
    _menu.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_menu];

    UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_menu.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_menu.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_menu.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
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
}

- (void)installKailleraCallbacks
{
    __weak MobileController* weakSelf = self;
    n02::UICallbacks callbacks{};
    callbacks.kailleraGameAddCallback = [weakSelf](char* name, unsigned int id, char* emulator, char*, char*, char) {
        [weakSelf setRoom:id name:name emulator:emulator];
    };
    callbacks.kailleraGameCreateCallback = [weakSelf](char* name, unsigned int id, char* emulator, char*) {
        [weakSelf setRoom:id name:name emulator:emulator];
    };
    callbacks.kailleraGameCloseCallback = [weakSelf](unsigned int id) { [weakSelf removeRoom:id]; };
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
{
    // All n02 callbacks for room metadata run on the polling thread.
    // During login that is the worker; during lobby polling it is the UI thread.
    Room room{name ? name : "", emulator ? emulator : ""};
    dispatch_async(dispatch_get_main_queue(), ^{ self->_rooms[roomID] = room; });
}

- (void)removeRoom:(unsigned int)roomID
{
    dispatch_async(dispatch_get_main_queue(), ^{ self->_rooms.erase(roomID); });
}

- (void)setInRoom:(BOOL)inRoom
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_connected)
            return;
        self->_inRoom = inRoom;
        self->_pendingRoom = false;
        if (!inRoom)
            self->_hosting = false;
        self->_status.text = inRoom ? @"In the Kaillera room." : @"Connected to the Kaillera server.";
        [self updateControls];
    });
}

- (void)updateControls
{
    _choose.enabled = _initialized && !_playing && !_inRoom && !_pendingRoom && !_connecting;
    _play.enabled = _choose.enabled && !_rom.empty() && !_connected;
    _connect.enabled = _initialized && !_connecting && !_playing;
    _server.enabled = _port.enabled = _nickname.enabled = !_connected && !_connecting;
    _host.enabled = _join.enabled = _connected && !_inRoom && !_pendingRoom && !_rom.empty();
    _start.enabled = _connected && _inRoom && _hosting && !_playing;
    _leave.enabled = _connected && (_inRoom || _pendingRoom) && !_playing;
    [_connect setTitle:_connected ? @"Disconnect" : @"Connect" forState:UIControlStateNormal];
}

- (void)chooseROM
{
    UIDocumentPickerViewController* picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:NO];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController*)controller didPickDocumentsAtURLs:(NSArray<NSURL*>*)URLs
{
    NSURL* url = URLs.firstObject;
    if (!url.isFileURL)
        return;
    const bool scoped = [url startAccessingSecurityScopedResource];
    const std::filesystem::path candidate(url.fileSystemRepresentation);
    CoreRomType type;
    CoreRomSettings settings;
    if (!CoreGetCachedRomHeaderAndSettings(candidate, &type, nullptr, &settings, nullptr) ||
        type != CoreRomType::Cartridge)
    {
        if (scoped)
            [url stopAccessingSecurityScopedResource];
        _status.text = @"Could not open that N64 cartridge ROM.";
        return;
    }
    [_scopedROM stopAccessingSecurityScopedResource];
    _scopedROM = scoped ? url : nil;
    _rom = candidate;
    _gameName = settings.GoodName;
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
    if (_connected)
    {
        kaillera_disconnect(nullptr);
        kaillera_core_cleanup();
        n02::resetStateMachine();
        _connected = _inRoom = _pendingRoom = _hosting = false;
        _rooms.clear();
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

    _connecting = true;
    _rooms.clear();
    _status.text = @"Connecting to Kaillera…";
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool
        {
            std::string app = CoreGetKailleraServerAppName();
            std::string host = address;
            std::string user = nickname;
            const bool success = kaillera_core_initialize(0, app.data(), user.data(), 1) &&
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

- (void)hostRoom
{
    if (!_host.enabled || _gameName.empty() || _gameName.size() > 127)
        return;
    _hosting = _pendingRoom = true;
    kaillera_create_game(_gameName.data());
    _status.text = @"Creating room…";
    [self updateControls];
}

- (void)joinRoom:(UIButton*)sender
{
    UIAlertController* picker = [UIAlertController alertControllerWithTitle:@"Interpreter rooms"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    const std::string app = CoreGetKailleraServerAppName();
    NSUInteger count = 0;
    for (const auto& entry : _rooms)
    {
        const unsigned int roomID = entry.first;
        const Room& room = entry.second;
        if (room.name != _gameName || room.emulator != app)
            continue;
        [picker addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ (#%u)", display(room.name), roomID]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
                auto current = self->_rooms.find(roomID);
                if (current == self->_rooms.end() || current->second.name != self->_gameName ||
                    current->second.emulator != app || !self->_join.enabled)
                    return;
                self->_pendingRoom = true;
                kaillera_join_game(roomID, self->_gameName.c_str());
                self->_status.text = @"Joining room…";
                [self updateControls];
            }]];
        if (++count == 25)
            break;
    }
    if (count == 0)
        picker.message = @"No rooms match this ROM and RMG-K version. Desktop peers must start with --kaillera-apple-crossplay.";
    [picker addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)startRoom { kaillera_start_game(); }

- (void)leaveRoom
{
    kaillera_leave_game();
    [self setInRoom:NO];
}

- (void)playOffline { [self launchGame:0]; }

- (void)startMatch:(NSString*)name player:(int)player players:(int)players
{
    if (!_active || _rom.empty() || bytes(name) != _gameName || player < 1 || player > players || players > 4)
    {
        CoreEndKailleraGame();
        _status.text = @"Could not start: the room must use the currently open ROM.";
        return;
    }
    [self launchGame:player];
}

- (void)launchGame:(int)player
{
    if (_playing)
        return;

    _playing = true;
    _stopRequested = false;
    _menu.hidden = YES;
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
    std::thread([self, rom, player] {
        @autoreleasepool
        {
            NSString* error = CoreStartEmulation(rom, {}, player ? "KAILLERA" : "", -1, player) ?
                nil : display(CoreGetError());
            dispatch_async(dispatch_get_main_queue(), ^{ [self finishGame:error online:player != 0]; });
        }
    }).detach();
}

- (void)finishGame:(NSString*)error online:(BOOL)online
{
    if (online)
    {
        CoreEndKailleraGame();
        n02::resetStateMachine();
    }
    _playing = _stopRequested = false;
    _stop.hidden = _game.hidden = YES;
    _menu.hidden = NO;
    _status.text = error ?: @"Game ended.";
    [self updateControls];
}

- (void)stopGame
{
    if (_playing)
    {
        _stopRequested = true;
        if (_connected)
            kaillera_request_game_abort();
        if ((CoreIsEmulationRunning() || CoreIsEmulationPaused()) && CoreStopEmulation())
            _stopRequested = false;
    }
}

- (void)tick
{
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_EVENT_FIRST, SDL_EVENT_LAST);
    if (_playing)
    {
        if (_stopRequested && (CoreIsEmulationRunning() || CoreIsEmulationPaused()) && CoreStopEmulation())
            _stopRequested = false;
    }
    else if (_connected && _active)
    {
        n02::processStateMachineStep();
    }
}

- (void)setGameActive:(BOOL)active
{
    _active = active;
    MobileVideoSetActive(active);
    if (!active)
        [self stopGame];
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
