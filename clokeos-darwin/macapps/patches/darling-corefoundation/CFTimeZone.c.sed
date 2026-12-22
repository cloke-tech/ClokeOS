# ClokeOS: /etc/localtime zeigt nach /var/db/timezone/zoneinfo/<Zone> (wie auf dem Mac); der Zonenname ist der Teil hinter "zoneinfo/".
s/^    ret = readlink\(TZZONELINK, linkbuf, sizeof\(linkbuf\)\);$/    ret = readlink(TZZONELINK, linkbuf, sizeof(linkbuf) - 1);/
s/^	if \(strncmp\(linkbuf, TZZONEINFO, sizeof\(TZZONEINFO\) - 1\) == 0\) \{$/	const char *clk_zi = strstr(linkbuf, "\/zoneinfo\/");\
	if (clk_zi) {\
	    name = CFStringCreateWithCString(kCFAllocatorSystemDefault, clk_zi + 10, kCFStringEncodingUTF8);\
	} else if (strncmp(linkbuf, TZZONEINFO, sizeof(TZZONEINFO) - 1) == 0) {/
