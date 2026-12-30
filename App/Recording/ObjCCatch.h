// AVFoundation raises Objective-C exceptions (a writer in the wrong state, settings an encoder lacks), which Swift
// cannot catch: they end the app, and the recording with it. Header only, so scripts that compile the recording
// files with swiftc need only `-import-objc-header`.
#import <Foundation/Foundation.h>

/// Runs `block`. Nil when it finished; the exception's words when it raised one.
static inline NSString * _Nullable GRCatch(void (NS_NOESCAPE ^ _Nonnull block)(void)) {
    @try { block(); } @catch (NSException *e) { return e.reason ?: e.name; }
    return nil;
}
