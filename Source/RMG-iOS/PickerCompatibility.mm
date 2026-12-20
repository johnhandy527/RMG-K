#import "PickerCompatibility.hpp"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <atomic>
#include <cstdlib>
#include <dlfcn.h>

namespace
{
std::atomic_bool hostFixEnabled{false};
NSString* hostIdentifier;
IMP previousSetter;

void setPickerHost(id object, SEL selector, NSString* identifier)
{
    NSString* selected = hostFixEnabled.load() && hostIdentifier.length ? hostIdentifier : identifier;
    reinterpret_cast<void (*)(id, SEL, NSString*)>(previousSetter)(object, selector, selected);
}

NSString* signedHostIdentifier()
{
    static void* security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
    if (!security) return nil;
    using CreateTask = CFTypeRef (*)(CFAllocatorRef);
    using CopyEntitlement = CFTypeRef (*)(CFTypeRef, CFStringRef, CFErrorRef*);
    auto create = reinterpret_cast<CreateTask>(dlsym(security, "SecTaskCreateFromSelf"));
    auto copy = reinterpret_cast<CopyEntitlement>(dlsym(security, "SecTaskCopyValueForEntitlement"));
    if (!create || !copy) return nil;
    CFTypeRef task = create(kCFAllocatorDefault);
    if (!task) return nil;
    CFErrorRef error = nullptr;
    CFTypeRef value = copy(task, CFSTR("application-identifier"), &error);
    CFRelease(task);
    if (error) CFRelease(error);
    if (!value) return nil;
    NSString* identifier = CFGetTypeID(value) == CFStringGetTypeID() ? [(__bridge NSString*)value copy] : nil;
    CFRelease(value);
    NSRange dot = [identifier rangeOfString:@"."];
    if (!identifier.length || dot.location == NSNotFound || dot.location + 1 >= identifier.length) return nil;
    return [identifier substringFromIndex:dot.location + 1];
}
}

BOOL SetPickerHostFixEnabled(BOOL enabled, NSString** error)
{
    if (!enabled) { hostFixEnabled = false; return YES; }
    NSString* identifier = signedHostIdentifier();
    if (!identifier.length)
    {
        if (error) *error = @"Could not determine the signed host identity. Enable Fix File Picker in Strata instead.";
        return NO;
    }
    if (!previousSetter)
    {
        Class configuration = NSClassFromString(@"DOCConfiguration");
        if (!configuration)
        {
            dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
            configuration = NSClassFromString(@"DOCConfiguration");
        }
        SEL selector = NSSelectorFromString(@"setHostIdentifier:");
        Method method = configuration ? class_getInstanceMethod(configuration, selector) : nullptr;
        if (!method || method_getNumberOfArguments(method) != 3)
        {
            if (error) *error = @"This iOS version does not expose the Strata picker fix. Enable it in Strata instead.";
            return NO;
        }
        previousSetter = method_getImplementation(method);
        class_replaceMethod(configuration, selector, reinterpret_cast<IMP>(setPickerHost), method_getTypeEncoding(method));
    }
    if (!hostIdentifier) hostIdentifier = identifier;
    hostFixEnabled = true;
    return YES;
}

BOOL PrepareLegacyPickerInbox(NSString** error)
{
    const char* tmp = std::getenv("TMPDIR");
    NSString* temporary = tmp ? [NSString stringWithUTF8String:tmp] : nil;
    NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
    if (!temporary.length || !bundle.length || [bundle containsString:@"/"])
    {
        if (error) *error = @"Could not locate the picker Inbox. Enable the legacy fix in Strata instead.";
        return NO;
    }
    NSFileManager* fm = NSFileManager.defaultManager;
    NSString* inbox = [NSHomeDirectory() stringByAppendingPathComponent:@"Inbox"];
    NSError* problem = nil;
    if (![fm createDirectoryAtPath:inbox withIntermediateDirectories:YES attributes:nil error:&problem])
    {
        if (error) *error = problem.localizedDescription;
        return NO;
    }
    NSString* link = [temporary stringByAppendingPathComponent:[bundle stringByAppendingString:@"-Inbox"]];
    NSDictionary* attributes = [fm attributesOfItemAtPath:link error:nullptr];
    if (attributes)
    {
        NSString* target = [fm destinationOfSymbolicLinkAtPath:link error:nullptr];
        NSString* absoluteTarget = target.isAbsolutePath ? target : [[link stringByDeletingLastPathComponent] stringByAppendingPathComponent:target ?: @""];
        if (target && [absoluteTarget.stringByStandardizingPath isEqualToString:inbox.stringByStandardizingPath]) return YES;
        if (error) *error = @"A different picker Inbox already exists. Enable the legacy fix in Strata and retry.";
        return NO;
    }
    if (![fm createSymbolicLinkAtPath:link withDestinationPath:inbox error:&problem])
    {
        if (error) *error = problem.localizedDescription;
        return NO;
    }
    return YES;
}

NSURL* CopyPickedROMToDocuments(NSURL* source, NSURL** createdDirectory, NSError** error)
{
    NSFileManager* fm = NSFileManager.defaultManager;
    NSURL* documents = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL* directory = [[documents URLByAppendingPathComponent:@"Imported ROMs" isDirectory:YES]
                        URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (!documents || !source.lastPathComponent.length ||
        ![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSURL* destination = [directory URLByAppendingPathComponent:source.lastPathComponent isDirectory:NO];
    BOOL scoped = [source startAccessingSecurityScopedResource];
    __block BOOL copied = NO;
    __block NSError* copyError = nil;
    NSFileCoordinator* coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateReadingItemAtURL:source options:0 error:&copyError byAccessor:^(NSURL* readable) {
        copied = [fm copyItemAtURL:readable toURL:destination error:&copyError];
    }];
    if (scoped) [source stopAccessingSecurityScopedResource];
    if (!copied)
    {
        [fm removeItemAtURL:directory error:nullptr];
        if (error) *error = copyError;
        return nil;
    }
    if (createdDirectory) *createdDirectory = directory;
    return destination;
}

BOOL ProbeLegacyPickerCopy(void)
{
    NSFileManager* fm = NSFileManager.defaultManager;
    const char* temporary = std::getenv("TMPDIR");
    NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
    if (!temporary || !bundle.length) return NO;
    NSString* link = [[NSString stringWithUTF8String:temporary] stringByAppendingPathComponent:[bundle stringByAppendingString:@"-Inbox"]];
    BOOL existed = [fm attributesOfItemAtPath:link error:nullptr] != nil;
    NSString* problem = nil;
    BOOL inboxReady = PrepareLegacyPickerInbox(&problem);
    if (inboxReady && !existed) [fm removeItemAtPath:link error:nullptr];
    if (!inboxReady) return NO;
    NSURL* scratch = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                      URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError* error = nil;
    if (![fm createDirectoryAtURL:scratch withIntermediateDirectories:YES attributes:nil error:&error]) return NO;
    NSURL* source = [scratch URLByAppendingPathComponent:@"fixture.z64"];
    NSData* data = [@"picker fixture" dataUsingEncoding:NSUTF8StringEncoding];
    BOOL written = [data writeToURL:source options:NSDataWritingAtomic error:&error];
    NSURL* firstDirectory = nil;
    NSURL* secondDirectory = nil;
    NSURL* first = written ? CopyPickedROMToDocuments(source, &firstDirectory, &error) : nil;
    NSURL* second = written ? CopyPickedROMToDocuments(source, &secondDirectory, &error) : nil;
    BOOL ok = first && second && ![first isEqual:second] &&
        [[NSData dataWithContentsOfURL:first] isEqualToData:data] &&
        [[NSData dataWithContentsOfURL:second] isEqualToData:data] &&
        [[NSData dataWithContentsOfURL:source] isEqualToData:data];
    NSURL* missingDirectory = nil;
    ok = ok && !CopyPickedROMToDocuments([scratch URLByAppendingPathComponent:@"missing.z64"], &missingDirectory, &error) && !missingDirectory;
    if (firstDirectory) [fm removeItemAtURL:firstDirectory error:nullptr];
    if (secondDirectory) [fm removeItemAtURL:secondDirectory error:nullptr];
    [fm removeItemAtURL:scratch error:nullptr];
    return ok;
}
