#import "Explorer.h"
#import <signal.h>
NSArray<Process *> *live;
NSDictionary<NSNumber *,Process *> *byID;
int monitorMode,failures;
NSString *requested;
static int lockfd=-1,rounds;
static NSString *const eventName=@"com.fire17.LoveMenus.openMonitor";
static NSDictionary *network;
static double netAt,refreshHistory;
void LMNetworkCounters(NSDictionary *d){if(monitorMode){network=d;netAt=NSProcessInfo.processInfo.systemUptime;}}
void LMShowMonitor(int pid){
 NSTask *p=[NSTask new];p.executableURL=NSBundle.mainBundle.executableURL;
 p.arguments=@[@"--monitor",F(@"%d",pid)];
 if(![p launchAndReturnError:NULL])NSBeep();
}
static BOOL accessRow(Process *p,int pid,double stamp){
 struct proc_taskallinfo a={};
 int size=proc_pidinfo(pid,PROC_PIDTASKALLINFO,0,&a,sizeof a);
 if(size!=sizeof a&&proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&a.pbsd,sizeof a.pbsd)!=sizeof a.pbsd)return NO;
 struct rusage_info_v4 r={};
 BOOL has=proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t *)&r)==0;
 struct proc_bsdinfo b=a.pbsd;struct proc_taskinfo t=a.ptinfo;
 NSString *path=LMPath(pid),*job=LMJob(pid,path);
 double start=b.pbi_start_tvsec+1e-6*b.pbi_start_tvusec;
 BOOL reuse=p->pid==pid&&p->birth==r.ri_proc_start_abstime&&p->born==start&&[p->path isEqual:path]&&[p->job isEqual:job]&&has;
 if(p->pid&&!reuse)return NO; // Never repurpose an object held by the inspector or Spark.
 p->interval=reuse?stamp-p->stamp:0;
 p->stamp=stamp;
 p->previous[0]=p->cpuSeconds;p->previous[1]=p->readTotal;p->previous[2]=p->writeTotal;p->previous[3]=p->wakeTotal;
 p->pid=pid;p->ppid=b.pbi_ppid;p->pgid=b.pbi_pgid;p->uid=b.pbi_uid;p->nice=b.pbi_nice;
 p->birth=r.ri_proc_start_abstime;p->born=start;
 p->readable=has;p->threads=t.pti_threadnum;p->priority=t.pti_priority;p->virt=t.pti_virtual_size;
 p->fds=b.pbi_nfiles;p->csw=t.pti_csw;p->faults=t.pti_faults;
 p->status=b.pbi_status==SRUN?@"Running":b.pbi_status==SSLEEP?@"Waiting":b.pbi_status==SSTOP?@"Stopped":b.pbi_status==SZOMB?@"Zombie":@"Other";
 p->user=LMOwner(p->uid);
 p->name=path.length?path.lastPathComponent:LMName(pid);p->path=path;p->job=job;
 p->cwd=LMInterpreted(path)?LMCwd(pid):@"";
 p->canGroup=path.length&&(!LMInterpreted(path)||p->cwd.length);
 NSString *key=LMKey(path,job,p->cwd);
 p->identity=F(@"%d:%llu:%.6f:%@",pid,p->birth,start,key?:p->name);
 p->key=p->canGroup?key:p->identity;
 if(!reuse){
  p->streak=0;p->samples=p->points=0;p->high=p->avg=p->baseMem=0;p->first=time(NULL);
  memset(p->trail,0,sizeof p->trail);
 }
 if(!reuse||p->samples==0||!p->known||history.count==0){
  NSArray *base=LMBaseline(p);
  p->known=base!=nil;
  if(base)p->first=[base[0] doubleValue];
 }
 static mach_timebase_info_data_t tb;
 if(!tb.denom)mach_timebase_info(&tb);
 double scale=1e-9*tb.numer/tb.denom;
 p->mem=r.ri_phys_footprint;p->peak=r.ri_lifetime_max_phys_footprint;p->resident=r.ri_resident_size;
 p->userSeconds=r.ri_user_time*scale;p->cpuSeconds=(r.ri_user_time+r.ri_system_time)*scale;
 p->readTotal=r.ri_diskio_bytesread;p->writeTotal=r.ri_diskio_byteswritten;p->wakeTotal=r.ri_interrupt_wkups+r.ri_pkg_idle_wkups;
 NSArray *net=network[@(pid)];p->hasNet=net&&stamp-netAt<8&&reuse;
 p->rx=p->hasNet?[net[0] doubleValue]:0;p->tx=p->hasNet?[net[1] doubleValue]:0;
 p->active=YES;
 return YES;
}
uint64_t explorer_collect(void){
 double stamp=NSProcessInfo.processInfo.systemUptime;
 if(stamp>refreshHistory&&monitorMode!=3){LMHistory();refreshHistory=stamp+60;}
 int cap=proc_listallpids(NULL,0)+256;if(cap<256||cap>200000)return 0;
 NSMutableData *buf=[NSMutableData dataWithLength:cap*sizeof(int)];
 int *ids=buf.mutableBytes;
 int count=MIN(cap,proc_listallpids(ids,(int)buf.length));
 NSMutableArray *all=[NSMutableArray arrayWithCapacity:MAX(count,1)];
 NSMutableDictionary *index=[NSMutableDictionary dictionaryWithCapacity:MAX(count,1)];
 for(Process *p in live)p->active=NO;
 for(int i=0;i<count;i++)@autoreleasepool{
  int pid=ids[i];if(pid<1||(monitorMode==2&&pid!=requested.intValue))continue;
  NSNumber *k=@(pid);
  Process *p=byID[k]?:[Process new];
  if(!accessRow(p,pid,stamp)){if(!p->pid)continue;p=[Process new];if(!accessRow(p,pid,stamp))continue;}
  [all addObject:p];index[k]=p;
 }
 NSMutableDictionary *first=[NSMutableDictionary new];NSMutableSet *duplicates=[NSMutableSet new];
 for(Process *p in all){
  NSString *title=p->job.length?p->job.lastPathComponent:p->name;
  if(!first[title])first[title]=p->key;else if(![first[title] isEqual:p->key])[duplicates addObject:title];
 }
 for(Process *p in all){
  NSString *title=p->job.length?p->job.lastPathComponent:p->name;
  p->badge=@"";
  if([duplicates containsObject:title]){
   NSString *dir=p->cwd.length?p->cwd:p->path.stringByDeletingLastPathComponent;
   p->badge=dir.length?dir.lastPathComponent:@"?";
  }
 }
 live=all;byID=index;return live.count;
}
double explorer_field(uint64_t i,uint64_t k){
 Process *p=live[i];
 switch(k){
  case 0:return p->interval;
  case 1:return p->cpuSeconds;case 2:return p->previous[0];
  case 3:return p->readTotal;case 4:return p->previous[1];
  case 5:return p->writeTotal;case 6:return p->previous[2];
  case 7:return p->wakeTotal;case 8:return p->previous[3];
  case 9:return p->avg;case 10:return p->mem/1048576.;case 11:return p->baseMem/1048576.;
  case 12:return p->streak;case 13:return p->samples;case 14:return time(NULL)-p->first;
 }
 return 0;
}
void explorer_update(uint64_t i,double cpu,double rd,double wr,double wake,uint64_t state){
 Process *p=live[i];p->cpu=cpu;p->rd=rd;p->wr=wr;p->wake=wake;p->state=state;
 if(!p->readable||p->interval<=0||p->interval>60){p->streak=0;return;}
 p->high=MAX(p->high,cpu);p->streak=cpu>=80?p->streak+1:0;
 p->samples++;double blend=1./MIN(p->samples,60);
 p->avg+=(cpu-p->avg)*blend;p->baseMem+=(p->mem-p->baseMem)*blend;
 p->trail[p->points++%HISTORY]=(LMPoint){cpu,p->mem,rd+wr,p->rx+p->tx,wake,time(NULL)};
}
uint64_t explorer_boot(uint64_t mode,const char *arg,size_t n){
 monitorMode=(int)mode;
 requested=[[NSString alloc] initWithBytes:arg length:n encoding:NSUTF8StringEncoding]?:@"";
 testMode=mode!=1;D=[NSMutableDictionary new];
 if(mode==2&&requested.intValue<=0){fprintf(stderr,"Expected --inspect PID\n");return 2;}
 if(mode==2||mode==4)return 0;
 [NSApplication sharedApplication];
 if(mode==1){
  lockfd=open([[folder() stringByAppendingPathComponent:@"monitor.lock"] fileSystemRepresentation],O_CREAT|O_RDWR|O_NOFOLLOW,0600);
  if(lockfd<0)return 2;
  if(flock(lockfd,LOCK_EX|LOCK_NB)){
   [NSDistributedNotificationCenter.defaultCenter postNotificationName:eventName object:requested userInfo:nil deliverImmediately:YES];return 1;
  }
  [NSDistributedNotificationCenter.defaultCenter addObserverForName:eventName object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
    if([note.object isKindOfClass:NSString.class])requested=F(@"%d",[note.object intValue]);
    [NSApp activateIgnoringOtherApps:YES];[NSApp.windows.firstObject makeKeyAndOrderFront:nil];
  }];
 }
 [NSApp setActivationPolicy:mode==1?NSApplicationActivationPolicyRegular:NSApplicationActivationPolicyAccessory];
 [NSApp finishLaunching];LMStartView();
 return 0;
}
void explorer_draw(const double *v,size_t len,const double *cores,size_t n){
 rounds++;
 if(monitorMode==4||monitorMode==2){
  if(rounds==2){
   if(monitorMode==4){
    NSMutableArray *rows=[NSMutableArray new];for(Process *p in live)[rows addObject:LMReport(p,NO)];
    puts(LMJSON(rows).UTF8String);
   }else{
    Process *p=byID[@(requested.intValue)];
    if(!p||!p->interval){failures++;puts("{\"error\":\"gone, inaccessible or changed identity\"}");}
    else {LMServices();puts(LMJSON(LMReport(p,YES)).UTF8String);}
   }
  }
  return;
 }
 if(len>=20)LMRender(v,cores,n);
}
uint64_t explorer_poll(void){
 @autoreleasepool {
  if(monitorMode==2||monitorMode==4){if(rounds>=2)return 0;usleep(450000);return 1;}
  return LMPoll();
 }
}
void explorer_expand(bool allowed){LMMore(allowed);}
uint64_t explorer_end(void){
 if(monitorMode==3||monitorMode==5){
  if(monitorMode==3){
   if(!LMTestLists()||!LMHistoryTest()||!LMTestSpark())failures++;
  }
  fprintf(stderr,"samples=%d processes=%lu footprint=%.2f peak=%.2f failures=%d\n",rounds,(unsigned long)live.count,lm_footprint(false)/1048576.,lm_footprint(true)/1048576.,failures);
  if(!lm_footprint(true)||lm_footprint(true)>100663296)failures++;
 }
 LMCancelJobs();
 if(lockfd>=0)close(lockfd);
 return failures;
}
