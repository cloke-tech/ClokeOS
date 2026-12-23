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
        { "image", " png jpg jpeg gif tif tiff bmp heic heif webp svg icns ico psd avif raw dng " },
        { "audio", " mp3 wav aif aiff aifc caf m4a flac ogg opus wma aac alac " },
        { "score", " mid midi mscz mscx musicxml mxl kar ly " },
        { "video", " mp4 mov m4v mkv avi webm mpg mpeg ts m2ts vob wmv flv 3gp " },
        { "pdf", " pdf ps eps " },
        { "archive", " zip tar gz tgz bz2 xz 7z rar sit sitx z lz zst cab ar " },
        { "diskimage", " dmg iso img vhd vmdk qcow2 toast cdr " },
        { "exe", " exe msi bat com cmd lnk " },
        { "package", " pkg mpkg deb rpm apk flatpak snap ipa whl " },
        { "library", " dylib so dll a o kext framework bundle " },
        { "font", " ttf otf ttc woff woff2 dfont " },
        { "table", " csv tsv xls xlsx ods numbers " },
        { "slides", " ppt pptx odp key " },
        { "settings", " plist conf cfg ini mobileconfig reg " },
        { "contact", " vcf vcard " },
        { "calendar", " ics ical " },
        { "key", " pem crt cer der p12 pfx pub asc gpg keychain " },
        { "book", " epub mobi azw3 cbz cbr " },
        { "model", " stl 3mf obj step stp gltf glb usdz scad gcode " },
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
