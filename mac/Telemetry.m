#import "Explorer.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <sys/mount.h>
#import <libproc.h>
#import <sys/sysctl.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <net/route.h>
#import <net/if_dl.h>
#import <CoreWLAN/CoreWLAN.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <Network/Network.h>
static double getNum(const char *key){
  uint64_t v=0; size_t n=sizeof(v);sysctlbyname(key,&v,&n,NULL,0);return v;
}
static void processor(void) {
  natural_t n=0;processor_info_array_t info=NULL;mach_msg_type_number_t length=0;
  host_t host=mach_host_self();
  if(host_processor_info(host,PROCESSOR_CPU_LOAD_INFO,&n,&info,&length)==KERN_SUCCESS) {
    D[@"cores"]=@(n);
    for(unsigned i=0;i<n;i++){
      uint32_t *v=(uint32_t*)info+i*CPU_STATE_MAX;
      D[F(@"user%d",i)]=@((uint64_t)v[CPU_STATE_USER]+v[CPU_STATE_NICE]);
      D[F(@"sys%d",i)]=@(v[CPU_STATE_SYSTEM]);D[F(@"idle%d",i)]=@(v[CPU_STATE_IDLE]);
    }
    vm_deallocate(mach_task_self(),(vm_address_t)info,length*sizeof(integer_t));
  }
  double l[3]={};getloadavg(l,3);
  D[@"load"]=F(@"%.2f   %.2f   %.2f",l[0],l[1],l[2]);
  D[@"thermal"]=@[@"Nominal",@"Fair",@"Serious",@"Critical"][NSProcessInfo.processInfo.thermalState];
  D[@"thermalState"]=@(NSProcessInfo.processInfo.thermalState);
  vm_statistics64_data_t v={};mach_msg_type_number_t len=HOST_VM_INFO64_COUNT;
  if(!host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&v,&len)){
    double p=vm_kernel_page_size;
    D[@"active"]=@(v.active_count*p);D[@"wired"]=@(v.wire_count*p);
    D[@"inactive"]=@(v.inactive_count*p);D[@"compressed"]=@(v.compressor_page_count*p);
    D[@"purge"]=@(v.purgeable_count*p);D[@"cached"]=@(v.external_page_count*p);
    D[@"spec"]=@(v.speculative_count*p);D[@"anon"]=@(v.internal_page_count*p);
    D[@"swapin"]=@(v.swapins*p);D[@"swapout"]=@(v.swapouts*p);
  }
  mach_port_deallocate(mach_task_self(),host);
  struct xsw_usage swap={};size_t size=sizeof(swap);
  sysctlbyname("vm.swapusage",&swap,&size,NULL,0);
  D[@"swap"]=@(swap.xsu_used);D[@"swaptotal"]=@(swap.xsu_total);
  D[@"pressure"]=@(getNum("kern.memorystatus_vm_pressure_level"));
  D[@"memfree"]=@(getNum("kern.memorystatus_level"));
}
static void task(NSString *executable,NSArray *args,void (^finish)(NSData *));
static void devices(long detail) {
  static io_service_t gpu,bat;
  if(!gpu)gpu=serviceFor("AGXAccelerator");
  NSDictionary *stats=prop(gpu,@"PerformanceStatistics");
  D[@"gpu"]=stats[@"Device Utilization %"]?:@0;D[@"tiler"]=stats[@"Tiler Utilization %"]?:@0;
  D[@"renderer"]=stats[@"Renderer Utilization %"]?:@0;D[@"gmem"]=stats[@"In use system memory"]?:@0;
  if(!bat)bat=serviceFor("AppleSmartBattery");
  if(bat) {
    for(NSString *key in @[@"CurrentCapacity",@"Voltage",@"CycleCount",@"ExternalConnected",@"IsCharging",@"DesignCapacity",@"NominalChargeCapacity",@"AppleRawCurrentCapacity",@"TimeRemaining",@"Temperature",@"AdapterDetails",@"InstantAmperage"]){
      D[key]=prop(bat,key)?:@0;
    }
    D[@"amps"]=@([D[@"InstantAmperage"] intValue]/1000.0);
    NSDictionary *ad=D[@"AdapterDetails"];
    D[@"adapter"]=[ad isKindOfClass:NSDictionary.class]?ad[@"Watts"]?:@0:@0;
    [D removeObjectForKey:@"AdapterDetails"];
    D[@"lowpower"]=@(NSProcessInfo.processInfo.lowPowerModeEnabled);
  }
  if(detail!=6)return;
  static double last;
  if(NSProcessInfo.processInfo.systemUptime-last<15)return;
  last=NSProcessInfo.processInfo.systemUptime;
  NSMutableDictionary *peripherals=[NSMutableDictionary new];
  for(NSString *type in @[@"AppleDeviceManagementHIDEventService",@"AppleBluetoothHIDKeyboard",@"BNBTrackpadDevice",@"BNBMouseDevice",@"IOBluetoothDevice",@"AppleHSBluetoothDevice"]){
    io_iterator_t dev;
    if(IOServiceGetMatchingServices(0,IOServiceMatching(type.UTF8String),&dev))continue;
    io_service_t s;
    while((s=IOIteratorNext(dev))){
      NSString *name=prop(s,@"Product")?:prop(s,@"Name");
      if([name isKindOfClass:NSString.class]){
        for(NSString *key in @[@"BatteryPercent",@"BatteryPercentLeft",@"BatteryPercentRight",@"BatteryPercentCase"]){
          NSNumber *pct=prop(s,key);
          if([pct isKindOfClass:NSNumber.class] && pct.intValue>=0 && pct.intValue<=100){
            NSString *suffix=[key substringFromIndex:14];
            peripherals[F(@"%@ %@",name,suffix)]=pct;
          }
        }
      }
      IOObjectRelease(s);
    }
    IOObjectRelease(dev);
  }
  if(!testMode)task(@"/usr/sbin/system_profiler",@[@"SPBluetoothDataType",@"-json",@"-detailLevel",@"mini"],^(NSData *data){
    NSDictionary *json=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    NSArray *devices=[json[@"SPBluetoothDataType"] firstObject][@"device_connected"];
    for(NSDictionary *record in devices){
      for(NSString *name in record){
        NSDictionary *fields=record[name];
        if(![fields isKindOfClass:NSDictionary.class])continue;
        for(NSString *key in fields){
          if(![key containsString:@"batteryLevel"]&&![key containsString:@"batteryPercent"])continue;
          NSString *what=[key lowercaseString];
          NSString *suffix=[what containsString:@"case"]?@"Case":[what containsString:@"left"]?@"Left":[what containsString:@"right"]?@"Right":@"";
          NSString *value=[fields[key] description];
          if([value containsString:@"%"] && value.intValue<=100)peripherals[F(@"%@ %@",name,suffix)]=@(value.intValue);
        }
      }
    }
    int i=0;
    for(NSString *device in peripherals){D[F(@"bt%d",i)]=device;D[F(@"level%d",i++)]=peripherals[device];}
    D[@"btcount"]=@(i);
  });
  int i=0;
  for(NSString *device in peripherals){D[F(@"bt%d",i)]=device;D[F(@"level%d",i++)]=peripherals[device];}
  D[@"btcount"]=@(i);
}
static void task(NSString *executable,NSArray *args,void (^finish)(NSData *)) {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
    @autoreleasepool {
      NSTask *p=[NSTask new];p.executableURL=[NSURL fileURLWithPath:executable];p.arguments=args;
      NSPipe *pipe=[NSPipe pipe];p.standardOutput=pipe;p.standardError=NSFileHandle.fileHandleWithNullDevice;
      NSData *result=nil;
      if([p launchAndReturnError:NULL]){
        result=[pipe.fileHandleForReading readDataToEndOfFile];[p waitUntilExit];
        if(p.terminationStatus!=0)result=nil;
      }
      dispatch_async(dispatch_get_main_queue(),^{finish(result);});
    }
  });
}
static void storage(long detail){
  struct statfs fs;
  if(!statfs("/System/Volumes/Data",&fs)){
    D[@"capacity"]=@((double)fs.f_blocks*fs.f_bsize);
    D[@"available"]=@((double)fs.f_bavail*fs.f_bsize);
  }
  io_iterator_t disks;double rd=0,wr=0;
  if(!IOServiceGetMatchingServices(0,IOServiceMatching("IOBlockStorageDriver"),&disks)){
    io_service_t disk;
    while((disk=IOIteratorNext(disks))){
      NSDictionary *values=prop(disk,@"Statistics");
      rd+=[values[@"Bytes (Read)"] doubleValue];wr+=[values[@"Bytes (Write)"] doubleValue];
      IOObjectRelease(disk);
    }
    IOObjectRelease(disks);
  }
  D[@"reads"]=@(rd);D[@"writes"]=@(wr);
  if(detail!=3)return;
  static double last,smart;
  double t=NSProcessInfo.processInfo.systemUptime;
  if(t-last>10){
    last=t;
    NSArray *keys=@[NSURLVolumeLocalizedNameKey,NSURLVolumeTotalCapacityKey,NSURLVolumeAvailableCapacityKey,NSURLVolumeIsLocalKey];
    NSArray *urls=[NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:keys options:NSVolumeEnumerationSkipHiddenVolumes];
    int i=0;
    for(NSURL *url in urls){
      NSDictionary *v=[url resourceValuesForKeys:keys error:nil];
      if(![v[NSURLVolumeIsLocalKey] boolValue])continue;
      if([url.path isEqual:@"/"]){D[@"rootName"]=v[NSURLVolumeLocalizedNameKey];continue;}
      if(!v[NSURLVolumeTotalCapacityKey])continue;
      D[F(@"disk%d",i)]=v[NSURLVolumeLocalizedNameKey];D[F(@"total%d",i)]=v[NSURLVolumeTotalCapacityKey];D[F(@"free%d",i)]=v[NSURLVolumeAvailableCapacityKey];D[F(@"path%d",i++)]=url.path;
    }
    D[@"disks"]=@(i);
  }
  if(!smart || t-smart>300){
    smart=t;
    task(@"/usr/sbin/diskutil",@[@"info",@"-plist",@"disk0"],^(NSData *data){
      NSDictionary *plist=data?[NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil]:nil;
      D[@"smart"]=plist[@"SMARTStatus"]?:@"Unavailable";
      NSDictionary *attrs=plist[@"SMARTDeviceSpecificKeysMayVaryNotGuaranteed"];
      for(NSString *key in @[@"PERCENTAGE_USED",@"TEMPERATURE",@"POWER_ON_HOURS_0",@"MEDIA_ERRORS_0",@"AVAILABLE_SPARE"])D[key]=attrs[key];
    });
  }
}
static void interfaces(long detail) {
  int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0};size_t len=0;
  if(sysctl(mib,6,NULL,&len,NULL,0))return;
  NSMutableData *buf=[NSMutableData dataWithLength:len];
  char *raw=buf.mutableBytes;
  if(sysctl(mib,6,raw,&len,NULL,0))return;
  double tx=0,rx=0;
  NSMutableDictionary *ipv4=[NSMutableDictionary new],*ipv6=[NSMutableDictionary new];
  struct ifaddrs *list=NULL;
  if(!getifaddrs(&list)){
    for(struct ifaddrs *a=list;a;a=a->ifa_next){
      if(!a->ifa_addr || !(a->ifa_flags&IFF_UP) || a->ifa_flags&IFF_LOOPBACK)continue;
      char addr[INET6_ADDRSTRLEN];int f=a->ifa_addr->sa_family;
      if(f==AF_INET && inet_ntop(f,&((struct sockaddr_in *)a->ifa_addr)->sin_addr,addr,sizeof(addr)))ipv4[S(a->ifa_name)]=S(addr);
      if(f==AF_INET6 && inet_ntop(f,&((struct sockaddr_in6 *)a->ifa_addr)->sin6_addr,addr,sizeof(addr)) && strncmp(addr,"fe80:",5))ipv6[S(a->ifa_name)]=S(addr);
    }
    freeifaddrs(list);
  }
  int i=0;
  for(char *p=raw;p+sizeof(struct if_msghdr)<=raw+len;){
    struct if_msghdr2 *m=(void *)p;
    if(!m->ifm_msglen || p+m->ifm_msglen>raw+len)break;
    p+=m->ifm_msglen;if(m->ifm_type!=RTM_IFINFO2 || m->ifm_msglen<sizeof(*m))continue;
    char name[IF_NAMESIZE];if(!if_indextoname(m->ifm_index,name))continue;
    NSString *key=S(name);
    if([key hasPrefix:@"en"] || [key hasPrefix:@"pdp_ip"] || [key hasPrefix:@"ppp"]){
      tx+=m->ifm_data.ifi_obytes;rx+=m->ifm_data.ifi_ibytes;
    }
    if(!ipv4[key]&&!ipv6[key])continue;
    D[F(@"if%d",i)]=key;D[F(@"addr%d",i)]=ipv4[key]?:ipv6[key];D[F(@"v6%d",i)]=ipv6[key];
    D[F(@"out%d",i)]=@(m->ifm_data.ifi_obytes);D[F(@"in%d",i++)]=@(m->ifm_data.ifi_ibytes);
  }
  D[@"interfaces"]=@(i);D[@"sent"]=@(tx);D[@"received"]=@(rx);
  if(detail==4){
    static double last;
    double t=NSProcessInfo.processInfo.systemUptime;
    if(t-last>6){
      last=t;
      CWInterface *wifi=CWWiFiClient.sharedWiFiClient.interface;
      D[@"wifi"]=wifi.ssid?:wifi.interfaceName?:@"Wi-Fi";D[@"db"]=@(wifi.rssiValue);D[@"speed"]=@(wifi.transmitRate);
      NSDictionary *dns=CFBridgingRelease(SCDynamicStoreCopyValue(NULL,CFSTR("State:/Network/Global/DNS")));
      D[@"dns"]=[dns[@"ServerAddresses"] componentsJoinedByString:@", "];
      NSDictionary *route=CFBridgingRelease(SCDynamicStoreCopyValue(NULL,CFSTR("State:/Network/Global/IPv4")));
      D[@"router"]=route[@"Router"];
    }
  }
}
static void ranking(NSArray *rows,NSString *section,NSUInteger field){
  NSArray *sorted=[rows sortedArrayUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){return [b[field] compare:a[field]];}];
  int count=0;
  for(NSArray *r in sorted){
    if(count>=20 || [r[field] doubleValue]<=0)break;
    NSString *key=F(@"%@%d",section,count++);
    D[[key stringByAppendingString:@"name"]]=r[0];D[[key stringByAppendingString:@"pid"]]=r[1];
    D[[key stringByAppendingString:@"x"]]=r[field==6?4:field];
    D[[key stringByAppendingString:@"y"]]=r[field==6?5:field];
  }
  D[[section stringByAppendingString:@"count"]]=@(count);
}
static void traffic(void){
  static BOOL busy;
  static double last;
  static NSDictionary *prev;
  double t=NSProcessInfo.processInfo.systemUptime;
  if(busy || t-last<1.5)return;
  busy=YES;
  task(@"/usr/bin/nettop",@[@"-P",@"-L",@"1",@"-n",@"-x",@"-J",@"bytes_in,bytes_out"],^(NSData *data){
    busy=NO;
    NSString *output=data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
    NSMutableDictionary *net=[NSMutableDictionary new];
    NSMutableArray *rows=[NSMutableArray new];NSMutableDictionary *next=[NSMutableDictionary new];
    for(NSString *line in [output componentsSeparatedByString:@"\n"]){
      NSArray *p=[line componentsSeparatedByString:@","];
      if(p.count<3)continue;
      NSString *app=p[0]; NSRange dot=[app rangeOfString:@"." options:NSBackwardsSearch];
      if(dot.location==NSNotFound)continue;
      next[app]=p;
      NSArray *old=prev[app];if(!old || t-last>20)continue;
      double a=fmax(0,[p[1] doubleValue]-[old[1] doubleValue])/(t-last);
      double b=fmax(0,[p[2] doubleValue]-[old[2] doubleValue])/(t-last);
      int npid=[app substringFromIndex:dot.location+1].intValue;
      if(npid>0)net[@(npid)]=@[@(a),@(b),p[1],p[2]];
      if(a+b>0)[rows addObject:@[[app substringToIndex:dot.location],@([[app substringFromIndex:dot.location+1] intValue]),@0,@0,@(a),@(b),@(a+b)]];
    }
    LMNetworkCounters(net);ranking(rows,@"net",6);prev=next;last=t;
  });
}
// Keep counters in one packed buffer. Only the highest-ranked entries
// need display strings, Objective-C objects, and application icons.
typedef struct {
  int pid;
  uint64_t start,clock,read,write;
} Counters;
typedef struct { int pid; double key,x,y; } Ranked;
enum { TOP=20 };
static int byPid(const void *a,const void *b){
  int left=((const Counters *)a)->pid,right=((const Counters *)b)->pid;
  return (left>right)-(left<right);
}
static void offer(Ranked list[TOP],int pid,double key,double x,double y){
  if(key<=list[TOP-1].key)return;
  int i=TOP-1;
  while(i>0&&key>list[i-1].key){list[i]=list[i-1];i--;}
  list[i]=(Ranked){pid,key,x,y};
}
static void publish(Ranked list[TOP],NSString *group){
  int count=0;
  while(count<TOP && list[count].key>0){
    Ranked item=list[count];

    NSString *key=F(@"%@%d",group,count++);
    D[[key stringByAppendingString:@"name"]]=LMName(item.pid);
    D[[key stringByAppendingString:@"pid"]]=@(item.pid);
    D[[key stringByAppendingString:@"x"]]=@(item.x);
    D[[key stringByAppendingString:@"y"]]=@(item.y);
  }
  D[[group stringByAppendingString:@"count"]]=@(count);
}
static void processes(long detail) {
  static NSMutableData *previous,*spare,*pidData;
  static int n;
  static double last;
  double t=NSProcessInfo.processInfo.systemUptime,dt=t-last;
  if(dt<0.7 && detail<0)return;
  static long prior=-1;
  if(dt<0.7 && prior>=0)return;
  prior=detail;
  int cap=proc_listallpids(NULL,0)+128;
  if(cap<128||cap>100000)return;
  if(!pidData)pidData=[NSMutableData new];
  if(!spare)spare=[NSMutableData new];
  pidData.length=cap*sizeof(int);
  int *pids=pidData.mutableBytes;
  int count=MIN(cap,proc_listallpids(pids,(int)pidData.length));
  if(count<=0)return;
  last=t;
  spare.length=count*sizeof(Counters);
  Counters *next=spare.mutableBytes;
  const Counters *old=previous.bytes;
  mach_timebase_info_data_t base;mach_timebase_info(&base);
  const double scale=1e-7*base.numer/base.denom;
  Ranked cpu[TOP]={},mem[TOP]={},io[TOP]={};
  int written=0;BOOL record=n&&dt<30&&LMRecording(t);
  for(int i=0;i<count;i++){
    int pid=pids[i];if(pid<=0)continue;
    struct rusage_info_v2 r;
    if(proc_pid_rusage(pid,RUSAGE_INFO_V2,(rusage_info_t *)&r))continue;
    Counters now={pid,r.ri_proc_start_abstime,r.ri_user_time+r.ri_system_time,r.ri_diskio_bytesread,r.ri_diskio_byteswritten};
    next[written++]=now;
    if(detail<0&&!record)continue;
    offer(mem,pid,r.ri_phys_footprint,r.ri_phys_footprint,0);
    if(!n||dt>=30)continue;
    const Counters *p=bsearch(&now,old,n,sizeof(Counters),byPid);
    if(!p||p->start!=now.start)continue;
    double load=(now.clock>=p->clock?now.clock-p->clock:0)*scale/dt;
    if(record)LMRecord(pid,load,r.ri_phys_footprint,YES);
    if(detail<0)continue;
    double rd=(now.read>=p->read?now.read-p->read:0)/dt;
    double wr=(now.write>=p->write?now.write-p->write:0)/dt;
    offer(cpu,pid,load,load,0);offer(io,pid,rd+wr,rd,wr);
  }
  if(record)LMCommit();
  qsort(next,written,sizeof(Counters),byPid);
  NSMutableData *temp=previous;previous=spare;spare=temp;n=written;
  D[@"pids"]=@(n);
  if(detail>=0){publish(cpu,@"cpu");publish(mem,@"mem");publish(io,@"io");}
}
void openDetail(long detail) {
  if(detail>=1 && detail<=3)processes(detail);
  if(detail==4)traffic();
}
void sampleSystem(long detail){
  static dispatch_once_t once;
  dispatch_once(&once,^{
    char chip[256]={};size_t n=sizeof(chip);sysctlbyname("machdep.cpu.brand_string",chip,&n,NULL,0);D[@"model"]=S(chip);
    D[@"ram"]=@(NSProcessInfo.processInfo.physicalMemory); D[@"eff"]=@(getNum("hw.perflevel1.physicalcpu"));
    static nw_path_monitor_t path;path=nw_path_monitor_create();
    nw_path_monitor_set_queue(path,dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(path,^(nw_path_t p){D[@"online"]=@(nw_path_get_status(p)==nw_path_status_satisfied);});
    nw_path_monitor_start(path);
  });
  D[@"now"]=@(NSDate.date.timeIntervalSince1970);D[@"up"]=@(NSProcessInfo.processInfo.systemUptime);
  processor();devices(detail);storage(detail);interfaces(detail);sampleSilicon();
  if(detail>=1&&detail<=3)processes(detail);
  // Cache a baseline for the first process ranking, without polling all
  // processes at the meter frequency while menus are closed.
  static double baseline;
  if(detail==-1 && NSProcessInfo.processInfo.systemUptime-baseline>18){
    processes(-1);baseline=NSProcessInfo.processInfo.systemUptime;
  }
  if(detail==4)traffic();
}

void LMNetwork(void){traffic();}
