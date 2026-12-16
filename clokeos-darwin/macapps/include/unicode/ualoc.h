/* Ersatz für Apples ICU-Erweiterung <unicode/ualoc.h> */
#ifndef CLOKE_UALOC_H
#define CLOKE_UALOC_H
#include <string.h>
#include <unicode/uloc.h>
/* fehlt in PureDarwins ICU 76: Apples Variante kennt zusätzliche Eltern (z. B. en_150 -> en_GB,
 * en_IN -> en_GB). uloc_getParent liefert die normale ICU-Kette.
 * Darlings CFBundle_Locale.c gibt die Sprache so herein, wie sie in AppleLanguages steht, als
 * BCP-47-Kennung mit Bindestrich ("de-AT", "zh-Hant-HK"). uloc_getParent kennt nur ICU-Kennungen mit
 * Unterstrich und liefert für "de-AT" eine leere Kette; dann fiel die Sprachwahl auf die
 * Entwicklungssprache zurück (meist en). Deshalb vorher mit uloc_forLanguageTag umwandeln
 * ("de-AT" -> "de_AT" -> Eltern "de"). Kennungen ohne Bindestrich bleiben, wie sie sind
 * (uloc_forLanguageTag lehnt "de_AT" ab). */
static inline int32_t ualoc_getAppleParent(const char *localeID, char *parent, int32_t parentCapacity, UErrorCode *err) {
    char icu[ULOC_FULLNAME_CAPACITY];
    if (localeID != NULL && strchr(localeID, '-') != NULL) {
        UErrorCode e = U_ZERO_ERROR;
        int32_t parsed = 0;
        int32_t n = uloc_forLanguageTag(localeID, icu, (int32_t)sizeof icu, &parsed, &e);
        if (U_SUCCESS(e) && e != U_STRING_NOT_TERMINATED_WARNING && n > 0 && n < (int32_t)sizeof icu)
            localeID = icu;
    }
    return uloc_getParent(localeID, parent, parentCapacity, err);
}
#endif
