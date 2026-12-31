// PVInfo.m - ClokeOS: die Karte mit den Angaben zur Datei, und was in den Menüs gerade geht (ohne ARC)
#import "PVActions.h"
#import "CLSymbols.h"
#include <math.h>
#include <sys/stat.h>

// Zahl in der Schreibweise des Landes, höchstens so viele Nachkommastellen
static NSString *amount(double v, int digits)
{
    NSLocale *l = [NSLocale currentLocale];
    NSString *point = [l objectForKey:NSLocaleDecimalSeparator] ?: @".", *group = [l objectForKey:NSLocaleGroupingSeparator] ?: @",";
    NSMutableString *s = [NSMutableString stringWithFormat:@"%.*f", digits, v];
    NSRange dot = [s rangeOfString:@"."];
    NSUInteger whole = dot.length ? dot.location : [s length], low = v < 0 ? 1 : 0;

    if (dot.length) {
        while ([s hasSuffix:@"0"])
            [s deleteCharactersInRange:NSMakeRange([s length] - 1, 1)];
        if ([s hasSuffix:@"."])
            [s deleteCharactersInRange:NSMakeRange([s length] - 1, 1)];
        else
            [s replaceCharactersInRange:NSMakeRange(whole, 1) withString:point];
    }
    for (NSInteger i = (NSInteger)whole - 3; i > (NSInteger)low; i -= 3)
        [s insertString:group atIndex:(NSUInteger)i];
    return s;
}
static NSString *when(NSDate *d) { return d ? [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle] : nil; }
static NSString *stamp(NSString *s)     // „D:20241231235900+01'00'“ aus PDF oder „2024:12:31 23:59:00“ aus EXIF
{
    int v[6] = { 0, 1, 1, 0, 0, 0 }, n = 0;
    const char *p = [s UTF8String];
    NSDateComponents *c = [[[NSDateComponents alloc] init] autorelease];

    if (p == NULL)
        return nil;
    if (!strncmp(p, "D:", 2))
        p += 2;
    for (; *p && n < 6; n++) {
        int k = 0, x = 0;

        for (; k < (n ? 2 : 4) && *p >= '0' && *p <= '9'; k++)
            x = x * 10 + *p++ - '0';
        if (k < (n ? 2 : 4))
            break;
        v[n] = x;
        if (*p == ':' || *p == ' ' || *p == '-' || *p == 'T')
            p++;
    }
    if (n < 3 || v[0] < 1900 || v[1] < 1 || v[1] > 12 || v[2] < 1 || v[2] > 31)
        return nil;
    [c setYear:v[0]];
    [c setMonth:v[1]];
    [c setDay:v[2]];
    [c setHour:v[3]];
    [c setMinute:v[4]];
    return when([[NSCalendar currentCalendar] dateFromComponents:c]);
}
static void put(NSMutableArray *rows, NSString *label, NSString *value)
{
    value = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([value length])
        [rows addObject:@[ label, value ]];
}
static NSString *paper(NSSize s)        // in Punkten
{
    static const struct { const char *name; float w, h; } known[] = { { "A3", 297, 420 }, { "A4", 210, 297 }, { "A5", 148, 210 }, { "A6", 105, 148 }, { "B5", 176, 250 }, { "Letter", 215.9f, 279.4f },
        { "Legal", 215.9f, 355.6f }, { "Tabloid", 279.4f, 431.8f } };
    double w = s.width * 25.4 / 72, h = s.height * 25.4 / 72;
    NSString *t = [NSString stringWithFormat:@"%@ × %@ mm", amount(w, 0), amount(h, 0)];

    for (size_t i = 0; i < sizeof known / sizeof known[0]; i++)
        if (fabs(MIN(w, h) - known[i].w) < 1.5 && fabs(MAX(w, h) - known[i].h) < 1.5)
            return [NSString stringWithFormat:@"%s (%@)", known[i].name, t];
    return t;
}
static NSString *degrees(double v, const char *plus, const char *minus)
{
    double a = fabs(v);

    return [NSString stringWithFormat:@"%d° %d′ %@″ %s", (int)a, (int)(a * 60) % 60, amount(fmod(a * 3600, 60), 1), v < 0 ? minus : plus];
}
static void exifRows(NSMutableArray *rows, NSString *path)
{
    cl_exif e = { 0 };
    char make[200] = "", model[200] = "", t[300];
    double v, w;
    NSMutableArray *shot = [NSMutableArray array];

    if (!cl_exif_read([path fileSystemRepresentation], &e))
        return;
    cl_exif_text(&e, 0x10f, make, sizeof make);
    cl_exif_text(&e, 0x110, model, sizeof model);
    if (make[0] && !strncasecmp(model, make, strcspn(make, " ")))      // „Canon Canon EOS …“
        make[0] = 0;
    put(rows, NSLocalizedString(@"Camera", @""), [NSString stringWithFormat:@"%@ %@", [NSString stringWithUTF8String:make] ?: @"", [NSString stringWithUTF8String:model] ?: @""]);
    if (cl_exif_text(&e, 0xa434, t, sizeof t))
        put(rows, NSLocalizedString(@"Lens", @""), [NSString stringWithUTF8String:t]);
    if (cl_exif_number(&e, 0x829a, 0, &v) && v > 0)
        [shot addObject:v < .4 ? [NSString stringWithFormat:@"1/%d s", (int)lrint(1 / v)] : [NSString stringWithFormat:@"%@ s", amount(v, 1)]];
    if (cl_exif_number(&e, 0x829d, 0, &v) && v > 0)
        [shot addObject:[NSString stringWithFormat:@"f/%@", amount(v, 1)]];
    if (cl_exif_number(&e, 0x8827, 0, &v) && v > 0)
        [shot addObject:[NSString stringWithFormat:@"ISO %d", (int)v]];
    if (cl_exif_number(&e, 0x920a, 0, &v) && v > 0)
        [shot addObject:cl_exif_number(&e, 0xa405, 0, &w) && w > 0 && fabs(w - v) > .6 ? [NSString stringWithFormat:@"%@ mm (%@ mm)", amount(v, 1), amount(w, 0)] : [NSString stringWithFormat:@"%@ mm", amount(v, 1)]];
    put(rows, NSLocalizedString(@"Exposure", @""), [shot componentsJoinedByString:@"  "]);
    if (cl_exif_text(&e, 0x9003, t, sizeof t) || cl_exif_text(&e, 0x132, t, sizeof t))
        put(rows, NSLocalizedString(@"Taken", @""), stamp([NSString stringWithUTF8String:t]));
    if (cl_exif_place(&e, &v, &w))
        put(rows, NSLocalizedString(@"Location", @""), [NSString stringWithFormat:@"%@, %@", degrees(v, "N", "S"), degrees(w, "E", "W")]);
    if (cl_exif_text(&e, 0x13b, t, sizeof t))
        put(rows, NSLocalizedString(@"Author", @""), [NSString stringWithUTF8String:t]);
    if (cl_exif_text(&e, 0x8298, t, sizeof t))
        put(rows, NSLocalizedString(@"Copyright", @""), [NSString stringWithUTF8String:t]);
    if (cl_exif_text(&e, 0x131, t, sizeof t))
        put(rows, NSLocalizedString(@"Software", @""), [NSString stringWithUTF8String:t]);
    free(e.data);
}

// Zeilen unter- oder nebeneinander: passt der Wert nicht neben seinen Namen, bricht er darunter um. draw NO: nur messen
static CGFloat rowsIn(NSArray *rows, CGFloat width, BOOL draw)
{
    CGFloat y = 0;

    for (NSArray *r in rows) {
        NSDictionary *name = PDText(PDFont([r count] < 2 ? @"Inter-SemiBold" : @"Inter-Regular", 12), [r count] < 2 ? PDInk() : PDFaint()), *look = PDText(PDFont(@"Inter-Regular", 12), PDInk());

        if ([r count] < 2) {            // Überschrift
            if (y > 0) {
                if (draw) {
                    [PDLine() setFill];
                    NSRectFillUsingOperation(NSMakeRect(0, floor(y) + 7, width, 1), NSCompositeSourceOver);
                }
                y += 17;
            }
            if (draw)
                [r[0] drawAtPoint:NSMakePoint(0, y) withAttributes:name];
            y += 23;
            continue;
        }
        CGFloat a = ceil([r[0] sizeWithAttributes:name].width), b = ceil([r[1] sizeWithAttributes:look].width);
        if (draw)
            [r[0] drawAtPoint:NSMakePoint(0, y) withAttributes:name];
        if (a + b + 12 <= width && [r[1] rangeOfString:@"\n"].length == 0) {
            if (draw)
                [r[1] drawAtPoint:NSMakePoint(width - b, y) withAttributes:look];
            y += 21;
            continue;
        }
        CGFloat h = ceil(NSHeight([r[1] boundingRectWithSize:NSMakeSize(width, 4000) options:NSStringDrawingUsesLineFragmentOrigin attributes:look]));
        if (draw)
            [r[1] drawInRect:NSMakeRect(0, y + 17, width, h + 4) withAttributes:look];
        y += 17 + h + 7;
    }
    return y;
}

static NSString *codec(const char *name)       // so, wie die Formate heißen, nicht wie FFmpeg sie nennt
{
    static const struct { const char *name, *shown; } all[] = {
        { "h264", "H.264" }, { "hevc", "H.265 (HEVC)" }, { "vvc", "H.266 (VVC)" }, { "av1", "AV1" }, { "av2", "AV2" }, { "vp8", "VP8" }, { "vp9", "VP9" },
        { "mpeg1video", "MPEG-1" }, { "mpeg2video", "MPEG-2" }, { "mpeg4", "MPEG-4" }, { "h263", "H.263" }, { "vc1", "VC-1" }, { "wmv3", "WMV 9" },
        { "wmv2", "WMV 8" }, { "wmv1", "WMV 7" }, { "theora", "Theora" }, { "prores", "ProRes" }, { "apv", "APV" }, { "dnxhd", "DNxHD" }, { "mjpeg", "Motion JPEG" },
        { "jpeg2000", "JPEG 2000" }, { "gif", "GIF" }, { "png", "PNG" }, { "webp", "WebP" },
        { "aac", "AAC" }, { "aac_latm", "AAC" }, { "ac3", "Dolby Digital" }, { "eac3", "Dolby Digital Plus" }, { "ac4", "Dolby AC-4" }, { "truehd", "Dolby TrueHD" },
        { "dts", "DTS" }, { "mp3", "MP3" }, { "mp2", "MP2" }, { "flac", "FLAC" }, { "alac", "Apple Lossless" }, { "opus", "Opus" }, { "vorbis", "Vorbis" },
        { "wmav1", "WMA" }, { "wmav2", "WMA" }, { "wmapro", "WMA Pro" }, { "wmalossless", "WMA Lossless" } };

    for (size_t i = 0; i < sizeof(all) / sizeof(all[0]); i++)
        if (strcmp(all[i].name, name) == 0)
            return [NSString stringWithUTF8String:all[i].shown];
    return strncmp(name, "pcm_", 4) == 0 ? @"PCM" : [[NSString stringWithUTF8String:name] uppercaseString];
}

@implementation PVWindow (Info)

- (void)showInfo:(id)sender
{
    NSMutableArray *rows = [NSMutableArray array];
    NSString *file = path;
    struct stat st;

    if (_infoOn) {
        [_panel finish:0];
        return;
    }
    [self closeSmall];
    [rows addObject:@[ NSLocalizedString(@"General", @"") ]];
    put(rows, NSLocalizedString(@"Name", @""), [file lastPathComponent] ?: [window title]);
    if (file && !stat([file fileSystemRepresentation], &st)) {
        put(rows, NSLocalizedString(@"Kind", @""), [[file pathExtension] length] ? [NSString stringWithFormat:NSLocalizedString(@"%@ file", @""), [[file pathExtension] uppercaseString]] : nil);
        put(rows, NSLocalizedString(@"Size", @""), PDBytes((unsigned long long)st.st_size));
        put(rows, NSLocalizedString(@"Modified", @""), when([NSDate dateWithTimeIntervalSince1970:st.st_mtime]));
        put(rows, NSLocalizedString(@"Where", @""), [[file stringByDeletingLastPathComponent] stringByAbbreviatingWithTildeInPath]);
    }
    if ([_show what] == CLShowPicture) {
        NSSize s = [_show picture].pictureSize;

        [rows addObject:@[ NSLocalizedString(@"Picture", @"") ]];
        put(rows, NSLocalizedString(@"Dimensions", @""), [NSString stringWithFormat:@"%d × %d", (int)s.width, (int)s.height]);
        if (s.width * s.height >= 1e5)
            put(rows, NSLocalizedString(@"Resolution", @""), [NSString stringWithFormat:NSLocalizedString(@"%@ megapixels", @""), amount(s.width * s.height / 1e6, 1)]);
        if (file)
            exifRows(rows, file);
    } else if ([_show what] == CLShowModel) {
        const struct cl_model_info *m = [[_show model] info];

        if (m) {
            [rows addObject:@[ NSLocalizedString(@"Model", @"") ]];
            put(rows, NSLocalizedString(@"Dimensions", @""), [[_show model] measures]);
            put(rows, NSLocalizedString(@"Triangles", @""), amount((double)m->triangles, 0));
            put(rows, NSLocalizedString(@"Vertices", @""), amount((double)m->vertices, 0));
            if (m->millimeters && m->volume > 0) {
                put(rows, NSLocalizedString(@"Volume", @""), [NSString stringWithFormat:@"%@ cm³", amount(m->volume / 1000, m->volume < 1e5 ? 2 : 0)]);
                put(rows, NSLocalizedString(@"Surface", @""), [NSString stringWithFormat:@"%@ cm²", amount(m->area / 100, m->area < 1e4 ? 2 : 0)]);
                // der Druck selbst wiegt weniger, weil Druckprogramme das Innere nur teilweise füllen
                put(rows, NSLocalizedString(@"Weight in PLA, solid", @""), [NSString stringWithFormat:@"%@ g", amount(m->volume / 1000 * 1.24, m->volume < 1e4 ? 1 : 0)]);
            }
        }
    } else if ([_show pages]) {
        CLDoc *doc = [_show doc];
        CLPagesView *v = [_show pages];

        [doc ask:@[ @"info" ] done:^(NSArray *lines, NSString *answer) {
            NSDictionary *names = @{ @"title": NSLocalizedString(@"Title", @""), @"author": NSLocalizedString(@"Author", @""), @"subject": NSLocalizedString(@"Subject", @""),
                @"keywords": NSLocalizedString(@"Keywords", @""), @"creator": NSLocalizedString(@"Created with", @""), @"producer": NSLocalizedString(@"Written by", @""), @"created": NSLocalizedString(@"Created", @""),
                @"modified": NSLocalizedString(@"Changed", @""), @"format": NSLocalizedString(@"Format", @""), @"encryption": NSLocalizedString(@"Protection", @"") };

            if ([_show doc] != doc)
                return;
            [rows addObject:@[ NSLocalizedString(@"Document", @"") ]];
            put(rows, NSLocalizedString(@"Pages", @""), amount([doc pages], 0));
            put(rows, NSLocalizedString(@"Page size", @""), paper([doc sizeOfPage:[v currentPage]]));
            for (NSString *l in lines) {
                NSRange tab = [l rangeOfString:@"\t"];
                NSString *key = tab.length ? [l substringToIndex:tab.location] : nil, *t = tab.length ? [l substringFromIndex:tab.location + 1] : nil;

                if ([key isEqualToString:@"created"] || [key isEqualToString:@"modified"])
                    t = stamp(t);
                if ([key isEqualToString:@"encryption"] && [t isEqualToString:@"None"])
                    t = nil;
                if (names[key ?: @""])
                    put(rows, names[key], [t stringByReplacingOccurrencesOfString:@"\\n" withString:@" "]);
            }
            [self showRows:rows];
        }];
        return;
    } else if ([_show media]) {
        const struct cl_info *m = [[_show media] media] ? cl_info([[_show media] media]) : NULL;

        if (m) {
            int d = (int)lrint(m->duration);
            NSMutableArray *sound = [NSMutableArray array];

            [rows addObject:@[ m->video ? NSLocalizedString(@"Movie", @"") : NSLocalizedString(@"Music", @"") ]];
            put(rows, NSLocalizedString(@"Title", @""), [NSString stringWithUTF8String:m->title]);
            put(rows, NSLocalizedString(@"Artist", @""), [NSString stringWithUTF8String:m->artist]);
            put(rows, NSLocalizedString(@"Album", @""), [NSString stringWithUTF8String:m->album]);
            if (d > 0)
                put(rows, NSLocalizedString(@"Length", @""), d >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", d / 3600, d / 60 % 60, d % 60] : [NSString stringWithFormat:@"%d:%02d", d / 60, d % 60]);
            if (m->video) {
                put(rows, NSLocalizedString(@"Dimensions", @""), [NSString stringWithFormat:@"%d × %d", m->width, m->height]);
                put(rows, NSLocalizedString(@"Video", @""), [NSString stringWithFormat:@"%@%s%@", codec(m->vcodec), m->hdr ? "  HDR" : "", m->fps > 0 ? [NSString stringWithFormat:@"  %@ fps", amount(m->fps, 2)] : @""]);
                put(rows, NSLocalizedString(@"Decoded by", @""), m->hardware[0] ? [NSString stringWithFormat:NSLocalizedString(@"Graphics card (%@)", @""), [NSString stringWithUTF8String:m->hardware]] : NSLocalizedString(@"Processor", @""));
            }
            if (m->audio) {
                [sound addObject:codec(m->acodec)];
                if (m->rate > 0)
                    [sound addObject:[NSString stringWithFormat:@"%@ kHz", amount(m->rate / 1000., 1)]];
                if (m->channels > 0)
                    [sound addObject:m->channels == 1 ? @"Mono" : m->channels == 2 ? @"Stereo" : [NSString stringWithFormat:@"%d.%d", m->channels > 5 ? m->channels - 1 : m->channels, m->channels > 5]];
                put(rows, NSLocalizedString(@"Sound", @""), [sound componentsJoinedByString:@"  "]);
            }
        }
    }
    [self showRows:rows];
}
- (void)showRows:(NSArray *)rows
{
    __block PVWindow *me = self;
    CGFloat w = 264, h = rowsIn(rows, w, NO);
    PVPanel *p = [self panel:NSLocalizedString(@"Info", @"") message:nil right:YES size:NSMakeSize(w, h) buttons:@[] done:^BOOL(NSInteger i) {
        me->_infoOn = NO;
        return YES;
    }];

    _infoOn = YES;
    ((PVFlipped *)p.body).draw = ^(NSRect r) { rowsIn(rows, NSWidth(r), YES); };
}

- (BOOL)can:(SEL)a item:(NSMenuItem *)item
{
    CLShowWhat w = [_show what];
    BOOL pages = w == CLShowPages && [_show pages], pdf = pages && [[_show doc] isPDF], pic = w == CLShowPicture, model = w == CLShowModel;
    BOOL list = [_folder count] > 1, wait = _busy;
    int n = pages ? [[_show doc] pages] : 0, at = pages ? [[_show pages] currentPage] : 0;

    if (a == @selector(toggleSide:)) {
        [item setTitle:_sideOn ? NSLocalizedString(@"Hide Sidebar", @"") : NSLocalizedString(@"Show Sidebar", @"")];
        return pages || [_folder count];
    }
    if (a == @selector(toggleMark:)) {
        [item setTitle:_markOn ? NSLocalizedString(@"Hide Markup Toolbar", @"") : NSLocalizedString(@"Show Markup Toolbar", @"")];
        return (pdf || pic) && !wait;
    }
    if (a == @selector(saveDocument:))
        return !wait && (pages || pic) && ([self dirty] || path == nil);
    if (a == @selector(saveAs:))
        return !wait && (pages || pic);
    if (a == @selector(exportAs:))
        return !wait && (pages || pic || model);
    if (a == @selector(showInfo:))
        return w != CLShowNothing;
    if (a == @selector(undo:))
        return _canUndo && !wait;
    if (a == @selector(redo:))
        return _canRedo && !wait;
    if (a == @selector(copy:))
        return pages || pic || model;
    if (a == @selector(paste:))
        return [self pages].editable;
    if (a == @selector(delete:))
        return [[self pages] chosen] != nil || (pdf && [window firstResponder] == _side);
    if (a == @selector(selectAll:) || a == @selector(focusFind:) || a == @selector(goToPage:))
        return pages;
    if (a == @selector(findNext:) || a == @selector(findPrevious:))
        return [[_show pages] hits] > 0;
    if (a == @selector(zoomIn:) || a == @selector(zoomOut:) || a == @selector(zoomToFit:))
        return pages || pic || model;
    if (a == @selector(actualSize:))
        return pages || pic;
    if (a == @selector(zoomToWidth:))
        return pages;
    if (a == @selector(turnLeft:) || a == @selector(turnRight:) || a == @selector(crop:))
        return (pdf || pic) && !wait && !(_ink && a == @selector(crop:));
    if (a == @selector(uncrop:) || a == @selector(insertBlank:) || a == @selector(insertFile:) || a == @selector(extractPages:))
        return pdf && !wait;
    if (a == @selector(deletePages:))
        return pdf && !wait && n > 1;
    if (a == @selector(flipAcross:) || a == @selector(flipDown:) || a == @selector(adjustColor:) || a == @selector(adjustSize:) || a == @selector(setWallpaper:))
        return pic && !wait;
    if (a == @selector(previous:) || a == @selector(firstPage:))
        return pages ? at > 0 : list && a == @selector(previous:) && path && [_folder indexOfObject:path] != 0;
    if (a == @selector(next:) || a == @selector(lastPage:))
        return pages ? at + 1 < n : list && a == @selector(next:) && path && [_folder indexOfObject:path] + 1 < [_folder count];
    if (a == @selector(modelViews:) || a == @selector(modelColors:) || a == @selector(toggleWire:)) {
        [item setState:a == @selector(toggleWire:) && _wire];
        return model;
    }
    if (a == @selector(pickTool:)) {
        CLTool t = (CLTool)[item tag];

        [item setState:_markOn && [self pages].tool == t];
        return !wait && (pdf || (_ink && t != CLToolHighlight && t != CLToolUnderline && t != CLToolStrikeout && t != CLToolNote && t != CLToolWords));
    }
    if (a == @selector(showInFundus:))
        return path != nil;
    return YES;
}
- (void)pickTool:(NSMenuItem *)item     // aus dem Menü: die Leiste geht dafür auf
{
    if (!_markOn && [_show pages])
        [self toggleMark:nil];
    [self pages].tool = (CLTool)[item tag];
    [_mark setNeedsDisplay:YES];
}
- (void)showInFundus:(id)sender { [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[ [path stringByDeletingLastPathComponent] ]]; }
@end
