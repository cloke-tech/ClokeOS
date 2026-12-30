/* swmetal.m – Metal ohne GPU: Gerät, Puffer, Texturen, Befehle und ein Rasterer auf der CPU, dazu MTKView.
 *
 * Shader liegen in Programmen als AIR (LLVM-Bitcode) in default.metallib. Einen Übersetzer dafür gibt es hier nicht; statt dessen steht
 * jede unterstützte Funktion unten in shaders[] als C-Fassung, gefunden über ihren Namen. Fehlt eine, liefert newFunctionWithName: nil und
 * das Programm nimmt seinen Ersatzweg. MTLCreateSystemDefaultDevice meldet deshalb weiter „keine GPU“ (stubgen/overrides/Metal.c); nur
 * CGDirectDisplayCopyCurrentMetalDevice gibt dieses Gerät heraus (cgsprivate.c, über ClkMTLDevice). Erster Nutzer: der Abspielstrich in Logic Pro.
 *
 * Unterstützt: Dreiecke, Dreiecksstreifen, Linien (1 Pixel), Instanzen, Mischen (alle Faktoren, Addition), Löschen, Scherenrechteck.
 * Nicht: Tiefe, Kantenglättung, Compute, Mipmaps. Gezeichnet wird sofort beim Aufzeichnen; commit ruft nur noch die Rückrufe.
 * Die Klassen MTL…Descriptor und MTKView exportiert AppKit; die Stub-Frameworks Metal und MetalKit reichen sie weiter. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach_time.h>
#import <os/lock.h>

typedef struct { double x, y, width, height, znear, zfar; } Viewport;
typedef struct { NSUInteger x, y, width, height; } Scissor;
typedef struct { NSUInteger ox, oy, oz, w, h, d; } Region;
typedef struct { double r, g, b, a; } ClearColor;
typedef struct { int x0, y0, x1, y1; } Box;   // x1/y1 ausschließlich
static Box boxUnion(Box a, Box b) { if (a.x1 <= a.x0 || a.y1 <= a.y0) return b; if (b.x1 <= b.x0 || b.y1 <= b.y0) return a; return (Box) {MIN(a.x0, b.x0), MIN(a.y0, b.y0), MAX(a.x1, b.x1), MAX(a.y1, b.y1)}; }
static BOOL boxEmpty(Box a) { return a.x1 <= a.x0 || a.y1 <= a.y0; }

// ---- Beschreibungen: Eigenschaften in einem Wörterbuch, alle Setter/Getter aus der Laufzeit
#define PROP(T, n, N) - (T) n { return _##n; } - (void) set##N: (T) v { _##n = v; }
#define PROPO(T, n, N) - (T) n { return _##n; } - (void) set##N: (T) v { if (v != (id) _##n) { [_##n release]; _##n = [v retain]; } }

@interface ClkMTLColorAttachment : NSObject { @public NSUInteger _pixelFormat, _sourceRGBBlendFactor, _destinationRGBBlendFactor, _sourceAlphaBlendFactor, _destinationAlphaBlendFactor, _rgbBlendOperation, _alphaBlendOperation, _writeMask, _loadAction, _storeAction, _level, _slice; BOOL _blendingEnabled; ClearColor _clearColor; id _texture, _resolveTexture; } @end
@implementation ClkMTLColorAttachment
- (id) init { if ((self = [super init])) { _sourceRGBBlendFactor = _sourceAlphaBlendFactor = 1; _writeMask = 15; _storeAction = 1; _clearColor.a = 1; } return self; }
PROP(NSUInteger, pixelFormat, PixelFormat) PROP(NSUInteger, sourceRGBBlendFactor, SourceRGBBlendFactor) PROP(NSUInteger, destinationRGBBlendFactor, DestinationRGBBlendFactor)
PROP(NSUInteger, sourceAlphaBlendFactor, SourceAlphaBlendFactor) PROP(NSUInteger, destinationAlphaBlendFactor, DestinationAlphaBlendFactor) PROP(NSUInteger, rgbBlendOperation, RgbBlendOperation) PROP(NSUInteger, alphaBlendOperation, AlphaBlendOperation)
PROP(NSUInteger, writeMask, WriteMask) PROP(NSUInteger, loadAction, LoadAction) PROP(NSUInteger, storeAction, StoreAction) PROP(NSUInteger, level, Level) PROP(NSUInteger, slice, Slice) PROP(ClearColor, clearColor, ClearColor)
- (BOOL) isBlendingEnabled { return _blendingEnabled; } - (void) setBlendingEnabled: (BOOL) f { _blendingEnabled = f; }
PROPO(id, texture, Texture) PROPO(id, resolveTexture, ResolveTexture)
- (void) dealloc { [_texture release]; [_resolveTexture release]; [super dealloc]; }
@end
@interface ClkMTLAttachments : NSObject { NSMutableDictionary *_d; } @end
@implementation ClkMTLAttachments
- (id) init { if ((self = [super init])) _d = [NSMutableDictionary new]; return self; }
- (id) objectAtIndexedSubscript: (NSUInteger) i { NSNumber *k = [NSNumber numberWithUnsignedInteger: i]; id a = [_d objectForKey: k]; if (!a) { a = [[ClkMTLColorAttachment new] autorelease]; [_d setObject: a forKey: k]; } return a; }
- (void) setObject: (id) o atIndexedSubscript: (NSUInteger) i { NSNumber *k = [NSNumber numberWithUnsignedInteger: i]; if (o) [_d setObject: o forKey: k]; else [_d removeObjectForKey: k]; }
- (void) dealloc { [_d release]; [super dealloc]; }
@end

@interface MTLRenderPassDescriptor : NSObject { ClkMTLAttachments *_c; ClkMTLColorAttachment *_depth, *_stencil; } @end
@implementation MTLRenderPassDescriptor
+ (id) renderPassDescriptor { return [[self new] autorelease]; }
- (id) init { if ((self = [super init])) _c = [ClkMTLAttachments new]; return self; }
- (id) colorAttachments { return _c; }
- (id) depthAttachment { if (!_depth) _depth = [ClkMTLColorAttachment new]; return _depth; } - (id) stencilAttachment { if (!_stencil) _stencil = [ClkMTLColorAttachment new]; return _stencil; }
- (void) dealloc { [_c release]; [_depth release]; [_stencil release]; [super dealloc]; }
@end
@interface MTLRenderPassDepthAttachmentDescriptor : ClkMTLColorAttachment @end
@implementation MTLRenderPassDepthAttachmentDescriptor @end
@interface MTLRenderPipelineDescriptor : NSObject { @public ClkMTLAttachments *_c; id _vertexFunction, _fragmentFunction, _label, _vertexDescriptor; NSUInteger _depthAttachmentPixelFormat, _stencilAttachmentPixelFormat, _sampleCount, _rasterSampleCount, _inputPrimitiveTopology; } @end
@implementation MTLRenderPipelineDescriptor
- (id) init { if ((self = [super init])) { _c = [ClkMTLAttachments new]; _sampleCount = _rasterSampleCount = 1; } return self; }
- (id) colorAttachments { return _c; }
PROPO(id, vertexFunction, VertexFunction) PROPO(id, fragmentFunction, FragmentFunction) PROPO(id, label, Label) PROPO(id, vertexDescriptor, VertexDescriptor)
PROP(NSUInteger, depthAttachmentPixelFormat, DepthAttachmentPixelFormat) PROP(NSUInteger, stencilAttachmentPixelFormat, StencilAttachmentPixelFormat) PROP(NSUInteger, sampleCount, SampleCount) PROP(NSUInteger, rasterSampleCount, RasterSampleCount) PROP(NSUInteger, inputPrimitiveTopology, InputPrimitiveTopology)
- (void) dealloc { [_c release]; [_vertexFunction release]; [_fragmentFunction release]; [_label release]; [_vertexDescriptor release]; [super dealloc]; }
@end
@interface MTLTextureDescriptor : NSObject { @public NSUInteger _width, _height, _depth, _pixelFormat, _textureType, _usage, _storageMode, _resourceOptions, _mipmapLevelCount, _sampleCount, _arrayLength, _cpuCacheMode; } @end
@implementation MTLTextureDescriptor
+ (id) texture2DDescriptorWithPixelFormat: (NSUInteger) f width: (NSUInteger) w height: (NSUInteger) h mipmapped: (BOOL) m { MTLTextureDescriptor *d = [[self new] autorelease]; d->_pixelFormat = f; d->_width = w; d->_height = h; return d; }
- (id) init { if ((self = [super init])) { _width = _height = _depth = _mipmapLevelCount = _sampleCount = _arrayLength = 1; _textureType = 2; _pixelFormat = 70; _usage = 1; } return self; }
PROP(NSUInteger, width, Width) PROP(NSUInteger, height, Height) PROP(NSUInteger, depth, Depth) PROP(NSUInteger, pixelFormat, PixelFormat) PROP(NSUInteger, textureType, TextureType) PROP(NSUInteger, usage, Usage) PROP(NSUInteger, storageMode, StorageMode)
PROP(NSUInteger, resourceOptions, ResourceOptions) PROP(NSUInteger, mipmapLevelCount, MipmapLevelCount) PROP(NSUInteger, sampleCount, SampleCount) PROP(NSUInteger, arrayLength, ArrayLength) PROP(NSUInteger, cpuCacheMode, CpuCacheMode)
@end
@interface MTLSamplerDescriptor : NSObject { @public NSUInteger _minFilter, _magFilter, _mipFilter, _sAddressMode, _tAddressMode, _rAddressMode, _maxAnisotropy; BOOL _normalizedCoordinates; id _label; } @end
@implementation MTLSamplerDescriptor
- (id) init { if ((self = [super init])) { _normalizedCoordinates = YES; _maxAnisotropy = 1; } return self; }
PROP(NSUInteger, minFilter, MinFilter) PROP(NSUInteger, magFilter, MagFilter) PROP(NSUInteger, mipFilter, MipFilter) PROP(NSUInteger, sAddressMode, SAddressMode) PROP(NSUInteger, tAddressMode, TAddressMode) PROP(NSUInteger, rAddressMode, RAddressMode)
PROP(NSUInteger, maxAnisotropy, MaxAnisotropy) PROP(BOOL, normalizedCoordinates, NormalizedCoordinates) PROPO(id, label, Label)
- (void) dealloc { [_label release]; [super dealloc]; }
@end
@interface MTLDepthStencilDescriptor : NSObject { NSUInteger _depthCompareFunction; BOOL _w; id _label; } @end
@implementation MTLDepthStencilDescriptor
PROP(NSUInteger, depthCompareFunction, DepthCompareFunction) - (BOOL) isDepthWriteEnabled { return _w; } - (void) setDepthWriteEnabled: (BOOL) f { _w = f; } PROPO(id, label, Label)
- (void) dealloc { [_label release]; [super dealloc]; }
@end
@interface MTLFunctionConstantValues : NSObject @end
@implementation MTLFunctionConstantValues
- (void) setConstantValue: (const void *) v type: (NSUInteger) t atIndex: (NSUInteger) i {} - (void) setConstantValue: (const void *) v type: (NSUInteger) t withName: (NSString *) n {} - (void) reset {}
@end

// ---- Puffer und Texturen
@interface ClkMTLBuffer : NSObject { @public void *_p; NSUInteger _length; id _label; } @end
@implementation ClkMTLBuffer
- (void *) contents { return _p; } - (NSUInteger) length { return _length; } - (void) didModifyRange: (NSRange) r {} PROPO(id, label, Label)
- (NSUInteger) storageMode { return 0; } - (NSUInteger) allocatedSize { return _length; }
- (void) dealloc { free(_p); [_label release]; [super dealloc]; }
@end
static int bytesPer(NSUInteger f) { switch (f) { case 1: case 10: return 1; case 30: return 2; case 115: return 8; case 125: return 16; case 55: return 4; default: return 4; } }
@interface ClkMTLTexture : NSObject { @public uint8_t *_p; NSUInteger _width, _height, _pixelFormat, _row; id _label; Box _painted; ClearColor _cleared; BOOL _isCleared; } @end   // _painted: was seit dem letzten Löschen bemalt wurde
@implementation ClkMTLTexture
- (id) initWidth: (NSUInteger) w height: (NSUInteger) h format: (NSUInteger) f { if ((self = [super init])) { _width = MAX(w, 1); _height = MAX(h, 1); _pixelFormat = f; _row = _width * bytesPer(f); _p = calloc(_height, _row); _isCleared = YES; if (!_p) { [self release]; return nil; } } return self; }
- (NSUInteger) width { return _width; } - (NSUInteger) height { return _height; } - (NSUInteger) depth { return 1; } - (NSUInteger) pixelFormat { return _pixelFormat; } - (NSUInteger) textureType { return 2; } - (NSUInteger) mipmapLevelCount { return 1; } - (NSUInteger) arrayLength { return 1; } - (NSUInteger) sampleCount { return 1; } - (NSUInteger) usage { return 7; }
PROPO(id, label, Label)
- (void) replaceRegion: (Region) r mipmapLevel: (NSUInteger) l withBytes: (const void *) b bytesPerRow: (NSUInteger) n {
    if (l || r.ox >= _width || r.oy >= _height) return; NSUInteger k = bytesPer(_pixelFormat), w = MIN(r.w, _width - r.ox), h = MIN(r.h, _height - r.oy); for (NSUInteger y = 0; y < h; y++) memcpy(_p + (r.oy + y) * _row + r.ox * k, (const uint8_t *) b + y * n, w * k); _isCleared = NO;
}
- (void) replaceRegion: (Region) r mipmapLevel: (NSUInteger) l slice: (NSUInteger) s withBytes: (const void *) b bytesPerRow: (NSUInteger) n bytesPerImage: (NSUInteger) i { [self replaceRegion: r mipmapLevel: l withBytes: b bytesPerRow: n]; }
- (void) getBytes: (void *) b bytesPerRow: (NSUInteger) n fromRegion: (Region) r mipmapLevel: (NSUInteger) l { if (l || r.ox >= _width || r.oy >= _height) return; NSUInteger k = bytesPer(_pixelFormat), w = MIN(r.w, _width - r.ox), h = MIN(r.h, _height - r.oy); for (NSUInteger y = 0; y < h; y++) memcpy((uint8_t *) b + y * n, _p + (r.oy + y) * _row + r.ox * k, w * k); }
- (void) dealloc { free(_p); [_label release]; [super dealloc]; }
@end
static inline void load(const ClkMTLTexture *t, int x, int y, float c[4]) {
    const uint8_t *p = t->_p + y * t->_row + x * bytesPer(t->_pixelFormat);
    switch (t->_pixelFormat) {
        case 1: c[0] = c[1] = c[2] = 0; c[3] = p[0] / 255.f; break;
        case 10: c[0] = p[0] / 255.f; c[1] = c[2] = 0; c[3] = 1; break;
        case 80: case 81: c[2] = p[0] / 255.f; c[1] = p[1] / 255.f; c[0] = p[2] / 255.f; c[3] = p[3] / 255.f; break;
        case 125: memcpy(c, p, 16); break;
        case 115: for (int i = 0; i < 4; i++) c[i] = ((const __fp16 *) p)[i]; break;
        default: for (int i = 0; i < 4; i++) c[i] = p[i] / 255.f;
    }
}
static inline uint8_t u8(float v) { return v <= 0 ? 0 : v >= 1 ? 255 : (uint8_t) (v * 255.f + .5f); }
static inline void store(ClkMTLTexture *t, int x, int y, const float c[4]) {
    uint8_t *p = t->_p + y * t->_row + x * bytesPer(t->_pixelFormat);
    switch (t->_pixelFormat) {
        case 1: p[0] = u8(c[3]); break; case 10: p[0] = u8(c[0]); break;
        case 80: case 81: p[0] = u8(c[2]); p[1] = u8(c[1]); p[2] = u8(c[0]); p[3] = u8(c[3]); break;
        case 125: memcpy(p, c, 16); break;
        case 115: for (int i = 0; i < 4; i++) ((__fp16 *) p)[i] = c[i]; break;
        default: for (int i = 0; i < 4; i++) p[i] = u8(c[i]);
    }
}
static void clear(ClkMTLTexture *t, ClearColor k) {   // nur, was seit dem letzten Löschen mit derselben Farbe bemalt wurde
    Box b = t->_painted; if (!t->_isCleared || memcmp(&k, &t->_cleared, sizeof k)) b = (Box) {0, 0, (int) t->_width, (int) t->_height};
    float c[4] = {k.r, k.g, k.b, k.a}; int n = bytesPer(t->_pixelFormat); BOOL zero = !c[0] && !c[1] && !c[2] && !c[3];
    for (int y = b.y0; y < b.y1; y++) { if (zero) memset(t->_p + y * t->_row + b.x0 * n, 0, (b.x1 - b.x0) * n); else for (int x = b.x0; x < b.x1; x++) store(t, x, y, c); }
    t->_isCleared = YES; t->_cleared = k; t->_painted = (Box) {0, 0, 0, 0};
}
static void sample(const ClkMTLTexture *t, float u, float v, float c[4]) {   // linear, am Rand festgehalten
    if (!t) { memset(c, 0, 16); return; }
    float x = u * t->_width - .5f, y = v * t->_height - .5f; int x0 = (int) floorf(x), y0 = (int) floorf(y); float fx = x - x0, fy = y - y0; float a[4], b[4];
    int W = (int) t->_width - 1, H = (int) t->_height - 1;
#define CL(v, m) ((v) < 0 ? 0 : (v) > (m) ? (m) : (v))
    if (fx < 1e-3f && fy < 1e-3f) { load(t, CL(x0, W), CL(y0, H), c); return; }
    load(t, CL(x0, W), CL(y0, H), a); load(t, CL(x0 + 1, W), CL(y0, H), b); float o[4]; for (int i = 0; i < 4; i++) o[i] = a[i] + (b[i] - a[i]) * fx;
    load(t, CL(x0, W), CL(y0 + 1, H), a); load(t, CL(x0 + 1, W), CL(y0 + 1, H), b); for (int i = 0; i < 4; i++) c[i] = o[i] + (a[i] + (b[i] - a[i]) * fx - o[i]) * fy;
}

// ---- Shader
enum { SLOTS = 31, VARS = 8 };
typedef struct { const uint8_t *vb[SLOTS], *fb[SLOTS]; ClkMTLTexture *vt[SLOTS], *ft[SLOTS]; } Bind;
typedef void (*VertexFn)(const Bind *b, unsigned vid, unsigned iid, float pos[4], float *var);
typedef void (*FragmentFn)(const Bind *b, const float *var, float out[4]);
static void plaVtx(const Bind *b, unsigned i, unsigned n, float p[4], float *v) {   // {Pixel, Texturort}; Puffer 1: {Größe der Fläche, Lage}
    const float *q = (const float *) b->vb[0] + 4 * i, *u = (const float *) b->vb[1]; float w = u[0] * .5f, h = u[1] * .5f;
    p[0] = (q[0] + u[2] - w) / w; p[1] = (q[1] + u[3] - h + u[1]) / h; p[2] = 0; p[3] = 1; v[0] = q[2]; v[1] = q[3];
}
static void plaFrag(const Bind *b, const float *v, float o[4]) { float a = *(const float *) b->fb[1]; sample(b->ft[0], v[0], v[1], o); for (int i = 0; i < 4; i++) o[i] *= a; }
static void plaBlur(const Bind *b, const float *v, float o[4]) { const float *u = (const float *) b->fb[1]; o[0] = o[1] = o[2] = u[2] * v[0]; o[3] = u[1] * v[0]; }
static const struct Shader { const char *name; VertexFn vs; FragmentFn fs; int vars; } shaders[] = {
    {"PlaVtxShader", plaVtx, NULL, 2}, {"PlaFragShader", NULL, plaFrag, 2}, {"PlaFragBlurShader", NULL, plaBlur, 2},
};
@interface ClkMTLFunction : NSObject { @public const struct Shader *_s; id _label; } @end
@implementation ClkMTLFunction
- (NSString *) name { return [NSString stringWithUTF8String: _s->name]; } - (NSUInteger) functionType { return _s->vs ? 1 : 2; } PROPO(id, label, Label) - (void) dealloc { [_label release]; [super dealloc]; }
@end
@interface ClkMTLLibrary : NSObject { id _label; } @end
@implementation ClkMTLLibrary
PROPO(id, label, Label) - (void) dealloc { [_label release]; [super dealloc]; }
- (NSArray *) functionNames { NSMutableArray *a = [NSMutableArray array]; for (unsigned i = 0; i < sizeof shaders / sizeof *shaders; i++) [a addObject: [NSString stringWithUTF8String: shaders[i].name]]; return a; }
- (id) newFunctionWithName: (NSString *) n {
    for (unsigned i = 0; i < sizeof shaders / sizeof *shaders; i++) if ([n isEqualToString: [NSString stringWithUTF8String: shaders[i].name]]) { ClkMTLFunction *f = [ClkMTLFunction new]; f->_s = &shaders[i]; return f; }
    fprintf(stderr, "[clokeos-metal] Shader fehlt: %s\n", [n UTF8String]); return nil;
}
- (id) newFunctionWithName: (NSString *) n constantValues: (id) v error: (NSError **) e { id f = [self newFunctionWithName: n]; if (!f && e) *e = [NSError errorWithDomain: @"MTLLibraryErrorDomain" code: 5 userInfo: nil]; return f; }
@end
@interface ClkMTLPipeline : NSObject { @public VertexFn _vs; FragmentFn _fs; int _vars; BOOL _blend; NSUInteger _f[4]; id _label; } @end
@implementation ClkMTLPipeline
- (id) label { return _label; } - (void) dealloc { [_label release]; [super dealloc]; }
@end

// ---- Rasterer
typedef struct { float x, y, iw, v[VARS]; } Vtx;
static float factor(NSUInteger f, int ch, const float s[4], const float d[4]) {
    switch (f) { case 0: return 0; case 1: return 1; case 2: return s[ch]; case 3: return 1 - s[ch]; case 4: return s[3]; case 5: return 1 - s[3]; case 6: return d[ch]; case 7: return 1 - d[ch]; case 8: return d[3]; case 9: return 1 - d[3]; case 10: return ch == 3 ? 1 : MIN(s[3], 1 - d[3]); default: return 1; }
}
static void pixel(ClkMTLTexture *t, const ClkMTLPipeline *p, const Bind *b, int x, int y, const float *var) {
    float c[4], d[4]; p->_fs(b, var, c);
    if (p->_blend) { load(t, x, y, d); float o[4]; for (int i = 0; i < 4; i++) o[i] = c[i] * factor(p->_f[i == 3 ? 2 : 0], i, c, d) + d[i] * factor(p->_f[i == 3 ? 3 : 1], i, c, d); store(t, x, y, o); } else store(t, x, y, c);
}
static void triangle(ClkMTLTexture *t, const ClkMTLPipeline *p, const Bind *b, Box clip, const Vtx *a, const Vtx *q, const Vtx *r, Box *dirty) {
    double area = (double) (q->x - a->x) * (r->y - a->y) - (double) (q->y - a->y) * (r->x - a->x); if (!area || isnan(area)) return; if (area < 0) { const Vtx *h = q; q = r; r = h; area = -area; }
    Box k = {MAX(clip.x0, (int) floorf(MIN(a->x, MIN(q->x, r->x)))), MAX(clip.y0, (int) floorf(MIN(a->y, MIN(q->y, r->y)))), MIN(clip.x1, (int) ceilf(MAX(a->x, MAX(q->x, r->x)))), MIN(clip.y1, (int) ceilf(MAX(a->y, MAX(q->y, r->y))))};
    if (boxEmpty(k)) return; *dirty = boxUnion(*dirty, k); const Vtx *e[3][2] = {{q, r}, {r, a}, {a, q}}; BOOL top[3];
    for (int i = 0; i < 3; i++) { float dx = e[i][1]->x - e[i][0]->x, dy = e[i][1]->y - e[i][0]->y; top[i] = dy < 0 || (dy == 0 && dx > 0); }   // gemeinsame Kanten nur einmal füllen
    for (int y = k.y0; y < k.y1; y++) for (int x = k.x0; x < k.x1; x++) {
        double w[3]; int in = 1; for (int i = 0; i < 3 && in; i++) { w[i] = (double) (e[i][1]->x - e[i][0]->x) * (y + .5 - e[i][0]->y) - (double) (e[i][1]->y - e[i][0]->y) * (x + .5 - e[i][0]->x); in = w[i] > 0 || (w[i] == 0 && top[i]); } if (!in) continue;
        float wa = w[0] / area, wb = w[1] / area, wc = w[2] / area, iw = wa * a->iw + wb * q->iw + wc * r->iw, var[VARS]; for (int i = 0; i < p->_vars; i++) var[i] = (wa * a->v[i] * a->iw + wb * q->v[i] * q->iw + wc * r->v[i] * r->iw) / iw;
        pixel(t, p, b, x, y, var);
    }
}
static void line(ClkMTLTexture *t, const ClkMTLPipeline *p, const Bind *b, Box clip, const Vtx *a, const Vtx *q, Box *dirty) {
    float dx = q->x - a->x, dy = q->y - a->y; int n = (int) ceilf(MAX(fabsf(dx), fabsf(dy))); if (n < 1) n = 1; if (n > 100000) return;
    for (int i = 0; i < n; i++) { float s = (i + .5f) / n, var[VARS]; int x = (int) floorf(a->x + dx * s), y = (int) floorf(a->y + dy * s); if (x < clip.x0 || y < clip.y0 || x >= clip.x1 || y >= clip.y1) continue; for (int j = 0; j < p->_vars; j++) var[j] = a->v[j] + (q->v[j] - a->v[j]) * s; pixel(t, p, b, x, y, var); *dirty = boxUnion(*dirty, (Box) {x, y, x + 1, y + 1}); }
}

// ---- Befehle
@interface ClkMTLEncoder : NSObject { @public ClkMTLTexture *_t; ClkMTLPipeline *_pipe; Bind _b; Viewport _vp; Box _clip; id _label; NSMutableArray *_keep; NSMutableDictionary *_bytes; } @end
@implementation ClkMTLEncoder
- (id) initPass: (MTLRenderPassDescriptor *) d {
    if ((self = [super init])) { ClkMTLColorAttachment *a = [[d colorAttachments] objectAtIndexedSubscript: 0]; _t = [a->_texture retain]; _keep = [NSMutableArray new]; _bytes = [NSMutableDictionary new]; if (_t) { if (a->_loadAction == 2) clear(_t, a->_clearColor); _vp = (Viewport) {0, 0, _t->_width, _t->_height, 0, 1}; _clip = (Box) {0, 0, (int) _t->_width, (int) _t->_height}; } } return self;
}
PROPO(id, label, Label)
- (void) setViewport: (Viewport) v { _vp = v; }
- (void) setScissorRect: (Scissor) s { if (_t) _clip = (Box) {(int) MIN(s.x, _t->_width), (int) MIN(s.y, _t->_height), (int) MIN(s.x + s.width, _t->_width), (int) MIN(s.y + s.height, _t->_height)}; }
- (void) setRenderPipelineState: (id) p { [_pipe release]; _pipe = [p retain]; }
- (void) setDepthStencilState: (id) s {} - (void) setCullMode: (NSUInteger) m {} - (void) setFrontFacingWinding: (NSUInteger) m {} - (void) setTriangleFillMode: (NSUInteger) m {} - (void) setBlendColorRed: (float) r green: (float) g blue: (float) b alpha: (float) a {}
- (const uint8_t *) keep: (const void *) p length: (NSUInteger) n slot: (NSUInteger) i { NSData *d = [NSData dataWithBytes: p length: n]; [_bytes setObject: d forKey: [NSNumber numberWithUnsignedInteger: i]]; return [d bytes]; }
- (void) setVertexBytes: (const void *) p length: (NSUInteger) n atIndex: (NSUInteger) i { if (i < SLOTS) _b.vb[i] = [self keep: p length: n slot: i]; }
- (void) setFragmentBytes: (const void *) p length: (NSUInteger) n atIndex: (NSUInteger) i { if (i < SLOTS) _b.fb[i] = [self keep: p length: n slot: i + 100]; }
- (void) setVertexBuffer: (ClkMTLBuffer *) b offset: (NSUInteger) o atIndex: (NSUInteger) i { if (b) [_keep addObject: b]; if (i < SLOTS) _b.vb[i] = b ? (uint8_t *) b->_p + o : NULL; }
- (void) setFragmentBuffer: (ClkMTLBuffer *) b offset: (NSUInteger) o atIndex: (NSUInteger) i { if (b) [_keep addObject: b]; if (i < SLOTS) _b.fb[i] = b ? (uint8_t *) b->_p + o : NULL; }
- (void) setVertexTexture: (id) t atIndex: (NSUInteger) i { if (t) [_keep addObject: t]; if (i < SLOTS) _b.vt[i] = t; } - (void) setFragmentTexture: (id) t atIndex: (NSUInteger) i { if (t) [_keep addObject: t]; if (i < SLOTS) _b.ft[i] = t; }
- (void) setFragmentSamplerState: (id) s atIndex: (NSUInteger) i {} - (void) setVertexSamplerState: (id) s atIndex: (NSUInteger) i {}
- (void) draw: (NSUInteger) type count: (NSUInteger) n instances: (NSUInteger) in at: (unsigned (^)(NSUInteger)) at {
    if (!_t || !_pipe || !_pipe->_vs || !_pipe->_fs || n > 10000000) return; Box dirty = {0, 0, 0, 0}; Vtx *v = malloc(n * sizeof *v); if (!v) return;
    for (NSUInteger k = 0; k < in; k++) {
        for (NSUInteger i = 0; i < n; i++) { float p[4] = {0, 0, 0, 1}; memset(&v[i], 0, sizeof *v); _pipe->_vs(&_b, at(i), (unsigned) k, p, v[i].v); float w = p[3] ? p[3] : 1; v[i].iw = 1 / w; v[i].x = _vp.x + (p[0] / w + 1) * .5 * _vp.width; v[i].y = _vp.y + (1 - p[1] / w) * .5 * _vp.height; }
        if (type == 3) for (NSUInteger i = 0; i + 2 < n; i += 3) triangle(_t, _pipe, &_b, _clip, &v[i], &v[i + 1], &v[i + 2], &dirty);
        else if (type == 4) for (NSUInteger i = 0; i + 2 < n; i++) triangle(_t, _pipe, &_b, _clip, &v[i], &v[i + 1], &v[i + 2], &dirty);
        else if (type == 1 || type == 2) for (NSUInteger i = 0; i + 1 < n; i += type == 1 ? 2 : 1) line(_t, _pipe, &_b, _clip, &v[i], &v[i + 1], &dirty);
    }
    free(v); _t->_painted = boxUnion(_t->_painted, dirty);
}
- (void) drawPrimitives: (NSUInteger) t vertexStart: (NSUInteger) s vertexCount: (NSUInteger) n instanceCount: (NSUInteger) k { [self draw: t count: n instances: k at: ^unsigned(NSUInteger i) { return (unsigned) (s + i); }]; }
- (void) drawPrimitives: (NSUInteger) t vertexStart: (NSUInteger) s vertexCount: (NSUInteger) n { [self drawPrimitives: t vertexStart: s vertexCount: n instanceCount: 1]; }
- (void) drawIndexedPrimitives: (NSUInteger) t indexCount: (NSUInteger) n indexType: (NSUInteger) it indexBuffer: (ClkMTLBuffer *) b indexBufferOffset: (NSUInteger) o instanceCount: (NSUInteger) k { const uint8_t *p = (uint8_t *) b->_p + o; [self draw: t count: n instances: k at: ^unsigned(NSUInteger i) { return it ? ((const uint32_t *) p)[i] : ((const uint16_t *) p)[i]; }]; }
- (void) drawIndexedPrimitives: (NSUInteger) t indexCount: (NSUInteger) n indexType: (NSUInteger) it indexBuffer: (id) b indexBufferOffset: (NSUInteger) o { [self drawIndexedPrimitives: t indexCount: n indexType: it indexBuffer: b indexBufferOffset: o instanceCount: 1]; }
- (void) pushDebugGroup: (id) s {} - (void) popDebugGroup {} - (void) insertDebugSignpost: (id) s {} - (void) endEncoding {}
- (void) dealloc { [_t release]; [_pipe release]; [_label release]; [_keep release]; [_bytes release]; [super dealloc]; }
@end
@interface ClkMTLCommandBuffer : NSObject { @public id _queue, _label; NSMutableArray *_present, *_sched, *_done; NSUInteger _status; } @end
@implementation ClkMTLCommandBuffer
- (id) init { if ((self = [super init])) { _present = [NSMutableArray new]; _sched = [NSMutableArray new]; _done = [NSMutableArray new]; } return self; }
PROPO(id, label, Label) - (id) commandQueue { return _queue; } - (NSUInteger) status { return _status; } - (id) error { return nil; }
- (id) renderCommandEncoderWithDescriptor: (id) d { return d ? [[[ClkMTLEncoder alloc] initPass: d] autorelease] : nil; }
- (void) presentDrawable: (id) d { if (d) [_present addObject: d]; } - (void) presentDrawable: (id) d atTime: (double) t { [self presentDrawable: d]; } - (void) presentDrawable: (id) d afterMinimumDuration: (double) t { [self presentDrawable: d]; }
- (void) addScheduledHandler: (void (^)(id)) h { [_sched addObject: [[h copy] autorelease]]; } - (void) addCompletedHandler: (void (^)(id)) h { [_done addObject: [[h copy] autorelease]]; }
- (void) enqueue {} - (void) waitUntilScheduled {} - (void) waitUntilCompleted {}
- (void) commit { if (_status) return; _status = 4; for (void (^h)(id) in _sched) h(self); for (id d in _present) [d performSelector: @selector(present)]; for (void (^h)(id) in _done) h(self); [_present removeAllObjects]; [_sched removeAllObjects]; [_done removeAllObjects]; }
- (void) dealloc { [_label release]; [_present release]; [_sched release]; [_done release]; [super dealloc]; }
@end
@interface ClkMTLQueue : NSObject { @public id _device, _label; } @end
@implementation ClkMTLQueue
PROPO(id, label, Label) - (id) device { return _device; } - (id) commandBuffer { ClkMTLCommandBuffer *b = [[ClkMTLCommandBuffer new] autorelease]; b->_queue = self; return b; } - (id) commandBufferWithUnretainedReferences { return [self commandBuffer]; } - (void) dealloc { [_label release]; [super dealloc]; }
@end
@interface ClkMTLState : NSObject @end
@implementation ClkMTLState @end

@interface ClkMTLSoftDevice : NSObject @end
@implementation ClkMTLSoftDevice
- (NSString *) name { return @"ClokeOS Software Renderer"; } - (uint64_t) registryID { return 1; } - (BOOL) isLowPower { return YES; } - (BOOL) isHeadless { return NO; } - (BOOL) isRemovable { return NO; } - (BOOL) hasUnifiedMemory { return YES; }
- (BOOL) supportsFeatureSet: (NSUInteger) f { return NO; } - (BOOL) supportsFamily: (NSInteger) f { return NO; } - (BOOL) supportsTextureSampleCount: (NSUInteger) n { return n == 1; } - (uint64_t) recommendedMaxWorkingSetSize { return 256 << 20; } - (NSUInteger) maxBufferLength { return 256 << 20; } - (NSUInteger) currentAllocatedSize { return 0; }
- (id) newCommandQueue { ClkMTLQueue *q = [ClkMTLQueue new]; q->_device = self; return q; } - (id) newCommandQueueWithMaxCommandBufferCount: (NSUInteger) n { return [self newCommandQueue]; }
- (id) newBufferWithLength: (NSUInteger) n options: (NSUInteger) o { ClkMTLBuffer *b = [ClkMTLBuffer new]; b->_p = calloc(1, MAX(n, 1)); b->_length = n; return b; }
- (id) newBufferWithBytes: (const void *) p length: (NSUInteger) n options: (NSUInteger) o { ClkMTLBuffer *b = [self newBufferWithLength: n options: o]; memcpy(b->_p, p, n); return b; }
- (id) newTextureWithDescriptor: (MTLTextureDescriptor *) d { return [[ClkMTLTexture alloc] initWidth: d->_width height: d->_height format: d->_pixelFormat]; }
- (id) newDefaultLibrary { return [ClkMTLLibrary new]; } - (id) newDefaultLibraryWithBundle: (id) b error: (NSError **) e { return [ClkMTLLibrary new]; } - (id) newLibraryWithURL: (id) u error: (NSError **) e { return [ClkMTLLibrary new]; } - (id) newLibraryWithFile: (id) u error: (NSError **) e { return [ClkMTLLibrary new]; }
- (id) newRenderPipelineStateWithDescriptor: (MTLRenderPipelineDescriptor *) d error: (NSError **) e {
    ClkMTLFunction *v = d->_vertexFunction, *f = d->_fragmentFunction; if (!v || !v->_s->vs) { if (e) *e = [NSError errorWithDomain: @"MTLLibraryErrorDomain" code: 3 userInfo: nil]; return nil; }
    ClkMTLPipeline *p = [ClkMTLPipeline new]; p->_vs = v->_s->vs; p->_fs = f ? f->_s->fs : NULL; p->_vars = v->_s->vars; p->_label = [d->_label copy]; ClkMTLColorAttachment *a = [d->_c objectAtIndexedSubscript: 0];
    p->_blend = a->_blendingEnabled; p->_f[0] = a->_sourceRGBBlendFactor; p->_f[1] = a->_destinationRGBBlendFactor; p->_f[2] = a->_sourceAlphaBlendFactor; p->_f[3] = a->_destinationAlphaBlendFactor; return p;
}
- (id) newSamplerStateWithDescriptor: (id) d { return [ClkMTLState new]; } - (id) newDepthStencilStateWithDescriptor: (id) d { return [ClkMTLState new]; }
@end
__attribute__((visibility("default"))) id ClkMTLDevice(void) { static id d; static dispatch_once_t o; dispatch_once(&o, ^{ d = [ClkMTLSoftDevice new]; }); return d; }

// ---- MTKView: zwei Bilder im Wechsel; das gezeigte malt drawRect: des Fensters über die Ansichten darunter
@interface MTKView : NSView {
    @public id _device, _delegate; ClkMTLTexture *_tex[2], *_front; int _next; id _drawable; MTLRenderPassDescriptor *_pass; NSUInteger _colorPixelFormat, _depthStencilPixelFormat, _sampleCount; ClearColor _clearColor; NSSize _drawableSize; BOOL _autoResizeDrawable, _framebufferOnly, _presentsWithTransaction, _paused, _enableSetNeedsDisplay; NSInteger _fps; NSTimer *_timer; os_unfair_lock _lock; Box _shown, _stale; BOOL _queued; }
- (void) clkShow: (ClkMTLTexture *) t;
@end
@interface ClkMTLDrawable : NSObject { @public MTKView *_view; ClkMTLTexture *_texture; } @end
@implementation ClkMTLDrawable
- (id) texture { return _texture; } - (id) layer { return nil; } - (NSUInteger) drawableID { return 0; } - (double) presentedTime { return 0; } - (void) present { [_view clkShow: _texture]; } - (void) addPresentedHandler: (id) h {}
- (void) dealloc { [_texture release]; [super dealloc]; }
@end
@implementation MTKView
- (void) clkInit { _colorPixelFormat = 80; _sampleCount = 1; _clearColor.a = 1; _autoResizeDrawable = _framebufferOnly = YES; _fps = 60; _lock = OS_UNFAIR_LOCK_INIT; }
- (id) initWithFrame: (NSRect) r device: (id) d { if ((self = [super initWithFrame: r])) { [self clkInit]; _device = [d retain]; [self clkFit]; } return self; }
- (id) initWithFrame: (NSRect) r { return [self initWithFrame: r device: nil]; }
- (id) initWithCoder: (NSCoder *) c { if ((self = [super initWithCoder: c])) { [self clkInit]; [self clkFit]; } return self; }
- (void) dealloc { [_timer invalidate]; [_device release]; [_tex[0] release]; [_tex[1] release]; [_front release]; [_drawable release]; [_pass release]; [super dealloc]; }
PROPO(id, device, Device) - (id) preferredDevice { return ClkMTLDevice(); } - (id) delegate { return _delegate; } - (void) setDelegate: (id) d { _delegate = d; [self clkTimer]; }
PROP(NSUInteger, colorPixelFormat, ColorPixelFormat) PROP(NSUInteger, depthStencilPixelFormat, DepthStencilPixelFormat) PROP(NSUInteger, sampleCount, SampleCount) PROP(ClearColor, clearColor, ClearColor) PROP(BOOL, framebufferOnly, FramebufferOnly) PROP(BOOL, presentsWithTransaction, PresentsWithTransaction)
- (BOOL) autoResizeDrawable { return _autoResizeDrawable; } - (void) setAutoResizeDrawable: (BOOL) f { _autoResizeDrawable = f; }
- (BOOL) isPaused { return _paused; } - (void) setPaused: (BOOL) f { _paused = f; [self clkTimer]; } - (BOOL) enableSetNeedsDisplay { return _enableSetNeedsDisplay; } - (void) setEnableSetNeedsDisplay: (BOOL) f { _enableSetNeedsDisplay = f; [self clkTimer]; }
- (NSInteger) preferredFramesPerSecond { return _fps; } - (void) setPreferredFramesPerSecond: (NSInteger) n { _fps = n; [self clkTimer]; }
- (void) clkTimer {   // laufender Betrieb nur, wenn das Programm nicht selbst taktet
    BOOL on = !_paused && !_enableSetNeedsDisplay && [self window] && _device; if (!on) { [_timer invalidate]; _timer = nil; return; }
    if (_timer) return; __block MTKView *me = self; _timer = [NSTimer scheduledTimerWithTimeInterval: 1.0 / MAX(1, MIN(_fps, 60)) repeats: YES block: ^(NSTimer *t) { if (![me isHiddenOrHasHiddenAncestor]) [me draw]; }];
}
- (void) viewDidMoveToWindow { [super viewDidMoveToWindow]; [self clkFit]; [self clkTimer]; }
- (NSSize) preferredDrawableSize { CGFloat s = [self window] ? ((CGFloat (*)(id, SEL)) objc_msgSend)([self window], @selector(backingScaleFactor)) : 1.0; NSSize z = [self bounds].size; return NSMakeSize(floor(z.width * s), floor(z.height * s)); }
- (NSSize) drawableSize { return _drawableSize; }
- (void) setDrawableSize: (NSSize) z { if (NSEqualSizes(z, _drawableSize)) return; os_unfair_lock_lock(&_lock); _drawableSize = z; os_unfair_lock_unlock(&_lock); [self releaseDrawables]; if ([_delegate respondsToSelector: @selector(mtkView:drawableSizeWillChange:)]) ((void (*)(id, SEL, id, NSSize)) objc_msgSend)(_delegate, @selector(mtkView:drawableSizeWillChange:), self, z); }
- (void) clkFit { if (_autoResizeDrawable) [self setDrawableSize: [self preferredDrawableSize]]; }
- (void) setFrameSize: (NSSize) z { [super setFrameSize: z]; [self clkFit]; }
- (void) releaseDrawables { os_unfair_lock_lock(&_lock); [_tex[0] release]; [_tex[1] release]; _tex[0] = _tex[1] = nil; os_unfair_lock_unlock(&_lock); }
- (id) currentDrawable {
    if (_drawable || _drawableSize.width < 1 || _drawableSize.height < 1) return _drawable;
    os_unfair_lock_lock(&_lock); int i = _next; if (!_tex[i]) _tex[i] = [[ClkMTLTexture alloc] initWidth: _drawableSize.width height: _drawableSize.height format: _colorPixelFormat]; ClkMTLDrawable *d = [ClkMTLDrawable new]; d->_view = self; d->_texture = [_tex[i] retain]; _next = !i; os_unfair_lock_unlock(&_lock); return _drawable = d;
}
- (id) currentRenderPassDescriptor {
    if (!_device) return nil; ClkMTLDrawable *d = [self currentDrawable]; if (!d) return nil;
    if (!_pass) { _pass = [MTLRenderPassDescriptor new]; ClkMTLColorAttachment *a = [[_pass colorAttachments] objectAtIndexedSubscript: 0]; [a setTexture: d->_texture]; a->_loadAction = 2; a->_clearColor = _clearColor; } return _pass;
}
- (void) draw {
    NSAutoreleasePool *p = [NSAutoreleasePool new];
    if ([_delegate respondsToSelector: @selector(drawInMTKView:)]) ((void (*)(id, SEL, id)) objc_msgSend)(_delegate, @selector(drawInMTKView:), self);
    else if ([self methodForSelector: @selector(drawRect:)] != [MTKView instanceMethodForSelector: @selector(drawRect:)]) [self drawRect: [self bounds]];
    [_drawable release]; _drawable = nil; [_pass release]; _pass = nil; [p release];
}
- (void) clkInvalidate { os_unfair_lock_lock(&_lock); Box b = _stale; _stale = (Box) {0, 0, 0, 0}; _queued = NO; os_unfair_lock_unlock(&_lock); if (boxEmpty(b)) return;
    NSRect v = [self bounds]; CGFloat sx = _drawableSize.width / v.size.width, sy = _drawableSize.height / v.size.height; if (!(sx > 0 && sy > 0)) return; NSRect r = {{b.x0 / sx, b.y0 / sy}, {(b.x1 - b.x0) / sx, (b.y1 - b.y0) / sy}}; if (![self isFlipped]) r.origin.y = v.size.height - NSMaxY(r); r.origin.x += v.origin.x; r.origin.y += v.origin.y; [super setNeedsDisplayInRect: r]; }
- (void) clkShow: (ClkMTLTexture *) t {   // aus jedem Thread
    os_unfair_lock_lock(&_lock); [t retain]; [_front release]; _front = t; Box now = t->_painted; if (t->_cleared.r || t->_cleared.g || t->_cleared.b || t->_cleared.a || !t->_isCleared) now = (Box) {0, 0, (int) t->_width, (int) t->_height};
    _stale = boxUnion(_stale, boxUnion(_shown, now)); _shown = now; BOOL q = _queued; _queued = YES; os_unfair_lock_unlock(&_lock);
    if ([NSThread isMainThread]) [self clkInvalidate]; else if (!q) [self performSelectorOnMainThread: @selector(clkInvalidate) withObject: nil waitUntilDone: NO];
}
- (void) setNeedsDisplay: (BOOL) f { if (f && _enableSetNeedsDisplay) [self performSelectorOnMainThread: @selector(draw) withObject: nil waitUntilDone: NO]; else [super setNeedsDisplay: f]; }
- (void) clkPaint: (NSRect) r {
    os_unfair_lock_lock(&_lock); ClkMTLTexture *t = [_front retain]; os_unfair_lock_unlock(&_lock); if (!t || (t->_pixelFormat != 80 && t->_pixelFormat != 81)) { [t release]; return; }
    NSRect v = [self bounds]; CGFloat sx = t->_width / v.size.width, sy = t->_height / v.size.height; BOOL up = [self isFlipped]; CGFloat top = up ? r.origin.y - v.origin.y : NSMaxY(v) - NSMaxY(r);
    Box b = {MAX(0, (int) floor((r.origin.x - v.origin.x) * sx)), MAX(0, (int) floor(top * sy)), MIN((int) t->_width, (int) ceil((NSMaxX(r) - v.origin.x) * sx)), MIN((int) t->_height, (int) ceil((top + r.size.height) * sy))}; if (boxEmpty(b)) { [t release]; return; }
    int w = b.x1 - b.x0, h = b.y1 - b.y0; CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); NSMutableData *m = [NSMutableData dataWithLength: (NSUInteger) w * h * 4]; for (int y = 0; y < h; y++) memcpy((uint8_t *) [m mutableBytes] + y * w * 4, t->_p + (b.y0 + y) * t->_row + b.x0 * 4, w * 4);
    CGDataProviderRef dp = CGDataProviderCreateWithCFData((CFDataRef) m); CGImageRef i = CGImageCreate(w, h, 8, 32, w * 4, cs, kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst, dp, NULL, false, kCGRenderingIntentDefault);
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort]; NSRect o = {{v.origin.x + b.x0 / sx, 0}, {w / sx, h / sy}}; o.origin.y = up ? v.origin.y + b.y0 / sy : NSMaxY(v) - b.y1 / sy;
    CGContextSaveGState(c); if (up) { CGContextTranslateCTM(c, 0, 2 * o.origin.y + o.size.height); CGContextScaleCTM(c, 1, -1); } CGContextSetInterpolationQuality(c, kCGInterpolationNone); CGContextDrawImage(c, o, i); CGContextRestoreGState(c);
    CGImageRelease(i); CGDataProviderRelease(dp); CGColorSpaceRelease(cs); [t release];
}
- (void) drawRect: (NSRect) r { [self clkPaint: r]; }
- (void) _clkDrawLayerBackedRect: (NSRect) r { [self clkPaint: r]; }
@end

#if defined(__x86_64__)
// Umrechnung zwischen 16- und 32-Bit-Gleitkommazahlen: ohne F16C ruft clang diese beiden Funktionen, PureDarwins libSystem hat sie nicht.
// Auf Darwin reisen die 16 Bit dabei als Ganzzahl. Gerundet wird zur nächsten geraden Zahl
__attribute__((visibility("hidden"))) float __extendhfsf2(unsigned short h)
{
    union { unsigned u; float f; } v;
    unsigned sign = (unsigned)(h & 0x8000) << 16, e = h >> 10 & 31, m = h & 0x3ff;

    if (e == 31) v.u = sign | 0x7f800000 | m << 13 | (m ? 0x400000 : 0);
    else if (e) v.u = sign | (e + 112) << 23 | m << 13;
    else { v.f = m * 0x1p-24f; v.u |= sign; }
    return v.f;
}

__attribute__((visibility("hidden"))) unsigned short __truncsfhf2(float f)
{
    union { float f; unsigned u; } v = { f };
    unsigned sign = v.u >> 16 & 0x8000, a = v.u & 0x7fffffff, r, rest;

    if (a > 0x7f800000) return sign | 0x7e00 | (a >> 13 & 0x1ff);
    if (a >= 0x47800000) return sign | 0x7c00;
    if (a < 0x38800000) {   // unter 2^-14: neben 0,5 hat eine float genau die Schrittweite 2^-24
        v.u = a;
        v.f += 0.5f;
        return sign | (v.u - 0x3f000000);
    }
    a -= 0x38000000;
    r = a >> 13; rest = a & 0x1fff;
    if (rest > 0x1000 || (rest == 0x1000 && (r & 1))) r++;
    return sign | r;
}
#endif
