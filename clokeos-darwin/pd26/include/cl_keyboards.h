// cl_keyboards.h - ClokeOS: the keyboard layouts, one table for the compositor and every program that lists or chooses one
//
// The name shown is the system's name for the locale (ICU knows it in every language) plus the addition. German, French, Italian and
// so on without an addition have the characters where PC keyboards print them, "Mac" where Apple's keyboards do.
// The choice travels as notify(3) state of CL_KEYBOARD_NOTIFY: cl_keyboard_hash() of the id, 0 for none. It is kept in the preferences
// CL_KEYBOARD_DOMAIN as "Current" (id) and "Layouts" (array of ids), for the login window in /Library/Preferences.
#ifndef CL_KEYBOARDS_H
#define CL_KEYBOARDS_H
#include <stdint.h>
#include <string.h>

#define CL_KEYBOARD_NOTIFY "org.clokeos.input"
#define CL_KEYBOARD_DOMAIN "org.clokeos.input"
#define CL_KEYBOARD_NEXT "org.clokeos.input.next"     // Control-Space: the compositor asks for the next keyboard

struct cl_keyboard {
	const char *id;                 // ids Carbon knows too (US, German, French) are the same layouts there
	const char *locale, *addition;  // for the name
	const char *layout, *variant;   // xkb
	const char *mark;               // in the menu bar
	const char *regions;            // where it is the usual one, with "!" in spite of a layout of the language itself
	int latin;                      // types Latin letters; the others get "us" as a second group for shortcuts
};

static const struct cl_keyboard cl_keyboards[] = {
	{ "US", "en_US", "", "us", "basic", "US", "US AU NZ ZA IN SG PH MY HK TW CN KR ID", 1 },
	{ "USInternational", "en_US", "International", "us", "intl", "US", "!NL", 1 },
	{ "US-Mac", "en_US", "Mac", "us", "mac", "US", "", 1 },
	{ "Dvorak", "en_US", "Dvorak", "us", "dvorak", "DV", "", 1 },
	{ "Colemak", "en_US", "Colemak", "us", "colemak", "CO", "", 1 },
	{ "British", "en_GB", "", "gb", "basic", "GB", "GB", 1 },
	{ "British-Mac", "en_GB", "Mac", "gb", "mac", "GB", "", 1 },
	{ "Irish", "en_IE", "", "ie", "basic", "IE", "IE", 1 },
	{ "CanadianEnglish", "en_CA", "", "ca", "eng", "CA", "CA", 1 },
	{ "German-PC", "de_DE", "", "de", "basic", "DE", "DE LU LI", 1 },
	{ "German", "de_DE", "Mac", "de", "mac", "DE", "", 1 },
	{ "Austrian", "de_AT", "", "at", "basic", "AT", "AT", 1 },
	{ "Austrian-Mac", "de_AT", "Mac", "at", "mac", "AT", "", 1 },
	{ "French-PC", "fr_FR", "", "fr", "basic", "FR", "FR MC", 1 },
	{ "French", "fr_FR", "Mac", "fr", "mac", "FR", "", 1 },
	{ "SwissGerman-PC", "de_CH", "", "ch", "de", "CH", "CH", 1 },
	{ "SwissGerman", "de_CH", "Mac", "ch", "de_mac", "CH", "", 1 },
	{ "SwissFrench-PC", "fr_CH", "", "ch", "fr", "CH", "", 1 },
	{ "SwissFrench", "fr_CH", "Mac", "ch", "fr_mac", "CH", "", 1 },
	{ "Bepo", "fr_FR", "BÉPO", "fr", "bepo", "FR", "", 1 },
	{ "Belgian", "fr_BE", "", "be", "basic", "BE", "BE", 1 },
	{ "CanadianFrench", "fr_CA", "", "ca", "fr", "CA", "", 1 },
	{ "Spanish", "es_ES", "", "es", "basic", "ES", "ES", 1 },
	{ "LatinAmerican", "es_419", "", "latam", "basic", "LA", "MX AR CO CL PE VE EC GT CU BO DO HN PY SV NI CR PA UY PR", 1 },
	{ "Catalan", "ca_ES", "", "es", "cat", "CT", "", 1 },
	{ "Italian-PC", "it_IT", "", "it", "basic", "IT", "IT SM VA", 1 },
	{ "Italian", "it_IT", "Mac", "it", "mac", "IT", "", 1 },
	{ "Portuguese-PC", "pt_PT", "", "pt", "basic", "PT", "PT AO MZ", 1 },
	{ "Portuguese", "pt_PT", "Mac", "pt", "mac", "PT", "", 1 },
	{ "Brazilian", "pt_BR", "", "br", "abnt2", "BR", "BR", 1 },
	{ "Dutch", "nl_NL", "", "nl", "basic", "NL", "", 1 },
	{ "Danish-PC", "da_DK", "", "dk", "basic", "DK", "DK GL", 1 },
	{ "Danish", "da_DK", "Mac", "dk", "mac", "DK", "", 1 },
	{ "Norwegian-PC", "nb_NO", "", "no", "basic", "NO", "NO", 1 },
	{ "Norwegian", "nb_NO", "Mac", "no", "mac", "NO", "", 1 },
	{ "Swedish-PC", "sv_SE", "", "se", "basic", "SE", "SE", 1 },
	{ "Swedish", "sv_SE", "Mac", "se", "mac", "SE", "", 1 },
	{ "Finnish-PC", "fi_FI", "", "fi", "kotoistus", "FI", "FI", 1 },
	{ "Finnish", "fi_FI", "Mac", "fi", "mac", "FI", "", 1 },
	{ "Faroese", "fo_FO", "", "fo", "basic", "FO", "FO", 1 },
	{ "Icelandic", "is_IS", "", "is", "basic", "IS", "IS", 1 },
	{ "Estonian", "et_EE", "", "ee", "basic", "EE", "EE", 1 },
	{ "Latvian", "lv_LV", "", "lv", "basic", "LV", "LV", 1 },
	{ "Lithuanian", "lt_LT", "", "lt", "basic", "LT", "LT", 1 },
	{ "Polish", "pl_PL", "", "pl", "basic", "PL", "PL", 1 },
	{ "Polish-QWERTZ", "pl_PL", "QWERTZ", "pl", "qwertz", "PL", "", 1 },
	{ "Czech", "cs_CZ", "", "cz", "basic", "CZ", "CZ", 1 },
	{ "Czech-QWERTY", "cs_CZ", "QWERTY", "cz", "qwerty", "CZ", "", 1 },
	{ "Slovak", "sk_SK", "", "sk", "basic", "SK", "SK", 1 },
	{ "Slovak-QWERTY", "sk_SK", "QWERTY", "sk", "qwerty", "SK", "", 1 },
	{ "Hungarian", "hu_HU", "", "hu", "basic", "HU", "HU", 1 },
	{ "Romanian", "ro_RO", "", "ro", "basic", "RO", "RO MD", 1 },
	{ "Croatian", "hr_HR", "", "hr", "basic", "HR", "HR", 1 },
	{ "Slovenian", "sl_SI", "", "si", "basic", "SI", "SI", 1 },
	{ "Bosnian", "bs_BA", "", "ba", "basic", "BA", "BA", 1 },
	{ "SerbianLatin", "sr_Latn_RS", "", "rs", "latin", "SR", "", 1 },
	{ "Albanian", "sq_AL", "", "al", "basic", "AL", "AL XK", 1 },
	{ "Maltese", "mt_MT", "", "mt", "basic", "MT", "MT", 1 },
	{ "TurkishQ", "tr_TR", "Q", "tr", "basic", "TR", "TR CY", 1 },
	{ "TurkishF", "tr_TR", "F", "tr", "f", "TR", "", 1 },
	{ "Azerbaijani", "az_AZ", "", "az", "latin", "AZ", "AZ", 1 },
	{ "Vietnamese", "vi_VN", "", "vn", "basic", "VI", "VN", 1 },
	{ "Japanese", "ja_JP", "", "jp", "106", "JP", "JP", 1 },
	{ "Greek", "el_GR", "", "gr", "basic", "GR", "GR", 0 },
	{ "Russian", "ru_RU", "", "ru", "winkeys", "RU", "RU", 0 },
	{ "Russian-Phonetic", "ru_RU", "QWERTY", "ru", "phonetic", "RU", "", 0 },
	{ "Ukrainian", "uk_UA", "", "ua", "unicode", "UA", "UA", 0 },
	{ "Belarusian", "be_BY", "", "by", "basic", "BY", "BY", 0 },
	{ "Bulgarian", "bg_BG", "", "bg", "bds", "BG", "BG", 0 },
	{ "Bulgarian-Phonetic", "bg_BG", "QWERTY", "bg", "phonetic", "BG", "", 0 },
	{ "Serbian", "sr_RS", "", "rs", "basic", "RS", "RS ME", 0 },
	{ "Macedonian", "mk_MK", "", "mk", "basic", "MK", "MK", 0 },
	{ "Kazakh", "kk_KZ", "", "kz", "basic", "KZ", "KZ KG", 0 },
	{ "Georgian", "ka_GE", "", "ge", "basic", "GE", "GE", 0 },
	{ "Armenian", "hy_AM", "", "am", "basic", "AM", "AM", 0 },
	{ "Hebrew", "he_IL", "", "il", "basic", "IL", "IL", 0 },
	{ "Arabic", "ar_001", "", "ara", "basic", "AR", "AE BH DZ EG IQ JO KW LB LY MA OM PS QA SA SD SY TN YE", 0 },
	{ "Persian", "fa_IR", "", "ir", "pes", "FA", "IR AF", 0 },
	{ "Hindi", "hi_IN", "", "in", "deva", "HI", "", 0 },
	{ "Thai", "th_TH", "", "th", "basic", "TH", "TH", 0 },
};
#define CL_KEYBOARD_COUNT (int)(sizeof(cl_keyboards) / sizeof(cl_keyboards[0]))

static inline uint64_t
cl_keyboard_hash(const char *id)
{
	uint64_t h = 0xcbf29ce484222325ull;

	while (*id)
		h = (h ^ (unsigned char)*id++) * 0x100000001b3ull;
	return h;
}

// bit 0 of the notify state is no part of the hash: it says that there is another keyboard to switch to
static inline const struct cl_keyboard *
cl_keyboard_with_hash(uint64_t hash)
{
	for (int i = 0; i < CL_KEYBOARD_COUNT; i++)
		if ((cl_keyboard_hash(cl_keyboards[i].id) | 1) == (hash | 1))
			return &cl_keyboards[i];
	return 0;
}

static inline const struct cl_keyboard *
cl_keyboard_with_id(const char *id)
{
	return cl_keyboard_with_hash(cl_keyboard_hash(id));
}

// the usual keyboard for a language ("fr", "pt-BR") in a region ("CH"): the region's own if it fits the language, else another of the
// language in that region, else the region's own, else the language's
static inline const struct cl_keyboard *
cl_keyboard_suggest(const char *language, const char *region)
{
	const struct cl_keyboard *regional = 0, *lang = 0;

	for (int i = 0; i < CL_KEYBOARD_COUNT; i++) {
		const struct cl_keyboard *k = &cl_keyboards[i];
		const char *cut = strrchr(k->locale, '_'), *r = strstr(k->regions, region);
		int speaks = strncmp(k->locale, language, 2) == 0;

		if (strlen(region) != 2)
			r = 0;
		if (r && r > k->regions && r[-1] == '!')
			return k;
		if (r && !regional)
			regional = k;
		if (speaks && strcmp(cut + 1, region) == 0)
			return k;
		if (speaks && !lang)
			lang = k;
	}
	return regional ? regional : lang ? lang : &cl_keyboards[0];
}
#endif
