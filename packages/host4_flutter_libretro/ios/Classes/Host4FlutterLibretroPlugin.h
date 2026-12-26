#import <Flutter/Flutter.h>

@interface Host4FlutterLibretroPlugin : NSObject <FlutterPlugin>
- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result;
@end
