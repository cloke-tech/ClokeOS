/* Ersatz: das macOS-SDK hat kein OpenGLES, CoreImage und QuartzCore nennen aber EAGLContext */
#import <Foundation/Foundation.h>
typedef NS_ENUM(NSUInteger, EAGLRenderingAPI) { kEAGLRenderingAPIOpenGLES1 = 1, kEAGLRenderingAPIOpenGLES2 = 2, kEAGLRenderingAPIOpenGLES3 = 3 };
@interface EAGLSharegroup : NSObject @end
@interface EAGLContext : NSObject @end
@protocol EAGLDrawable @property (copy) NSDictionary<NSString *, id> *drawableProperties; @end
