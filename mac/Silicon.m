// Read-only Apple Silicon adapter. No SMC write command or privilege escalation.
#import "Host.h"
#include <unistd.h>
typedef struct {
  uint32_t key;
  uint8_t version[6];
  struct { uint16_t v,len; uint32_t cpu,gpu,memory; } limits;
  struct { uint32_t size,type; uint8_t attr; } info;
  uint8_t result,status,op;
  uint32_t data;
  uint8_t bytes[32];
} SMC;
_Static_assert(sizeof(SMC)==80,"SMC ABI");
static io_connect_t port;
static BOOL ask(SMC in,SMC *out){
  size_t n=sizeof(*out);
  memset(out,0,n);
  return port && (in.op==9 || in.op==5) && IOConnectCallStructMethod(port,2,&in,sizeof(in),out,&n)==0 && !out->result;
}
static double readSMC(NSString *key) {
  if(key.length!=4 || !port)return NAN;
  const char *s=key.UTF8String;
  SMC in={.key=OSReadBigInt32(s,0),.op=9}, out;
  static NSMutableDictionary *sizes;
  if(!sizes)sizes=[NSMutableDictionary new];
  NSNumber *size=sizes[key];
  if(!size){
    BOOL ok=ask(in,&out);
    sizes[key]=size=@(ok?out.info.size:0);
  }
  in.info.size=size.intValue;
  if(!in.info.size || in.info.size>32)return NAN;
  in.op=5;
  if(!ask(in,&out))return NAN;
  if(in.info.size==1)return out.bytes[0];
  if(in.info.size==4){float f;memcpy(&f,out.bytes,4);return f;}
  return NAN;
}
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t);
extern void IOReportMergeChannels(CFMutableDictionaryRef,CFDictionaryRef,CFTypeRef);
extern CFTypeRef IOReportCreateSubscription(CFTypeRef,CFMutableDictionaryRef,CFMutableDictionaryRef*,uint64_t,CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(CFTypeRef,CFMutableDictionaryRef,CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef,CFDictionaryRef,CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef,int);
extern int IOReportStateGetCount(CFDictionaryRef);
extern int64_t IOReportStateGetResidency(CFDictionaryRef,int);
extern CFStringRef IOReportStateGetNameForIndex(CFDictionaryRef,int);
static CFTypeRef subscription;
static CFMutableDictionaryRef channels;
static CFDictionaryRef prev;
static NSArray *speeds;
static double last;
static void setup(void) {
  io_service_t chip=serviceFor("AppleSMC");
  if(chip){IOServiceOpen(chip,mach_task_self(),0,&port);IOObjectRelease(chip);}
  io_service_t pm=IOServiceGetMatchingService(0,IOServiceNameMatching("pmgr"));
  NSMutableArray *tables=[NSMutableArray new];
  for(NSString *key in @[@"voltage-states1-sram",@"voltage-states13-sram",@"voltage-states9"]){
    NSData *data=prop(pm,key);
    NSMutableArray *freq=[NSMutableArray new];
    const uint32_t *raw=data.bytes;
    for(NSUInteger i=0;i<data.length/8;i++) if(raw[i*2]) [freq addObject:@(raw[i*2]/1e6)];
    [tables addObject:freq];
  }
  speeds=tables;
  if(pm)IOObjectRelease(pm);
  for(NSArray *group in @[@[@"Energy Model"],@[@"CPU Stats",@"CPU Core Performance States"],@[@"GPU Stats",@"GPU Performance States"]]){
    CFDictionaryRef g=IOReportCopyChannelsInGroup((__bridge CFStringRef)group[0],group.count>1?(__bridge CFStringRef)group[1]:NULL,0,0,0);
    if(!g)continue;
    if(!channels) channels=CFDictionaryCreateMutableCopy(NULL,0,g);
    else IOReportMergeChannels(channels,g,NULL);
    CFRelease(g);
  }
  CFMutableDictionaryRef subscribed=NULL;
  if(channels)subscription=IOReportCreateSubscription(NULL,channels,&subscribed,0,NULL);
  if(subscribed){CFRelease(channels);channels=subscribed;}
}
static void report(void) {
  if(!subscription)return;
  CFDictionaryRef now=IOReportCreateSamples(subscription,channels,NULL);
  if(!now)return;
  double t=NSProcessInfo.processInfo.systemUptime,dt=t-last;
  last=t;
  NSDictionary *delta=prev?CFBridgingRelease(IOReportCreateSamplesDelta(prev,now,NULL)):nil;
  if(prev)CFRelease(prev);
  prev=now;
  if(!delta || dt<0.05)return;
  double total[3]={},sum[3]={};
  for(NSDictionary *item in delta[@"IOReportChannels"]){
    CFDictionaryRef row=(__bridge CFDictionaryRef)item;
    NSString *key=(__bridge NSString *)IOReportChannelGetChannelName(row);
    if(!key) continue;
    if([@[@"CPU Energy",@"GPU Energy",@"ANE Energy",@"DRAM Energy"] containsObject:key]){
      NSString *u=(__bridge NSString*)IOReportChannelGetUnitLabel(row);
      double div=[u isEqual:@"mJ"]?1e3:[u isEqual:@"uJ"]?1e6:[u isEqual:@"nJ"]?1e9:0;
      if(div)D[key]=@(IOReportSimpleGetIntegerValue(row,0)/div/dt);
      continue;
    }
    int g=[key hasPrefix:@"ECPU"]?0:[key hasPrefix:@"PCPU"]?1:[key isEqual:@"GPUPH"]?2:-1;
    if(g<0)continue;
    int n=IOReportStateGetCount(row),j=0;
    for(int i=0;i<n;i++){
      NSString *label=(__bridge NSString *)IOReportStateGetNameForIndex(row,i);
      if([@[@"OFF",@"DOWN",@"IDLE",@"SW_PARK"] containsObject:label?:@""])continue;
      double ticks=IOReportStateGetResidency(row,i);
      if(j<(int)[speeds[g] count] && ticks>0){sum[g]+=ticks*[speeds[g][j] doubleValue]; total[g]+=ticks;}
      j++;
    }
  }
  for(int g=0;g<3;g++) D[@[@"efreq",@"pfreq",@"gfreq"][g]]=total[g]>0?@(sum[g]/total[g]):@0;
}
void sampleSilicon(void){
  static dispatch_once_t once;
  dispatch_once(&once,^{setup();});
  report();
  NSArray *sets=@[@"Te04 Te05 Te06 Te0G Te0H Te0I Te0K Te0L Te0M Te0P Te0Q Te0R Te0S Te0T Te0U",
    @"Tp04 Tp05 Tp06 Tp0C Tp0D Tp0E Tp0K Tp0L Tp0M Tp0a Tp0b Tp0c Tp0g Tp0h Tp0i Tp0m Tp0n Tp0o Tp1E Tp1F Tp1G Tp1Q Tp1R Tp1S Tp0y Tp0z Tp10",
    @"Tg04 Tg05 Tg0C Tg0D Tg0K Tg0L Tg0S Tg0T Tg0a Tg0b Tg0i Tg0j Tg0q Tg0r Tg0y Tg0z Tg14 Tg15 Tg1C Tg1D Tg1K Tg1L Tg1S Tg1T"];
  int index=0;
  for(int g=0;g<3;g++){
    double sum=0,high=0;int count=0;
    for(NSString *key in [sets[g] componentsSeparatedByString:@" "]){
      double n=readSMC(key);
      if(n>10 && n<125 && n!=40){
        sum+=n;count++;high=fmax(high,n);
        D[F(@"probe%d",index)]=key;D[F(@"temp%d",index++)]=@(n);
      }
    }
    D[F(@"avg%d",g)]=count?@(sum/count):@0;
    D[F(@"max%d",g)]=@(high);
  }
  D[@"probes"]=@(index);
  for(NSString *key in @[@"FNum",@"F0Ac",@"F1Ac",@"F0Mn",@"F1Mn",@"F0Mx",@"F1Mx",@"PSTR",@"PHPC",@"PDTR",@"TW0P",@"Ts0P",@"Ts1P",@"TB0T",@"TH0x"]){
    double value=readSMC(key);
    if(isfinite(value))D[key]=@(value);
  }
}
