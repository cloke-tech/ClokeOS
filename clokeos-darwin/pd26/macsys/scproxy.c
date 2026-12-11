/* SCDynamicStoreCopyProxies für Programme, die es aus SystemConfiguration erwarten (git-remote-https, curl).
 * PureDarwin 26.5s SystemConfiguration hat die Funktion nicht; git-remote-https bricht beim Laden ab.
 * Antwort: leeres Wörterbuch, also keine Proxys (wie ein Mac ohne Proxy-Einstellung). */
#include <CoreFoundation/CoreFoundation.h>

CFDictionaryRef SCDynamicStoreCopyProxies(void *store) {
  (void)store;
  return CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}
