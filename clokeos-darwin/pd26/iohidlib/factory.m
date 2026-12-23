// Einstieg von IOHIDLib.plugin wie Apples IOHIDLibFactory.mm, ohne USV (IOUPSPlugIn) und FastPath: dafür fehlen PureDarwins
// IOKit die Gegenstücke.
#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDDevicePlugIn.h>
#include <unistd.h>
#import <objc/runtime.h>
#import "IOHIDDeviceClass.h"
#import "IOHIDObsoleteDeviceClass.h"

__attribute__((visibility("default"))) void *IOHIDLibFactory(CFAllocatorRef allocator, CFUUIDRef typeID)
{
	(void)allocator;
	IOCFPlugInInterface **interface = NULL;
	if (CFEqual(typeID, kIOHIDDeviceUserClientTypeID))
		[[[IOHIDObsoleteDeviceClass alloc] init] queryInterface:CFUUIDGetUUIDBytes(kIOHIDDeviceInterfaceID) outInterface:(LPVOID *)&interface];
	else if (CFEqual(typeID, kIOHIDDeviceTypeID))
		[[[IOHIDDeviceClass alloc] init] queryInterface:CFUUIDGetUUIDBytes(kIOHIDDeviceDeviceInterfaceID) outInterface:(LPVOID *)&interface];
	return interface;
}

// Nutzungsstatistik der Warteschlangen: PureDarwins IOKit hat sie nicht, IOHIDQueueClass will nur irgendein Objekt
CFTypeRef IOHIDAnalyticsHistogramEventCreate(CFStringRef n, CFDictionaryRef d, CFStringRef e, const void *c, CFIndex k) { return CFRetain(kCFNull); }
void IOHIDAnalyticsEventActivate(CFTypeRef e) {}
void IOHIDAnalyticsEventCancel(CFTypeRef e) {}
void IOHIDAnalyticsHistogramEventSetIntegerValue(CFTypeRef e, uint64_t v) {}

// Tastaturen mitlesen fragt unter macOS nach (TCC). PureDarwin kennt keine solche Abfrage: nur root bekommt sie. Gamepads sind nicht betroffen
bool IOHIDRequestAccess(uint32_t type) { return geteuid() == 0; }

// PureDarwins Foundation (Stand 4edd63a) kennt filterUsingPredicate: nur an NSMutableArray, veränderliche Felder
// haben dort aber die Klasse NSArray. Das Plugin sucht damit Elemente aus
static void filterUsingPredicate(NSMutableArray *a, SEL sel, NSPredicate *p)
{
	for (NSUInteger i = a.count; i-- > 0;) if (![p evaluateWithObject:a[i]]) [a removeObjectAtIndex:i];
}
__attribute__((constructor)) static void fill_gaps(void)
{
	class_addMethod([NSArray class], @selector(filterUsingPredicate:), (IMP)filterUsingPredicate, "v@:@");
}
