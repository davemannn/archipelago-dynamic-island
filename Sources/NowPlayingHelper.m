// Tells Archipelago what any app is playing, including videos in a browser.
// Since macOS 15.4 only Apple's own programs may read this, so Archipelago loads this small
// library into macOS's built-in perl. It waits for changes and never polls.
// Out: one line of JSON per change. In: toggle, next, previous, seek <seconds>.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*Register)(dispatch_queue_t);
typedef void (*GetInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetPlaying)(dispatch_queue_t, void (^)(Boolean));
typedef void (*GetClient)(dispatch_queue_t, void (^)(id));
typedef Boolean (*SendCommand)(int, CFDictionaryRef);
typedef void (*SetElapsed)(double);

static void *library;
static NSString *lastArt;
static int request;

static void send(NSDictionary *line) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:line options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void report(void) {
    GetInfo getInfo = dlsym(library, "MRMediaRemoteGetNowPlayingInfo");
    GetPlaying getPlaying = dlsym(library, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    GetClient getClient = dlsym(library, "MRMediaRemoteGetNowPlayingClient");
    if (!getInfo || !getPlaying || !getClient) exit(3);
    dispatch_queue_t queue = dispatch_get_main_queue();
    int mine = ++request;
    getClient(queue, ^(id client) {
        NSString *app = @"";
        for (NSString *name in @[@"parentApplicationBundleIdentifier", @"bundleIdentifier"]) {
            if (app.length == 0 && [client respondsToSelector:NSSelectorFromString(name)])
                app = [client valueForKey:name] ?: @"";
        }
        getPlaying(queue, ^(Boolean isPlaying) {
            getInfo(queue, ^(CFDictionaryRef raw) {
                if (mine != request) return;          // a newer change is already on its way
                NSDictionary *info = (__bridge NSDictionary *)raw;
                id (^value)(NSString *) = ^id(NSString *key) {
                    return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
                };
                NSString *title = value(@"Title") ?: @"";
                NSMutableDictionary *line = [@{
                    @"app": app, @"playing": @(isPlaying), @"title": title,
                    @"artist": value(@"Artist") ?: @"",
                    @"album": value(@"Album") ?: @"",
                    @"duration": value(@"Duration") ?: @0, @"elapsed": value(@"ElapsedTime") ?: @0,
                } mutableCopy];
                for (NSString *key in @[@"duration", @"elapsed"])
                    if (!isfinite([line[key] doubleValue])) line[key] = @0;    // live streams
                NSDate *stamp = value(@"Timestamp");
                if ([stamp isKindOfClass:NSDate.class]) line[@"time"] = @(stamp.timeIntervalSince1970);
                // Artwork is large, so send it only when it changes.
                if (title.length == 0) lastArt = nil;
                NSData *art = value(@"ArtworkData");
                NSString *key = [NSString stringWithFormat:@"%@|%@|%lu|%lu", title, line[@"artist"],
                                 (unsigned long)art.length, (unsigned long)art.hash];
                if (art.length > 0 && ![key isEqualToString:lastArt]) {
                    lastArt = key;
                    line[@"art"] = [art base64EncodedStringWithOptions:0];
                }
                send(line);
            });
        });
    });
}

static void obey(NSString *command) {
    SendCommand sendCommand = dlsym(library, "MRMediaRemoteSendCommand");
    SetElapsed setElapsed = dlsym(library, "MRMediaRemoteSetElapsedTime");
    if ([command isEqualToString:@"toggle"] && sendCommand) sendCommand(2, NULL);
    if ([command isEqualToString:@"next"] && sendCommand) sendCommand(4, NULL);
    if ([command isEqualToString:@"previous"] && sendCommand) sendCommand(5, NULL);
    if ([command hasPrefix:@"seek "] && setElapsed) setElapsed([command substringFromIndex:5].doubleValue);
}

__attribute__((visibility("default"))) void archipelago_run(void) {
    @autoreleasepool {
        library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        Register start = library ? dlsym(library, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        if (!start) exit(2);
        start(dispatch_get_main_queue());
        __block int waiting = 0;
        for (NSString *name in @[@"InfoDidChange", @"ApplicationDidChange", @"ApplicationIsPlayingDidChange"]) {
            [NSNotificationCenter.defaultCenter
                addObserverForName:[@"kMRMediaRemoteNowPlaying" stringByAppendingFormat:@"%@Notification", name]
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                    int mine = ++waiting;             // several often arrive together
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC),
                                   dispatch_get_main_queue(), ^{ if (mine == waiting) report(); });
                }];
        }
        [NSThread detachNewThreadWithBlock:^{
            char line[128];
            while (fgets(line, sizeof line, stdin)) {
                NSString *command = [@(line) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
                dispatch_async(dispatch_get_main_queue(), ^{ obey(command); });
            }
            exit(0);                                  // Archipelago has quit
        }];
        report();
        CFRunLoopRun();
    }
}
