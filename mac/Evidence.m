#import "Explorer.h"
#import <sys/stat.h>
static NSDictionary *services;
static NSData *runTool(NSString *exe,NSArray *args){
 NSTask *task=[NSTask new];task.executableURL=[NSURL fileURLWithPath:exe];task.arguments=args;
 NSPipe *pipe=[NSPipe pipe];task.standardOutput=pipe;task.standardError=NSFileHandle.fileHandleWithNullDevice;
 if(![task launchAndReturnError:NULL])return nil;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{if(task.running)[task terminate];});
 NSMutableData *data=[NSMutableData new];for(;;){
  NSData *chunk=pipe.fileHandleForReading.availableData;if(!chunk.length)break;
  if(data.length+chunk.length<256*1024)[data appendData:chunk];
 }
 [task waitUntilExit];return data;
}
static NSString *tool(NSString *exe,NSArray *args){
 NSData *data=runTool(exe,args);return data?([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]?:@""):@"";
}
void LMServices(void){
 NSMutableDictionary *found=[NSMutableDictionary new];
 for(NSString *line in [tool(@"/bin/launchctl",@[@"list"]) componentsSeparatedByString:@"\n"]){
  NSArray *c=[line componentsSeparatedByString:@"\t"];if(c.count!=3||[c[0] intValue]<=0)continue;
  NSString *label=c[2];if(!label.length||[label containsString:@"/"])continue;
  found[@([c[0] intValue])]=label;
 }
 services=found;
}
NSDictionary *LMServiceFor(int pid){
 NSString *label=services[@(pid)];if(!label)return @{};
 NSMutableDictionary *out=[@{@"label":label,@"source":@"launchctl list",@"pid":@(pid)} mutableCopy];
 for(NSString *dir in @[@"~/Library/LaunchAgents",@"/Library/LaunchAgents",@"/Library/LaunchDaemons",@"/System/Library/LaunchAgents",@"/System/Library/LaunchDaemons"]){
  NSString *path=[dir.stringByExpandingTildeInPath stringByAppendingPathComponent:[label stringByAppendingPathExtension:@"plist"]];
  NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:path];
  if(![d[@"Label"] isEqual:label])continue;
  out[@"plist"]=LMPathShort(path);
  for(NSString *field in @[@"RunAtLoad",@"KeepAlive",@"StartInterval"]){
   if(d[field])out[field]=[d[field] isKindOfClass:NSNumber.class]?d[field]:@"conditional";
  }
  break;
 }
 return out;
}
NSArray *LMAncestors(Process *p){
 NSMutableArray *anc=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
 int pid=p->ppid;double child=p->born;
 while(pid>0&&anc.count<16&&![seen containsObject:@(pid)]){
  [seen addObject:@(pid)];struct proc_bsdinfo b={};
  if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&b,sizeof b)!=sizeof b)break;
  double t=b.pbi_start_tvsec+1e-6*b.pbi_start_tvusec;
  if(t>child)break;
  [anc addObject:@{@"pid":@(pid),@"name":LMName(pid),@"started":@(t)}];
  pid=b.pbi_ppid;child=t;
 }
 return anc;
}
NSString *LMJSON(id d){
 NSData *data=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:NULL];
 return data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:@"{}";
}
static NSDictionary *baseline(Process *p){
 NSArray *b=LMBaseline(p);
 if(!b)return @{};
 return @{@"first_seen":b[0],@"last_seen":b[1],@"observations":b[2],@"mean_cpu_pct":b[3],@"mean_bytes":b[4],@"max_cpu_pct":b[5],@"max_bytes":b[6],@"over_80":b[7],@"days":b[8]};
}
static NSString *agentHint(NSArray *a){
 for(NSDictionary *item in a){
  NSString *n=[item[@"name"] lowercaseString];
  if([n containsString:@"codex"]||[n isEqual:@"claude"]||[n isEqual:@"cursor"]||[n isEqual:@"gemini"])return item[@"name"];
 }
 return @"";
}
NSDictionary *LMReport(Process *p,BOOL detailed){
 NSMutableDictionary *d=[@{@"pid":@(p->pid),@"ppid":@(p->ppid),@"name":p->name,@"exe":p->path,@"script":p->job,@"started":@(p->born),@"uid":@(p->uid),@"threads":@(p->threads),@"status":p->status,@"identity":p->identity,@"readable":@(p->readable),@"user":p->user} mutableCopy];
 if(p->readable)[d addEntriesFromDictionary:@{@"cpu_pct":@(round(10*p->cpu)/10),@"cpu_seconds":@(p->cpuSeconds),@"footprint_bytes":@(p->mem),@"peak_bytes":@(p->peak),@"resident_bytes":@(p->resident),@"read_Bps":@(round(p->rd)),@"write_Bps":@(round(p->wr)),@"interval_s":@(p->interval),@"wakeups_s":@(p->wake),@"signal":LMSignal(p->state)}];
 if(p->hasNet){d[@"in_Bps"]=@(p->rx);d[@"out_Bps"]=@(p->tx);}
 if(detailed){
  NSArray *chain=LMAncestors(p);
  d[@"cwd"]=LMCwd(p->pid);d[@"ancestors"]=chain;d[@"agent_ancestor"]=agentHint(chain);
  d[@"service"]=LMServiceFor(p->pid);d[@"family_history"]=baseline(p);d[@"pgid"]=@(p->pgid);
  d[@"session_peak_cpu"]=@(p->high);d[@"session_mean_cpu"]=@(p->avg);
  struct stat sb;
  if(p->path.length&&!stat(p->path.fileSystemRepresentation,&sb))d[@"file_birth"]=@(sb.st_birthtimespec.tv_sec);
 }
 return d;
}
NSDictionary *LMBrief(Process *p){
 // Explicit allowlist for a single approved investigation. No process list,
 // command line, user name, environment, file paths, message or session text.
 NSArray *chain=LMAncestors(p);
 NSMutableDictionary *d=[@{@"executable":p->name,@"script":p->job.lastPathComponent?:@"",@"uptime_s":@(MAX(0,time(NULL)-p->born)),@"threads":@(p->threads),@"agentAncestor":agentHint(chain),@"parent":chain.firstObject?chain.firstObject[@"name"]:@"unknown",@"signal":LMSignal(p->state),@"launchJob":@(LMServiceFor(p->pid).count>0),@"accessible":@(p->readable)} mutableCopy];
 if(p->readable)[d addEntriesFromDictionary:@{@"cpu_pct":@(round(p->cpu)),@"avg_cpu":@(round(p->avg)),@"peak_cpu":@(round(p->high)),@"samples":@(p->samples),@"MiB":@(round(p->mem/1048576)),@"peak_MiB":@(round(p->peak/1048576.)),@"read_Bps":@(round(p->rd)),@"write_Bps":@(round(p->wr)),@"wakeups_s":@(round(p->wake))}];
 NSArray *b=LMBaseline(p);if(b)d[@"family"]=@{@"days":b[8],@"samples":b[2],@"mean_CPU":@(round([b[3] doubleValue])),@"hot":b[7]};
 return d;
}
NSString *LMOrigin(Process *p){
 if(p->group)return F(@"%lu processes share the exact executable and launch context.\n\n%@\n%@\n%@\n\nExpand this row to inspect a single PID.",p->members.count,LMPathShort(p->path),p->job,LMPathShort(p->cwd));
 NSDictionary *d=LMReport(p,YES);
 NSMutableString *s=[NSMutableString stringWithFormat:@"EXECUTABLE\n%@\n",LMPathShort(p->path)];
 if(p->job.length)[s appendFormat:@"\nSCRIPT OR MODULE\n%@\n",LMPathShort(p->job)];
 [s appendFormat:@"\nCURRENT DIRECTORY\n%@\n\nFILE CREATED ON VOLUME\n%@\n\nSTARTED\n%@   ·   group %llu\n\nPARENT CHAIN\n",LMPathShort(d[@"cwd"]),LMDate([d[@"file_birth"] doubleValue]),LMDate(p->born),p->pgid];
 for(NSDictionary *a in d[@"ancestors"])[s appendFormat:@"↳ %@   ·   %@\n",a[@"name"],a[@"pid"]];
 if(![d[@"ancestors"] count])[s appendString:@"Parent unavailable or exited.\n"];
 NSString *agent=d[@"agent_ancestor"];
 [s appendFormat:@"\nAGENT EVIDENCE\n%@\n",agent.length?F(@"%@ is an ancestor. No specific chat is proven.",agent):@"No direct agent ancestor observed."];
 NSDictionary *svc=d[@"service"];
 [s appendString:@"\nLOGIN & RESTART\n"];
 if(svc.count){
  [s appendFormat:@"%@\n%@\n",svc[@"label"],svc[@"plist"]?:@"No matching plist found"];
  for(NSString *key in @[@"RunAtLoad",@"KeepAlive",@"StartInterval"])if(svc[key])[s appendFormat:@"%@  %@\n",key,svc[key]];
 }else [s appendString:@"No PID match in this login session. A parent of 1 alone does not prove login startup."];
 return s;
}
NSString *LMInfo(Process *p,int tab){
 if(tab==1)return LMOrigin(p);
 double now=time(NULL);
 NSMutableString *s=[NSMutableString new];
 if(!p->group)[s appendFormat:@"%@  ·  %@  ·  PID %d\nStarted %@ ago\n",p->user,p->status,p->pid,LMAge(now-p->born)];
 else [s appendFormat:@"%lu instances  ·  combined values\n",p->members.count];
 if(p->job.length)[s appendFormat:@"\n%@\n",LMPathShort(p->job)];
 if(!p->readable)[s appendString:@"\nSome counters require additional access.\n"];
 else [s appendFormat:@"\nCPU   %.1f%%     ·     %d threads\nCPU time   %@  (user %@)\nFootprint    %@\nResident     %@\nVirtual         %@\nWakeups    %.1f/s\nRead            %@/s  ·  %@ total\nWritten      %@/s  ·  %@ total\nNetwork    %@\n",p->cpu,p->threads,LMAge(p->cpuSeconds),LMAge(p->userSeconds),LMSize(p->mem),LMSize(p->resident),LMSize(p->virt),p->wake,LMSize(p->rd),LMSize(p->readTotal),LMSize(p->wr),LMSize(p->writeTotal),p->hasNet?F(@"↓ %@/s   ↑ %@/s",LMSize(p->rx),LMSize(p->tx)):@"Open Network to measure"];
 if(!p->group)[s appendFormat:@"\nPeak footprint    %@\nPriority   %d   ·   nice  %d\nFaults    %d   ·   switches  %d\nCPU peak here    %.1f%%\n",LMSize(p->peak),p->priority,p->nice,p->faults,p->csw,p->high];
 NSArray *b=LMBaseline(p);
 [s appendString:@"\n14-DAY FAMILY HISTORY\n"];
 if(b)[s appendFormat:@"First seen   %@\n%@ readings on %@ days\nMean   %.1f%% CPU   ·   %@\nPeak    %.1f%% CPU   ·   %@\n%@ readings at ≥80%% of one core\n",LMDate([b[0] doubleValue]),b[2],b[8],[b[3] doubleValue],LMSize([b[4] doubleValue]),[b[5] doubleValue],LMSize([b[6] doubleValue]),b[7]];
 else [s appendString:@"No saved readings for this identity yet.\n"];
 [s appendFormat:@"\n%@",LMPathShort(p->path)];return s;
}
NSString *LMAnswer(Process *p,NSString *q){
 NSString *k=q.lowercaseString;
 if([k containsString:@"parent"]||[k containsString:@"start"]||[k containsString:@"agent"]||[k containsString:@"הפעיל"]||[k containsString:@"סוכן"]||[k containsString:@"למה"])return LMOrigin(p);
 if([k containsString:@"ram"]||[k containsString:@"mem"]||[k containsString:@"זיכרון"])return F(@"Current footprint %@. Lifetime peak %@. Resident size %@.\n\nA peak alone does not establish a leak.\n\n%@",LMSize(p->mem),LMSize(p->peak),LMSize(p->resident),LMInfo(p,0));
 if([k containsString:@"cpu"]||[k containsString:@"מעבד"])return F(@"%.1f%% of a core now, %.1f%% peak over %d valid intervals. Last %d consecutive intervals ≥80%%. 100%% means one full logical core.\n\n%@",p->cpu,p->high,p->samples,p->streak,LMInfo(p,0));
 return F(@"%@ · %@\n\n%@\n\n%@",p->name,LMSignal(p->state),LMInfo(p,0),LMOrigin(p));
}
void LMProbe(Process *p,NSString *mode,void (^done)(NSString *)){
 if(!LMCurrent(p)){done(@"This PID is unavailable or its executable changed.");return;}
 NSString *identity=p->identity,*pid=F(@"%d",p->pid);
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
  @autoreleasepool{
   NSString *s;
   if([mode isEqual:@"Sample"])s=tool(@"/usr/bin/sample",@[pid,@"1",@"10",@"-file",@"/dev/stdout"]);
   else if([mode isEqual:@"Memory map"])s=tool(@"/usr/bin/vmmap",@[@"-summary",pid]);
   else if([mode isEqual:@"Footprint"])s=tool(@"/usr/bin/footprint",@[@"-p",pid]);
   else if([mode isEqual:@"Ports"])s=tool(@"/usr/sbin/lsof",@[@"-nP",@"-a",@"-i",@"-p",pid]);
   else s=tool(@"/usr/sbin/lsof",@[@"-nP",@"-p",pid]);
   dispatch_async(dispatch_get_main_queue(),^{
    if(![p->identity isEqual:identity]||!LMCurrent(p)){done(@"Process exited or changed. Result discarded.");return;}
    done(s.length?[s substringToIndex:MIN((NSUInteger)48000,s.length)]:@"No entries or permission unavailable.");
   });
  }
 });
}
