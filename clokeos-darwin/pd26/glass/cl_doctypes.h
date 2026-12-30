// cl_doctypes.h - ClokeOS: Dateiendung -> Dateisymbol (pd26/icons/clicons.py: document-<name>), für CLIcons.m und FundusKit
#ifndef CL_DOCTYPES_H
#define CL_DOCTYPES_H
#include <string.h>
#include <strings.h>

static inline const char *cl_doctype(const char *ext)
{
    static const struct { const char *name, *exts; } t[] = {
        { "text", " txt md log readme nfo " },
        { "richtext", " rtf rtfd doc docx odt pages dot dotx " },
        { "code", " c h m mm cpp hpp cc cxx swift py sh zsh bash js mjs ts tsx jsx json xml css rs go java kt rb pl lua sql yaml yml toml strings diff patch s asm cmake php cs " },
        { "webpage", " html htm webloc url xhtml " },
        { "image", " png jpg jpeg jpe jfif gif tif tiff bmp heic heif webp svg svgz icns ico psd avif jp2 j2k jpx jxl tga exr hdr pcx ppm pgm pbm pnm qoi dds raw dng cr2 cr3 nef arw orf rw2 " },
        { "audio", " mp3 wav aif aiff aifc caf m4a m4b flac ogg oga opus wma aac alac ape wv ac3 dts mka " },
        { "score", " mid midi mscz mscx musicxml mxl kar ly " },
        { "video", " mp4 mov m4v mkv avi webm mpg mpeg mpe m2v ts m2ts mts vob wmv asf flv f4v 3gp 3g2 ogv rm rmvb divx dv mxf ivf obu h264 h265 hevc " },
        { "pdf", " pdf ps eps " },
        { "archive", " zip tar gz tgz bz2 xz 7z rar sit sitx z lz zst cab ar " },
        { "diskimage", " dmg iso img vhd vmdk qcow2 toast cdr " },
        { "exe", " exe msi bat com cmd lnk " },
        { "package", " pkg mpkg deb rpm apk flatpak snap ipa whl " },
        { "library", " dylib so dll a o kext framework bundle " },
        { "font", " ttf otf ttc otc woff woff2 dfont pfb " },
        { "table", " csv tsv xls xlsx ods numbers " },
        { "slides", " ppt pptx odp key " },
        { "settings", " plist conf cfg ini mobileconfig reg " },
        { "contact", " vcf vcard " },
        { "calendar", " ics ical " },
        { "key", " pem crt cer der p12 pfx pub asc gpg keychain " },
        { "book", " epub mobi azw3 fb2 cbz cbr " },
        { "model", " stl 3mf obj ply amf off dae step stp gltf glb usdz scad gcode " },
        { "alias", " alias " },
    };
    char want[24];
    size_t n = ext != NULL ? strlen(ext) : 0;

    if (n == 0 || n > sizeof want - 3)
        return NULL;
    want[0] = ' ';
    for (size_t i = 0; i < n; i++)
        want[i + 1] = ext[i] >= 'A' && ext[i] <= 'Z' ? ext[i] + 32 : ext[i];
    want[n + 1] = ' ';
    want[n + 2] = 0;
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        if (strstr(t[i].exts, want) != NULL)
            return t[i].name;
    }
    return NULL;
}
#endif
