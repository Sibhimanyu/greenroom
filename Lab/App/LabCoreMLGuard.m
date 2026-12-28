//
//  LabCoreMLGuard.m
//
#import "LabCoreMLGuard.h"

static NSError *LabCoreMLError(NSException *exception) {
    return [NSError errorWithDomain:@"LabCoreML" code:1 userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: exception.name}];
}

@implementation LabCoreMLGuard

+ (MLModel *)loadModelAt:(NSURL *)url configuration:(MLModelConfiguration *)configuration error:(NSError **)error {
    @try {
        return [MLModel modelWithContentsOfURL:url configuration:configuration error:error];
    } @catch (NSException *exception) {
        if (error) *error = LabCoreMLError(exception);
        return nil;
    }
}

+ (id<MLFeatureProvider>)predict:(MLModel *)model input:(id<MLFeatureProvider>)input error:(NSError **)error {
    @try {
        return [model predictionFromFeatures:input error:error];
    } @catch (NSException *exception) {
        if (error) *error = LabCoreMLError(exception);
        return nil;
    }
}

@end
