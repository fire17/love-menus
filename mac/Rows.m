#import "Explorer.h"
NSString *LMTitle(Process *p){
 NSString *label=p->job.length?F(@"%@ · %@",p->name,p->job.lastPathComponent):p->name;
 return p->badge.length?F(@"%@  /  %@",label,p->badge):label;
}
double LMMetric(Process *p,NSString *col){
 if([col isEqual:@"CPU"])return p->cpu;
 if([col isEqual:@"Memory"])return p->mem;
 if([col isEqual:@"PID"])return p->pid;
 if([col isEqual:@"Parent"])return p->ppid;
 if([col isEqual:@"Threads"])return p->threads;
 if([col isEqual:@"Wake/s"])return p->wake;
 if([col isEqual:@"CPU time"])return p->cpuSeconds;
 if([col isEqual:@"Peak"])return p->peak;
 if([col isEqual:@"RSS"])return p->resident;
 if([col isEqual:@"Read/s"])return p->rd;
 if([col isEqual:@"Write/s"])return p->wr;
 if([col isEqual:@"Read"])return p->readTotal;
 if([col isEqual:@"Written"])return p->writeTotal;
 if([col isEqual:@"In/s"])return p->rx;
 if([col isEqual:@"Out/s"])return p->tx;
 if([col isEqual:@"Traffic"])return p->rx+p->tx;
 if([col isEqual:@"I/O"])return p->rd+p->wr;
 if([col isEqual:@"Age"])return time(NULL)-p->born;
 if([col isEqual:@"Priority"])return p->priority;
 if([col isEqual:@"Faults"])return p->faults;
 if([col isEqual:@"Signal"])return p->state;
 if([col isEqual:@"Mean CPU"])return p->avg;
 if([col isEqual:@"Peak CPU"])return p->high;
 if([col isEqual:@"Instances"])return p->group?p->members.count:1;
 return 0;
}
NSString *LMCell(Process *p,NSString *col){
 if([col isEqual:@"Process"])return LMTitle(p);
 if([col isEqual:@"Path"])return LMPathShort(p->path);
 if([col isEqual:@"Directory"])return LMPathShort(p->cwd);
 if([col isEqual:@"User"])return p->user;
 if([col isEqual:@"Status"])return p->status;
 if([col isEqual:@"Spark"])return p->group?@"":@"✦";
 if([col isEqual:@"Signal"])return !p->readable?@"Restricted":p->group?LMSignal(p->state):!p->samples?@"Starting":LMSignal(p->state);
 if([col isEqual:@"PID"])return p->group?F(@"× %lu",p->members.count):F(@"%d",p->pid);
 if([col isEqual:@"Parent"])return p->group?@"—":F(@"%d",p->ppid);
 if([col isEqual:@"Age"])return LMAge(time(NULL)-p->born);
 if([col isEqual:@"Threads"])return F(@"%d",p->threads);
 if(!p->readable)return @"—";
 if([col isEqual:@"CPU time"])return LMAge(p->cpuSeconds);
 if([col isEqual:@"CPU"]||[col hasSuffix:@" CPU"])return F(@"%.1f%%",LMMetric(p,col));
 if([col isEqual:@"Wake/s"]||[col isEqual:@"Priority"]||[col isEqual:@"Faults"]||[col isEqual:@"Instances"])return F(@"%.0f",LMMetric(p,col));
 if(([@[@"In/s",@"Out/s",@"Traffic"] containsObject:col]&&!p->hasNet)||([col isEqual:@"Peak"]&&p->group))return @"—";
 return LMSize(LMMetric(p,col));
}
static Process *groupOf(NSArray<Process *> *rows){
 Process *g=[Process new],*p=rows[0];
 g->badge=p->badge;g->name=p->name;g->path=p->path;g->job=p->job;g->cwd=p->cwd;g->key=p->key;
 g->identity=[@"group:" stringByAppendingString:p->key];g->group=YES;g->members=rows;
 g->born=p->born;g->uid=p->uid;g->user=p->user;g->status=@"Group";g->active=YES;g->canGroup=YES;
 for(Process *q in rows){
  g->cpu+=q->cpu;g->mem+=q->mem;g->readTotal+=q->readTotal;g->writeTotal+=q->writeTotal;
  g->cpuSeconds+=q->cpuSeconds;g->userSeconds+=q->userSeconds;g->wake+=q->wake;g->threads+=q->threads;
  g->faults+=q->faults;g->rd+=q->rd;g->wr+=q->wr;g->rx+=q->rx;g->tx+=q->tx;
  g->resident+=q->resident;g->virt+=q->virt;g->avg+=q->avg;g->readable|=q->readable;g->hasNet|=q->hasNet;
  g->state=MAX(g->state,q->state);g->born=MIN(g->born,q->born);if(g->uid!=q->uid)g->user=@"Multiple";
  g->points=MAX(g->points,MIN(HISTORY,q->points));
 }
 for(Process *q in rows)for(int i=0;i<MIN(HISTORY,q->points);i++){
  LMPoint a=q->trail[(q->points-1-i)%HISTORY],*b=&g->trail[g->points-1-i];
  b->cpu+=a.cpu;b->mem+=a.mem;b->disk+=a.disk;b->net+=a.net;b->wake+=a.wake;b->at=a.at;
 }
 for(int i=0;i<g->points;i++)g->high=MAX(g->high,g->trail[i].cpu);
 return g;
}
static void descend(Process *p,NSDictionary *children,NSMutableArray *out,NSMutableSet *seen,NSSet *closed,int depth){
 if(depth>50||[seen containsObject:p->identity])return;
 [seen addObject:p->identity];p->depth=depth;[out addObject:p];
 p->members=children[@(p->pid)];if([closed containsObject:p->identity])return;
 for(Process *c in p->members)descend(c,children,out,seen,closed,depth+1);
}
NSArray *LMRows(NSArray<Process*> *pool,NSString *filter,int scope,int layout,NSString *sort,BOOL asc,NSSet *expanded){
 NSMutableArray *a=[NSMutableArray new];NSMutableDictionary *families=[NSMutableDictionary new],*children=[NSMutableDictionary new],*index=[NSMutableDictionary new];
 BOOL numeric=![@[@"Process",@"Path",@"Directory",@"User",@"Status"] containsObject:sort];
 NSComparator compare=^NSComparisonResult(Process *p,Process *q){
  NSComparisonResult r;
  if(numeric){double diff=LMMetric(p,sort)-LMMetric(q,sort);r=diff>0?1:diff<0?-1:0;}
  else r=[LMCell(p,sort) localizedStandardCompare:LMCell(q,sort)];
  if(!r)r=[p->identity compare:q->identity];return asc?r:-r;
 };
 for(Process *p in pool){
  p->depth=0;p->members=nil;
  if(scope==1&&p->uid!=(int)getuid())continue;
  if(scope==2&&p->uid==(int)getuid())continue;
  if(scope==3&&p->cpu<1&&p->rd+p->wr+p->tx+p->rx<1)continue;
  if(scope==4&&p->state<2)continue;
  if(scope==5&&p->state!=1)continue;
  if(scope==6&&![p->path containsString:@".app/Contents/MacOS/"])continue;
  if(scope==7&&p->known==NO)continue;
  if(filter.length&&![p->name localizedCaseInsensitiveContainsString:filter]&&![p->path localizedCaseInsensitiveContainsString:filter]&&![p->user localizedCaseInsensitiveContainsString:filter]&&![p->job localizedCaseInsensitiveContainsString:filter]&&![p->cwd localizedCaseInsensitiveContainsString:filter]&&filter.intValue!=p->pid)continue;
  if(layout==0){
   if(!families[p->key])families[p->key]=[NSMutableArray new];
   [families[p->key] addObject:p];
  }else {[a addObject:p];index[@(p->pid)]=p;}
 }
 if(layout==0)for(NSMutableArray *family in families.allValues){
  if(family.count==1)[a addObject:family.firstObject];else{[family sortUsingComparator:compare];[a addObject:groupOf(family)];}
 }
 [a sortUsingComparator:compare];
 if(layout==1)return a;
 NSMutableArray *out=[NSMutableArray new];
 if(layout==2){
  NSMutableSet *seen=[NSMutableSet new];
  for(Process *p in a){
   NSNumber *k=@(p->ppid);if(!children[k])children[k]=[NSMutableArray new];[children[k] addObject:p];
  }
  for(Process *p in a)if(!index[@(p->ppid)])descend(p,children,out,seen,expanded,0);
  return out;
 }
 for(Process *p in a){
  [out addObject:p];if(p->group&&[expanded containsObject:p->identity])for(Process *q in p->members){q->depth=1;[out addObject:q];}
 }
 return out;
}
void LMExport(NSArray *pool){
 NSMutableArray *list=[NSMutableArray new];for(Process *p in pool)if(!p->group)[list addObject:LMReport(p,NO)];
 NSSavePanel *save=[NSSavePanel savePanel];save.nameFieldStringValue=@"Love-processes.json";
 save.message=@"This local file includes process names, executable paths and script names.";
 if([save runModal]==NSModalResponseOK&&![LMJSON(list) writeToURL:save.URL atomically:YES encoding:NSUTF8StringEncoding error:NULL])NSBeep();
}
BOOL LMTestLists(void){
 NSMutableArray *a=[NSMutableArray new];for(int i=0;i<6;i++){
  Process *p=[Process new];p->pid=i+1;p->ppid=i;p->identity=F(@"%d",i);p->name=@"zsh";p->cpu=i+1;p->mem=17;
  p->path=i<2?@"/bin/zsh":i<4?@"/opt/zsh":@"";
  p->key=LMKey(p->path,@"",i==3?@"/work":@"")?:p->identity;p->cwd=@"";p->job=@"";p->user=@"test";p->status=@"Running";[a addObject:p];
 }
 NSArray *rows=LMRows(a,@"zsh",0,0,@"CPU",NO,[NSSet set]);
 if(rows.count!=5)return NO;
 Process *g=nil;for(Process *p in rows)if(p->group)g=p;
 if(!g||g->cpu!=3||g->mem!=34)return NO;
 if(LMRows(a,@"",0,0,@"CPU",NO,[NSSet setWithObject:g->identity]).count!=7)return NO;
 if(LMRows(a,@"",0,2,@"CPU",NO,[NSSet setWithObject:@"0"]).count!=1)return NO;
 if([LMKey(@"/bin/python",@"a.py",@"/tmp") isEqual:LMKey(@"/bin/python",@"b.py",@"/tmp")])return NO;
 return LMRows(a,@"/opt/",0,1,@"Process",YES,[NSSet set]).count==2;
}
