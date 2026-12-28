//
//  LabCoreMLGuard.h
//
//  Core ML can raise an Objective-C exception instead of returning an error (seen from a GPU model on a Mac whose disk was
//  nearly full: "Failed to add operation to E5 stream"). Swift cannot catch those, so the app would quit, recording and all.
//  These two calls turn one into an NSError. They are Objective-C so that no Swift frame lies between the throw and the catch.
//
#import <CoreML/CoreML.h>

NS_ASSUME_NONNULL_BEGIN

/// Class methods, so Swift sees them as throwing calls.
@interface LabCoreMLGuard : NSObject

+ (nullable MLModel *)loadModelAt:(NSURL *)url configuration:(MLModelConfiguration *)configuration error:(NSError **)error
    NS_SWIFT_NAME(loadModel(at:configuration:));

+ (nullable id<MLFeatureProvider>)predict:(MLModel *)model input:(id<MLFeatureProvider>)input error:(NSError **)error
    NS_SWIFT_NAME(predict(_:input:));

@end

NS_ASSUME_NONNULL_END
