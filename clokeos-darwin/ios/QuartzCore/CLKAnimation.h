/* Animationen, Bildtakt: gemeinsam für CLKLayer.m und CLKAnimation.m */
#import "CLKLayer.h"
@interface CLKTxGroup : NSObject { @public int pending; BOOL committed; void (^block)(void); CLKTxGroup *parent; }
- (void)add; - (void)done; - (void)check;
@end
extern double clk_pass_scale;
double clk_layer_time(CALayer *l, double t);
void clk_start_ticking(void);
BOOL clk_fire_links(double now);     /* true: aktive Links */
void clk_anim_start(CAAnimation *a, CALayer *l, double now, CLKTxGroup *g);
BOOL clk_anim_done(CAAnimation *a, double t);
void clk_anim_stopped(CAAnimation *a, BOOL finished);
void clk_anim_apply(CAAnimation *a, double t, id (^get)(NSString *), void (^set)(NSString *, id));
void clk_transition_blend(CATransition *tr, double t, const clk_clip *clip, clk_target *dst, clk_target *now, const clk_mat *m, CGRect b, double alpha);
id clk_mix(id a, id b, double f, BOOL add);
BOOL clk_is_color(id o); BOOL clk_is_path(id o);
id clk_mix_paths(id a, id b, double f);
@interface CALayer (CLKPrivate)
- (void)clkRemoveAnimation:(NSString *)key finished:(BOOL)f;
- (void)clkSetExtra:(id)v key:(NSString *)k redraw:(BOOL)redraw;
- (void)clkTouched;
- (void)clkPaintContent:(const CLKProps *)p extra:(NSDictionary *)ex radii:(const float *)r mat:(const clk_mat *)m clip:(const clk_clip *)clip target:(clk_target *)t alpha:(double)alpha;
@end
