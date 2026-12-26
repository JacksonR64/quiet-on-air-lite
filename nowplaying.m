// Lists, pauses or resumes every player macOS knows about (all of Control Centre, not just the front one).
// macOS 15.4+ only answers Apple's own binaries, so /usr/bin/perl loads this (see nowPlaying in main.swift).
// QOA_CMD=status|pause|play. pause prints an id per player it paused; play resumes only the ids in QOA_IDS.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

@interface NSObject (MediaRemote)
- (id)initWithOrigin:(id)o client:(id)c player:(id)p;
- (id)initWithPlayerPath:(id)p;
- (id)bundleIdentifier;
- (void)requestIsPlayingOnQueue:(dispatch_queue_t)q completion:(void (^)(BOOL, NSError *))b;
- (void)requestNowPlayingInfoOnQueue:(dispatch_queue_t)q completion:(void (^)(NSDictionary *, NSError *))b;
- (void)sendCommand:(unsigned)c options:(id)o queue:(dispatch_queue_t)q completion:(void (^)(id))b;
+ (id)localOrigin;
@end

static BOOL waitLong(double secs, void (^start)(dispatch_block_t done)) {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    start(^{ dispatch_semaphore_signal(s); });
    return dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, secs * NSEC_PER_SEC)) == 0;
}
static BOOL waitFor(void (^start)(dispatch_block_t done)) { return waitLong(0.7, start); }

__attribute__((visibility("default"))) void qoa_run(void) { @autoreleasepool {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    void (*getClients)(dispatch_queue_t, void (^)(CFArrayRef)) = mr ? dlsym(mr, "MRMediaRemoteGetNowPlayingClients") : NULL;
    Class Path = NSClassFromString(@"MRPlayerPath"), Request = NSClassFromString(@"MRNowPlayingRequest");
    if (!getClients || !Path || !Request) { fprintf(stderr, "MediaRemote has changed\n"); exit(2); }

    dispatch_queue_t q = dispatch_queue_create("qoa", DISPATCH_QUEUE_SERIAL);
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSString *cmd = env[@"QOA_CMD"];
    NSArray *ids = [env[@"QOA_IDS"] ?: @"" componentsSeparatedByString:@"\n"];

    __block NSArray *clients = nil;
    if (!waitLong(2, ^(dispatch_block_t done) {  // slow to answer on a busy Mac
        getClients(q, ^(CFArrayRef a) { clients = [(__bridge NSArray *)a copy]; done(); });
    })) { fprintf(stderr, "no answer from MediaRemote\n"); exit(2); }

    for (id client in clients) {
        NSString *app = [client bundleIdentifier] ?: @"";
        id path = [[Path alloc] initWithOrigin:[NSClassFromString(@"MROrigin") localOrigin] client:client player:nil];
        id req = [[Request alloc] initWithPlayerPath:path];
        __block BOOL playing = NO, moving = NO; __block NSString *title = @"";
        if (!waitFor(^(dispatch_block_t done) {
            [req requestIsPlayingOnQueue:q completion:^(BOOL p, NSError *e) { playing = p && !e; done(); }];
        })) continue;
        waitFor(^(dispatch_block_t done) {
            [req requestNowPlayingInfoOnQueue:q completion:^(NSDictionary *i, NSError *e) {
                title = [i[@"kMRMediaRemoteNowPlayingInfoTitle"] description] ?: @"";
                moving = [i[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue] > 0; done(); }];
        });
        playing = playing && moving;  // idle web apps can claim "playing" for ever with no track; resuming those would start them
        title = [title stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        NSString *pid = [NSString stringWithFormat:@"%@|%@", app, title];

        if ([cmd isEqual:@"status"]) { printf("%s %s\n", playing ? "playing" : "paused", app.UTF8String); continue; }
        BOOL pause = [cmd isEqual:@"pause"] && playing && ![app hasPrefix:@"com.anthropic."];  // never Claude's voice
        BOOL play = [cmd isEqual:@"play"] && !playing && [ids containsObject:pid];
        if (!pause && !play) continue;
        if (waitFor(^(dispatch_block_t done) {
            [req sendCommand:(pause ? 1 : 0) options:nil queue:q completion:^(id r) { done(); }];
        })) printf("%s\n", pid.UTF8String);
    }
    fflush(stdout);
} }
