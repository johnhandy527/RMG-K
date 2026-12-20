#import <Foundation/Foundation.h>

// The host-identity workaround uses a private iOS class and can be unavailable
// on future iOS versions. The original picker behavior remains the default.
BOOL SetPickerHostFixEnabled(BOOL enabled, NSString** error);
BOOL PrepareLegacyPickerInbox(NSString** error);
NSURL* CopyPickedROMToDocuments(NSURL* source, NSURL** createdDirectory, NSError** error);
BOOL ProbeLegacyPickerCopy(void);
