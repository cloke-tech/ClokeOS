// CoreServices/MobileCoreServices für ClokeOS: die Dateitypen (UTType...) mit einer kleinen Tabelle, wer wovon abstammt
#import <Foundation/Foundation.h>
#define X extern __attribute__((visibility("default")))
static struct { const char *t, *p; } tab[] = {
    { "public.data", "public.item" }, { "public.content", 0 }, { "public.text", "public.data" }, { "public.text", "public.content" }, { "public.plain-text", "public.text" }, { "public.utf8-plain-text", "public.plain-text" },
    { "public.utf16-plain-text", "public.plain-text" }, { "public.html", "public.text" }, { "public.xml", "public.text" }, { "public.json", "public.text" }, { "public.source-code", "public.plain-text" }, { "public.rtf", "public.text" },
    { "com.apple.rtfd", "com.apple.package" }, { "com.apple.flat-rtfd", "public.data" }, { "public.image", "public.data" }, { "public.image", "public.content" }, { "public.jpeg", "public.image" }, { "public.png", "public.image" },
    { "public.tiff", "public.image" }, { "com.compuserve.gif", "public.image" }, { "public.heic", "public.image" }, { "org.webmproject.webp", "public.image" }, { "com.microsoft.bmp", "public.image" }, { "com.adobe.pdf", "public.data" }, { "com.adobe.pdf", "public.content" },
    { "public.url", "public.data" }, { "public.file-url", "public.url" }, { "public.audiovisual-content", "public.data" }, { "public.movie", "public.audiovisual-content" }, { "public.video", "public.movie" }, { "public.audio", "public.audiovisual-content" },
    { "public.mpeg-4", "public.movie" }, { "com.apple.quicktime-movie", "public.movie" }, { "public.mp3", "public.audio" }, { "public.archive", "public.data" }, { "public.zip-archive", "public.archive" }, { "public.folder", "public.directory" }, { "public.directory", "public.item" }, { "com.apple.package", "public.directory" } };
static struct { const char *e, *m, *t; } tags[] = { { "txt", "text/plain", "public.plain-text" }, { "html", "text/html", "public.html" }, { "htm", 0, "public.html" }, { "rtf", "text/rtf", "public.rtf" }, { "jpg", "image/jpeg", "public.jpeg" }, { "jpeg", 0, "public.jpeg" },
    { "png", "image/png", "public.png" }, { "gif", "image/gif", "com.compuserve.gif" }, { "tiff", "image/tiff", "public.tiff" }, { "heic", "image/heic", "public.heic" }, { "webp", "image/webp", "org.webmproject.webp" }, { "bmp", "image/bmp", "com.microsoft.bmp" },
    { "pdf", "application/pdf", "com.adobe.pdf" }, { "json", "application/json", "public.json" }, { "xml", "application/xml", "public.xml" }, { "zip", "application/zip", "public.zip-archive" }, { "mp3", "audio/mpeg", "public.mp3" }, { "mp4", "video/mp4", "public.mpeg-4" }, { "mov", "video/quicktime", "com.apple.quicktime-movie" } };
#define T(N, S) X const CFStringRef N; const CFStringRef N = CFSTR(S);
T(kUTTypeItem, "public.item") T(kUTTypeData, "public.data") T(kUTTypeContent, "public.content") T(kUTTypeText, "public.text") T(kUTTypePlainText, "public.plain-text") T(kUTTypeUTF8PlainText, "public.utf8-plain-text") T(kUTTypeUTF16PlainText, "public.utf16-plain-text")
T(kUTTypeHTML, "public.html") T(kUTTypeXML, "public.xml") T(kUTTypeJSON, "public.json") T(kUTTypeRTF, "public.rtf") T(kUTTypeRTFD, "com.apple.rtfd") T(kUTTypeFlatRTFD, "com.apple.flat-rtfd") T(kUTTypeImage, "public.image") T(kUTTypeJPEG, "public.jpeg") T(kUTTypePNG, "public.png")
T(kUTTypeTIFF, "public.tiff") T(kUTTypeGIF, "com.compuserve.gif") T(kUTTypeBMP, "com.microsoft.bmp") T(kUTTypePDF, "com.adobe.pdf") T(kUTTypeURL, "public.url") T(kUTTypeFileURL, "public.file-url") T(kUTTypeMovie, "public.movie") T(kUTTypeVideo, "public.video") T(kUTTypeAudio, "public.audio")
T(kUTTypeMPEG4, "public.mpeg-4") T(kUTTypeQuickTimeMovie, "com.apple.quicktime-movie") T(kUTTypeMP3, "public.mp3") T(kUTTypeArchive, "public.archive") T(kUTTypeZipArchive, "public.zip-archive") T(kUTTypeFolder, "public.folder") T(kUTTypeDirectory, "public.directory") T(kUTTypePackage, "com.apple.package")
T(kUTTagClassFilenameExtension, "public.filename-extension") T(kUTTagClassMIMEType, "public.mime-type")
static BOOL conf(NSString *a, NSString *b, int d) {
    if ([a caseInsensitiveCompare:b] == NSOrderedSame) return YES; if (d > 8) return NO;
    for (size_t i = 0; i < sizeof tab / sizeof *tab; i++) if (tab[i].p && [a caseInsensitiveCompare:@(tab[i].t)] == NSOrderedSame && conf(@(tab[i].p), b, d + 1)) return YES;
    return NO;
}
X Boolean UTTypeConformsTo(CFStringRef a, CFStringRef b) { return a && b && conf((__bridge NSString *)a, (__bridge NSString *)b, 0); }
X Boolean UTTypeEqual(CFStringRef a, CFStringRef b) { return a && b && [(__bridge NSString *)a caseInsensitiveCompare:(__bridge NSString *)b] == NSOrderedSame; }
X CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef k, CFStringRef v, CFStringRef c) {
    BOOL mime = UTTypeEqual(k, kUTTagClassMIMEType); NSString *s = [(__bridge NSString *)v lowercaseString];
    for (size_t i = 0; s && i < sizeof tags / sizeof *tags; i++) { const char *q = mime ? tags[i].m : tags[i].e; if (q && [s isEqual:@(q)]) return CFStringCreateWithCString(NULL, tags[i].t, kCFStringEncodingUTF8); }
    return s ? (CFStringRef)CFBridgingRetain([@"dyn." stringByAppendingString:s]) : NULL;
}
X CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef u, CFStringRef k) {
    BOOL mime = UTTypeEqual(k, kUTTagClassMIMEType);
    for (size_t i = 0; u && i < sizeof tags / sizeof *tags; i++) { const char *q = mime ? tags[i].m : tags[i].e; if (q && [(__bridge NSString *)u caseInsensitiveCompare:@(tags[i].t)] == NSOrderedSame) return CFStringCreateWithCString(NULL, q, kCFStringEncodingUTF8); }
    return NULL;
}
