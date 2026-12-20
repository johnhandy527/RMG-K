#import "KailleraServers.hpp"
#include "KailleraDirectory.hpp"

@implementation KailleraServers
{
    std::vector<KailleraServer> _servers;
    NSURLSessionDataTask* _task;
    void (^_selection)(NSString*, NSUInteger);
    NSUInteger _requestID;
}

- (instancetype)initWithSelection:(void (^)(NSString*, NSUInteger))selection
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) _selection = [selection copy];
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Kaillera servers";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshServers)];
    [self refreshServers];
}

- (void)close
{
    ++_requestID;
    [_task cancel];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)showMessage:(NSString*)message
{
    UILabel* label = [[UILabel alloc] init];
    label.text = message;
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.tableView.backgroundView = label;
}

- (void)refreshServers
{
    [_task cancel];
    const NSUInteger requestID = ++_requestID;
    _servers.clear();
    [self.tableView reloadData];
    [self showMessage:@"Loading servers…"];
    NSURL* url = [NSURL URLWithString:@"https://kaillerareborn.2manygames.fr/server_list.php"];
    NSURLRequest* request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    __weak KailleraServers* weakSelf = self;
    _task = [NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            KailleraServers* strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_requestID != requestID) return;
            NSHTTPURLResponse* http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse*)response : nil;
            if (error || http.statusCode != 200 || !data || data.length > 1024 * 1024)
            {
                [strongSelf showMessage:@"Could not load servers. Refresh or enter an address manually."];
                return;
            }
            if (data.length)
                strongSelf->_servers = parseKailleraDirectory(std::string_view(static_cast<const char*>(data.bytes), data.length));
            [strongSelf.tableView reloadData];
            if (strongSelf->_servers.empty()) [strongSelf showMessage:@"No public servers available. Refresh or enter an address manually."];
            else strongSelf.tableView.backgroundView = nil;
        });
    }];
    [_task resume];
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section
{
    return static_cast<NSInteger>(_servers.size());
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath
{
    static NSString* identifier = @"server";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    const auto& server = _servers[static_cast<size_t>(indexPath.row)];
    auto text = [](const std::string& value) { return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding] ?: @""; };
    cell.textLabel.text = text(server.name);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@:%u  ·  %@  ·  %@", text(server.host), server.port,
                                 text(server.players), text(server.region)];
    cell.detailTextLabel.numberOfLines = 2;
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath
{
    const auto& server = _servers[static_cast<size_t>(indexPath.row)];
    NSString* host = [[NSString alloc] initWithBytes:server.host.data() length:server.host.size() encoding:NSUTF8StringEncoding];
    if (host && _selection) _selection(host, server.port);
    [self close];
}
@end
