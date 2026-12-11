// ClokeOS: ___NSDictionary0__struct für PureDarwin 26.5.
//
// Ab macOS 11 als Mindestsystem setzt clang für ein leeres @{} die Adresse von ___NSDictionary0__struct ein (das leere
// Dictionary als statisches Objekt in CoreFoundation). PDs libFoundation hat ___NSArray0__struct, aber für Dictionaries nur
// den Zeiger ___NSDictionary0__. Diese Datei wird mit PDs Weiterleitungen (libFoundation, libCoreFoundation) zum neuen
// CoreFoundation.framework gebunden (pd26/macsys.sh) und füllt das Objekt beim Laden: eine Kopie von PDs leerem Dictionary,
// mit einfachem isa-Zeiger (Referenzzähler dann in der Seitentabelle, nie im statischen Speicher).
#include <objc/message.h>
#include <objc/runtime.h>
#include <string.h>

#define CLK_DICT0_SIZE 256
__attribute__((aligned(16), used)) char clk_dict0[CLK_DICT0_SIZE] __asm__("___NSDictionary0__struct");
extern id clk_pd_dict0 __asm__("___NSDictionary0__");

__attribute__((constructor)) static void clk_dict0_init(void)
{
    id d = clk_pd_dict0;
    if (!d) {
        Class nsd = objc_getClass("NSDictionary");
        if (!nsd) return;
        d = ((id (*)(Class, SEL))objc_msgSend)(nsd, sel_registerName("dictionary"));
        if (!d) return;
    }
    Class c = object_getClass(d);
    size_t n = class_getInstanceSize(c);
    if (n > CLK_DICT0_SIZE) n = CLK_DICT0_SIZE;
    memcpy(clk_dict0, (const void *)d, n);
    memcpy(clk_dict0, &c, sizeof c);
}
