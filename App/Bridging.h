#import <QuartzCore/QuartzCore.h>

/// Private: a layer tree another process can host by its id.
@interface CAContext : NSObject
@property (readonly) unsigned int contextId;
@property (retain) CALayer *layer;
+ (id)remoteContextWithOptions:(id)options;
@end
