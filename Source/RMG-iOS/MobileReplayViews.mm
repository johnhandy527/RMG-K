#import "MobileReplayViews.hpp"
#include "MobileReplay.hpp"

@implementation MobileReplayListController
{
    NSArray<NSURL*>* _files;
    void (^_selection)(NSURL*);
}

- (instancetype)initWithDirectory:(NSURL*)directory selection:(void (^)(NSURL*))selection
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self)
    {
        _selection = [selection copy];
        NSArray<NSURL*>* entries = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
            includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
        NSPredicate* filter = [NSPredicate predicateWithBlock:^BOOL(NSURL* url, NSDictionary*) {
            return [url.pathExtension.lowercaseString isEqualToString:@"krec"];
        }];
        _files = [[entries filteredArrayUsingPredicate:filter] sortedArrayUsingComparator:^NSComparisonResult(NSURL* a, NSURL* b) {
            NSDate *aDate = nil, *bDate = nil;
            [a getResourceValue:&aDate forKey:NSURLContentModificationDateKey error:nil];
            [b getResourceValue:&bDate forKey:NSURLContentModificationDateKey error:nil];
            return [(bDate ?: NSDate.distantPast) compare:(aDate ?: NSDate.distantPast)];
        }];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Replays";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(close)];
    if (!_files.count)
    {
        UILabel* empty = [[UILabel alloc] init];
        empty.text = @"No recorded Kaillera matches yet.";
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        self.tableView.backgroundView = empty;
    }
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section { return _files.count; }
- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath
{
    UITableViewCell* cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSURL* url = _files[indexPath.row];
    MobileReplayInfo info;
    if (readMobileReplayInfo(url.fileSystemRepresentation, info))
    {
        cell.textLabel.text = [NSString stringWithUTF8String:info.game.c_str()] ?: url.lastPathComponent;
        cell.detailTextLabel.text = url.lastPathComponent;
    }
    else
    {
        cell.textLabel.text = url.lastPathComponent;
        cell.detailTextLabel.text = @"Unavailable or invalid replay";
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath
{
    NSURL* url = _files[indexPath.row];
    [self dismissViewControllerAnimated:YES completion:^{ if (self->_selection) self->_selection(url); }];
}
@end
