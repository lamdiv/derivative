#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>
@interface Harness : NSObject <NSApplicationDelegate, SPUUserDriver, SPUUpdaterDelegate>
@property SPUUpdater *updater;
@end
@implementation Harness
- (NSString *)feedURLStringForUpdater:(SPUUpdater *)updater { return NSProcessInfo.processInfo.arguments[2]; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
 NSArray *args=NSProcessInfo.processInfo.arguments;
 NSBundle *host=[NSBundle bundleWithPath:args[1]];
 self.updater=[[SPUUpdater alloc] initWithHostBundle:host applicationBundle:NSBundle.mainBundle userDriver:self delegate:self];
 NSError *error=nil;
 if (![self.updater startUpdater:&error]) { NSLog(@"START ERROR %@",error); exit(2); }
 [self.updater checkForUpdates];
}
- (BOOL)updaterShouldRelaunchApplication:(SPUUpdater *)updater { return NO; }
- (BOOL)updaterShouldPromptForPermissionToCheckForUpdates:(SPUUpdater *)updater { return NO; }
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)r reply:(void (^)(SUUpdatePermissionResponse *))reply { exit(3); }
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))c {}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
 NSLog(@"FOUND %@",item.versionString);
 if (![item.versionString isEqualToString:NSProcessInfo.processInfo.arguments[3]]) exit(4);
 reply(SPUUserUpdateChoiceInstall);
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)d {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)e {}
- (void)showUpdateNotFoundWithError:(NSError *)e acknowledgement:(void (^)(void))a { NSLog(@"NO UPDATE %@",e); a(); exit(5); }
- (void)showUpdaterError:(NSError *)e acknowledgement:(void (^)(void))a { NSLog(@"UPDATE ERROR %@",e); a(); exit(6); }
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))c { NSLog(@"DOWNLOADING"); }
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)n {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)n {}
- (void)showDownloadDidStartExtractingUpdate { NSLog(@"EXTRACTING VERIFIED ARCHIVE"); }
- (void)showExtractionReceivedProgress:(double)p {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply { NSLog(@"INSTALLING"); reply(SPUUserUpdateChoiceInstall); }
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)t retryTerminatingApplication:(void (^)(void))retry {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)r acknowledgement:(void (^)(void))a { NSLog(@"INSTALLED"); a(); [NSApp terminate:nil]; }
- (void)dismissUpdateInstallation {}
- (void)showUpdateInFocus {}
@end
int main(int argc,char **argv) { @autoreleasepool {
 [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
 Harness *h=[Harness new]; NSApp.delegate=h; [NSApp run];
} return 0; }
