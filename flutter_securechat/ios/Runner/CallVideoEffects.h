#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface CallVideoEffects : NSObject
@property(nonatomic, weak) id plugin;
- (BOOL)blur:(NSString *)track enabled:(BOOL)enabled;
- (void)picture:(NSString *)track source:(UIView *)view completion:(void (^)(BOOL))completion;
- (void)clear;
@end
NS_ASSUME_NONNULL_END
