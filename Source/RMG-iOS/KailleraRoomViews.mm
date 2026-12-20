#import "KailleraRoomViews.hpp"
#include "KailleraRooms.hpp"

@implementation KailleraRoomListController
{
    NSArray<NSDictionary*>* _rooms;
    void (^_selection)(unsigned int);
}

- (instancetype)initWithSelection:(void (^)(unsigned int))selection
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped]))
    {
        _selection = [selection copy];
        _rooms = @[];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Kaillera rooms";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    [self updateRooms:_rooms];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)updateRooms:(NSArray<NSDictionary*>*)rooms
{
    _rooms = [rooms copy];
    if (!self.isViewLoaded) return;
    [self.tableView reloadData];
    UILabel* empty = [[UILabel alloc] init];
    empty.numberOfLines = 0;
    empty.textAlignment = NSTextAlignmentCenter;
    empty.textColor = UIColor.secondaryLabelColor;
    empty.text = @"No rooms on this server yet.";
    self.tableView.backgroundView = _rooms.count ? nil : empty;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section { return _rooms.count; }

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath
{
    static NSString* identifier = @"room";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    NSDictionary* room = _rooms[indexPath.row];
    cell.textLabel.text = room[@"name"];
    cell.detailTextLabel.text = room[@"detail"];
    cell.detailTextLabel.numberOfLines = 0;
    cell.accessoryType = [room[@"compatible"] boolValue] ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath
{
    NSDictionary* room = _rooms[indexPath.row];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (![room[@"compatible"] boolValue])
    {
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Cannot join yet"
            message:room[@"reason"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    unsigned int roomID = [room[@"id"] unsignedIntValue];
    [self dismissViewControllerAnimated:YES completion:^{ if (self->_selection) self->_selection(roomID); }];
}
@end

@interface KailleraRoomController () <UITextFieldDelegate>
- (void)sendMessage;
@end

@implementation KailleraRoomController
{
    void (^_send)(NSString*);
    void (^_start)(void);
    void (^_leave)(void);
    UITextView* _players;
    UITextView* _messages;
    UITextField* _entry;
    UIButton* _startButton;
    NSArray<NSString*>* _playerData;
    NSArray<NSString*>* _messageData;
    BOOL _host;
}

- (instancetype)initWithSend:(void (^)(NSString*))send start:(void (^)(void))start leave:(void (^)(void))leave
{
    if ((self = [super init]))
    {
        _send = [send copy]; _start = [start copy]; _leave = [leave copy];
        _playerData = @[]; _messageData = @[];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Room";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    _players = [[UITextView alloc] init]; _players.editable = NO;
    _messages = [[UITextView alloc] init]; _messages.editable = NO;
    _players.font = _messages.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _players.backgroundColor = _messages.backgroundColor = UIColor.secondarySystemBackgroundColor;
    [_players.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    UILabel* playersLabel = [[UILabel alloc] init]; playersLabel.text = @"Players";
    UILabel* chatLabel = [[UILabel alloc] init]; chatLabel.text = @"Room chat";
    UIStackView* playerColumn = [[UIStackView alloc] initWithArrangedSubviews:@[playersLabel, _players]];
    UIStackView* chatColumn = [[UIStackView alloc] initWithArrangedSubviews:@[chatLabel, _messages]];
    playerColumn.axis = chatColumn.axis = UILayoutConstraintAxisVertical;
    playerColumn.spacing = chatColumn.spacing = 4;
    UIStackView* content = [[UIStackView alloc] initWithArrangedSubviews:@[playerColumn, chatColumn]];
    content.spacing = 8;
    [playerColumn.widthAnchor constraintEqualToAnchor:content.widthAnchor multiplier:0.3].active = YES;
    _entry = [[UITextField alloc] init];
    _entry.borderStyle = UITextBorderStyleRoundedRect; _entry.placeholder = @"Message";
    _entry.returnKeyType = UIReturnKeySend; _entry.delegate = self;
    UIButton* send = [UIButton buttonWithType:UIButtonTypeSystem]; [send setTitle:@"Send" forState:UIControlStateNormal];
    [send addTarget:self action:@selector(sendMessage) forControlEvents:UIControlEventTouchUpInside];
    _startButton = [UIButton buttonWithType:UIButtonTypeSystem]; [_startButton setTitle:@"Start match" forState:UIControlStateNormal];
    [_startButton addTarget:self action:@selector(startMatch) forControlEvents:UIControlEventTouchUpInside];
    UIButton* leave = [UIButton buttonWithType:UIButtonTypeSystem]; [leave setTitle:@"Leave room" forState:UIControlStateNormal];
    [leave addTarget:self action:@selector(leaveRoom) forControlEvents:UIControlEventTouchUpInside];
    UIStackView* entryRow = [[UIStackView alloc] initWithArrangedSubviews:@[_entry, send, _startButton, leave]];
    entryRow.spacing = 8;
    UIStackView* root = [[UIStackView alloc] initWithArrangedSubviews:@[content, entryRow]];
    root.axis = UILayoutConstraintAxisVertical; root.spacing = 8; root.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:root];
    UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [root.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [root.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [root.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [root.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-8]
    ]];
    [self updatePlayers:_playerData messages:_messageData host:_host];
}

- (void)updatePlayers:(NSArray<NSString*>*)players messages:(NSArray<NSString*>*)messages host:(BOOL)host
{
    _playerData = [players copy]; _messageData = [messages copy]; _host = host;
    if (!self.isViewLoaded) return;
    _players.text = _playerData.count ? [_playerData componentsJoinedByString:@"\n"] : @"Waiting for player list…";
    NSString* text = [_messageData componentsJoinedByString:@"\n"];
    if (![_messages.text isEqualToString:text])
    {
        _messages.text = text;
        if (text.length) [_messages scrollRangeToVisible:NSMakeRange(text.length - 1, 1)];
    }
    _startButton.enabled = host;
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)startMatch { if (_start) _start(); }
- (void)leaveRoom { if (_leave) _leave(); }

- (void)sendMessage
{
    NSString* text = [_entry.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData* encoded = [text dataUsingEncoding:NSUTF8StringEncoding];
    std::string_view data(encoded.length ? static_cast<const char*>(encoded.bytes) : "", encoded.length);
    if (!validRoomChat(data))
    {
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Message not sent"
            message:@"Enter a message of up to 127 UTF-8 bytes." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (_send) _send(text);
    _entry.text = @"";
}

- (BOOL)textFieldShouldReturn:(UITextField*)textField { [self sendMessage]; return NO; }
@end

namespace
{
UIView* findView(UIView* root, Class type, NSString* text)
{
    if ([root isKindOfClass:type])
    {
        if (!text || ([root isKindOfClass:UITextView.class] && [((UITextView*)root).text isEqualToString:text])) return root;
    }
    for (UIView* child in root.subviews)
        if (UIView* found = findView(child, type, text)) return found;
    return nil;
}
}

BOOL ProbeKailleraRoomViews(void)
{
    KailleraRoomListController* list = [[KailleraRoomListController alloc] initWithSelection:^(unsigned int) {}];
    [list updateRooms:@[
        @{ @"id": @1, @"name": @"Compatible", @"detail": @"Matching game", @"reason": @"", @"compatible": @YES },
        @{ @"id": @2, @"name": @"Other", @"detail": @"Different build", @"reason": @"Different build", @"compatible": @NO }
    ]];
    [list loadViewIfNeeded];
    if ([list tableView:list.tableView numberOfRowsInSection:0] != 2) return NO;
    UITableViewCell* cell = [list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
    if (![cell.textLabel.text isEqualToString:@"Other"] || ![cell.detailTextLabel.text isEqualToString:@"Different build"]) return NO;
    [list updateRooms:@[]];
    if ([list tableView:list.tableView numberOfRowsInSection:0] != 0) return NO;
    __block NSString* sent = nil;
    KailleraRoomController* room = [[KailleraRoomController alloc] initWithSend:^(NSString* text) { sent = text; }
        start:^{} leave:^{}];
    [room updatePlayers:@[@"Player · 10 ms"] messages:@[@"Player: Hello"] host:YES];
    [room loadViewIfNeeded];
    if (!findView(room.view, UITextView.class, @"Player · 10 ms") || !findView(room.view, UITextView.class, @"Player: Hello")) return NO;
    UITextField* field = (UITextField*)findView(room.view, UITextField.class, nil);
    if (!field) return NO;
    field.text = @"Hello";
    [room sendMessage];
    return [sent isEqualToString:@"Hello"] && field.text.length == 0;
}
