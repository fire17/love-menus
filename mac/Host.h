#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#include <stdint.h>
#define S(x) ([NSString stringWithUTF8String:(x)] ?: @"")
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
extern NSMutableDictionary *D;
extern BOOL testMode;
void postAction(NSInteger tag);
void sampleSilicon(void);
void sampleSystem(long detail);
void sampleExtras(long detail);
void actionExtra(long tag);
void closeHistory(void);
NSString *folder(void);
static inline id prop(io_registry_entry_t service, NSString *key) {
  if(!service)return nil;
  return CFBridgingRelease(IORegistryEntryCreateCFProperty(service,(__bridge CFStringRef)key,kCFAllocatorDefault,0));
}
static inline io_service_t serviceFor(const char *name){
  return IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching(name));
}
