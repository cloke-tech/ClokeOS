/* Die Schreibweise eines Pfads, die es auf der Platte wirklich gibt.
 *
 * Ein Umlaut kann in einem Namen zusammengesetzt stehen (ä) oder zerlegt (a und ¨). Apples Dateisysteme halten beides für gleich, ext4
 * unterscheidet es, und unterwegs ändert sich die Form: NSURL, NSTask und die Ausgabe von hdiutil zerlegen. Wer einen Pfad von dort
 * bekommt, fragt hier nach. Jeder Teil des Pfads wird für sich gesucht; gibt es ihn in keiner Form, kommt der Pfad unverändert zurück.
 *
 * Header-only, mit und ohne ARC. */
#pragma once
#import <Foundation/Foundation.h>
#include <sys/stat.h>

static inline NSString *ClokeExistingPath(NSString *path)
{
    struct stat st;
    NSString *found = [path hasPrefix:@"/"] ? @"/" : @"";

    if ([path length] == 0 || lstat([path UTF8String], &st) == 0)
        return path;
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        NSString *next = nil;

        if ([part length] == 0)
            continue;
        for (NSString *form in @[ part, [part precomposedStringWithCanonicalMapping], [part decomposedStringWithCanonicalMapping] ]) {
            NSString *full = [found length] == 0 || [found hasSuffix:@"/"] ? [found stringByAppendingString:form]
                                                                          : [NSString stringWithFormat:@"%@/%@", found, form];
            if (lstat([full UTF8String], &st) == 0) {
                next = full;
                break;
            }
        }
        if (next == nil)
            return path;
        found = next;
    }
    return found;
}
