#import "Explorer.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
@implementation Process
@end
NSString *LMPath(int pid){
 char b[PROC_PIDPATHINFO_MAXSIZE]={};
 return proc_pidpath(pid,b,sizeof b)>0?S(b):@"";
}
NSString *LMName(int pid){
 NSString *name=LMPath(pid).lastPathComponent;
 if(name.length)return name;
 char b[256]={};proc_name(pid,b,sizeof b);
 return b[0]?S(b):F(@"PID %d",pid);
}
NSString *LMCwd(int pid){
 struct proc_vnodepathinfo v={};
 return proc_pidinfo(pid,PROC_PIDVNODEPATHINFO,0,&v,sizeof v)==sizeof v?S(v.pvi_cdir.vip_path):@"";
}
BOOL LMInterpreted(NSString *exe){
 NSString *n=exe.lastPathComponent.lowercaseString;
 return [n hasPrefix:@"python"]||[@[@"bash",@"zsh",@"sh",@"dash",@"fish",@"node",@"bun",@"ruby",@"perl",@"deno",@"java",@"php"] containsObject:n];
}
// Retain only script paths and module labels. Never return inline code or environment.
NSString *LMJob(int pid,NSString *exe){
 if(!LMInterpreted(exe))return @"";
 int mib[]={CTL_KERN,KERN_PROCARGS2,pid};
 char b[32768];size_t len=sizeof b;
 if(sysctl(mib,3,b,&len,NULL,0)||len<6)return @"";
 int argc=0;memcpy(&argc,b,sizeof argc);
 char *p=b+sizeof argc,*end=b+len;
 p+=strnlen(p,end-p);while(p<end&&!*p)p++;
 BOOL module=NO;
 for(int i=0;i<MIN(argc,18)&&p<end;i++){
  size_t n=strnlen(p,end-p);if(n>=(size_t)(end-p))break;
  char *arg=p;p+=n+1;if(!i||!n)continue;
  if(!strcmp(arg,"-c")||!strcmp(arg,"-e")||!strcmp(arg,"--eval"))return @"";
  if(!strcmp(arg,"-m")){module=YES;continue;}
  if(*arg=='-'){if(strchr(arg,'c')&&[exe.lastPathComponent hasSuffix:@"sh"])return @"";continue;}
  if(n>1024||strpbrk(arg,"\n\r\t=;|&$<>")||strstr(arg,"://"))return @"";
  NSString *s=S(arg);
  if(module&&[s rangeOfString:@"^[A-Za-z0-9_]+(\\.[A-Za-z0-9_]+)*$" options:NSRegularExpressionSearch].location!=NSNotFound)return [@"-m " stringByAppendingString:s];
  if([s hasPrefix:@"/"]||[s containsString:@"/"]||[@[@"py",@"js",@"ts",@"mjs",@"cjs",@"sh",@"zsh",@"rb",@"php",@"jar",@"pl"] containsObject:s.pathExtension])return s;
  break;
 }
 return @"";
}
NSString *LMKey(NSString *path,NSString *job,NSString *cwd){
 if(!path.length)return nil;
 return F(@"%lu:%@%lu:%@%@",(unsigned long)path.length,path,(unsigned long)job.length,job?:@"",cwd?:@"");
}
static NSData *digest(NSString *key){
 if(!key)return nil;
 unsigned char out[CC_SHA256_DIGEST_LENGTH];
 NSData *d=[key dataUsingEncoding:NSUTF8StringEncoding];
 CC_SHA256(d.bytes,(CC_LONG)d.length,out);
 return [NSData dataWithBytes:out length:16];
}
BOOL LMCurrent(Process *p){
 if(!p||p->group||p->pid<1||!p->birth||!p->path.length)return NO;
 struct rusage_info_v4 r={};
 return !proc_pid_rusage(p->pid,RUSAGE_INFO_V4,(rusage_info_t *)&r)&&r.ri_proc_start_abstime==p->birth&&[LMPath(p->pid) isEqual:p->path]&&[LMJob(p->pid,p->path) isEqual:p->job];
}
NSString *LMOwner(int uid){
 struct passwd *pw=getpwuid(uid);return pw?S(pw->pw_name):F(@"%d",uid);
}
NSString *LMSize(double b){
 if(!isfinite(b)||b<0)return @"—";
 int i=0;while(b>=1024&&i<5){i++;b/=1024;}
 return F(@"%.*f %@",b>=100||!i?0:1,b,@[@"B",@"KB",@"MB",@"GB",@"TB",@"PB"][i]);
}
NSString *LMAge(double d){
 if(d<0)return @"—";
 long t=d;
 if(t>=86400)return F(@"%ldd %ldh",t/86400,t/3600%24);
 if(t>=3600)return F(@"%ldh %ldm",t/3600,t/60%60);
 if(t>=60)return F(@"%ldm %lds",t/60,t%60);
 return F(@"%lds",t);
}
NSString *LMDate(double t){return t>0?[NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:t] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle]:@"Unknown";}
NSString *LMSignal(int n){return @[@"Steady",@"New here",@"Busy",@"Memory ↑",@"CPU spike",@"Sustained"][MAX(0,MIN(n,5))];}
NSString *LMPathShort(NSString *s){return s.length?[s stringByAbbreviatingWithTildeInPath]:@"Unavailable";}

NSMutableDictionary *history;
static const char *schema="CREATE TABLE IF NOT EXISTS daily(k BLOB,d INTEGER,first INTEGER,last INTEGER,n INTEGER,cpu REAL,m REAL,hi REAL,hm REAL,hot INTEGER,PRIMARY KEY(k,d)) WITHOUT ROWID;";
static sqlite3 *openDB(BOOL write){
 NSString *file=[folder() stringByAppendingPathComponent:@"process-v1.sqlite"];
 sqlite3 *db=NULL;
 int mode=write?(SQLITE_OPEN_CREATE|SQLITE_OPEN_READWRITE):SQLITE_OPEN_READONLY;
 if(sqlite3_open_v2(file.fileSystemRepresentation,&db,mode|SQLITE_OPEN_NOFOLLOW,NULL)!=SQLITE_OK){sqlite3_close(db);return NULL;}
 sqlite3_busy_timeout(db,12);
 if(write){
  chmod(file.fileSystemRepresentation,0600);
  sqlite3_exec(db,"PRAGMA max_page_count=4096;PRAGMA journal_size_limit=262144;",NULL,NULL,NULL);
  sqlite3_exec(db,schema,NULL,NULL,NULL);
 }
 sqlite3_exec(db,"PRAGMA cache_size=-256;PRAGMA temp_store=MEMORY;",NULL,NULL,NULL);
 return db;
}
static NSMutableDictionary *batch;
static double nextArchive;
static long anchor;
BOOL LMRecording(double now){
 if(testMode||[NSUserDefaults.standardUserDefaults boolForKey:@"NoProcessHistory"]||now<nextArchive)return NO;
 nextArchive=now+60;anchor=time(NULL);batch=[NSMutableDictionary new];return YES;
}
typedef struct {double cpu,mem;int valid;} Bundle;
void LMRecord(int pid,double cpu,double bytes,BOOL valid){
 @autoreleasepool {
  NSString *exe=LMPath(pid);if(!exe.length)return;
  NSString *job=LMJob(pid,exe);
  NSData *k=digest(LMKey(exe,job,LMInterpreted(exe)?LMCwd(pid):@""));
  if(!k)return;
  NSMutableData *data=batch[k];
  if(!data){data=[NSMutableData dataWithLength:sizeof(Bundle)];batch[k]=data;}
  Bundle *v=data.mutableBytes;v->mem+=bytes;v->cpu+=cpu;v->valid|=valid;
 }
}
static BOOL putBatch(sqlite3 *db){
 if(sqlite3_exec(db,"BEGIN IMMEDIATE;",NULL,NULL,NULL)!=SQLITE_OK)return NO;
 sqlite3_stmt *st=NULL;
 const char *sql="INSERT INTO daily VALUES (?1,?2,?3,?3,1,?4,?5,?4,?5,?6) ON CONFLICT(k,d) DO UPDATE SET last=?3,n=n+1,cpu=cpu+?4,m=m+?5,hi=max(hi,?4),hm=max(hm,?5),hot=hot+?6;";
 BOOL ok=sqlite3_prepare_v2(db,sql,-1,&st,NULL)==SQLITE_OK;
 if(ok)for(NSData *k in batch){
  Bundle *v=[batch[k] mutableBytes];
  if(!v->valid)continue;
  sqlite3_bind_blob(st,1,k.bytes,(int)k.length,SQLITE_TRANSIENT);
  sqlite3_bind_int64(st,2,anchor/86400);sqlite3_bind_int64(st,3,anchor);
  sqlite3_bind_double(st,4,v->cpu);sqlite3_bind_double(st,5,v->mem);
  sqlite3_bind_int(st,6,v->cpu>=80);
  ok=sqlite3_step(st)==SQLITE_DONE;sqlite3_reset(st);if(!ok)break;
 }
 sqlite3_finalize(st);
 if(ok)ok=sqlite3_exec(db,"DELETE FROM daily WHERE d < CAST(strftime('%s','now') AS INTEGER)/86400-13; COMMIT;",NULL,NULL,NULL)==SQLITE_OK;
 if(!ok)sqlite3_exec(db,"ROLLBACK;",NULL,NULL,NULL);
 return ok;
}
void LMCommit(void){
 sqlite3 *db=openDB(YES);
 if(db){
  if(!putBatch(db)&&sqlite3_errcode(db)==SQLITE_FULL)sqlite3_exec(db,"DELETE FROM daily WHERE d=(SELECT min(d) FROM daily)",NULL,NULL,NULL);
  sqlite3_close(db);
 }
 batch=nil;
}
void LMHistory(void){
 history=[NSMutableDictionary new];
 if([NSUserDefaults.standardUserDefaults boolForKey:@"NoProcessHistory"])return;
 sqlite3 *db=openDB(NO);if(!db)return;
 sqlite3_stmt *st=NULL;
 if(sqlite3_prepare_v2(db,"SELECT k,min(first),max(last),sum(n),sum(cpu)/sum(n),sum(m)/sum(n),max(hi),max(hm),sum(hot),count(*) FROM daily WHERE d>=CAST(strftime('%s','now') AS INTEGER)/86400-13 GROUP BY k",-1,&st,NULL)==SQLITE_OK){
  while(sqlite3_step(st)==SQLITE_ROW){
   NSData *k=[NSData dataWithBytes:sqlite3_column_blob(st,0) length:sqlite3_column_bytes(st,0)];
   NSMutableArray *a=[NSMutableArray arrayWithCapacity:9];for(int i=1;i<10;i++)[a addObject:@(sqlite3_column_double(st,i))];
   history[k]=a;
  }
 }
 sqlite3_finalize(st);sqlite3_close(db);
}
NSArray *LMBaseline(Process *p){return p->canGroup?history[digest(p->key)]:nil;}
BOOL LMHistoryTest(void){
 sqlite3 *db=NULL;if(sqlite3_open(":memory:",&db)!=SQLITE_OK)return NO;
 sqlite3_exec(db,schema,NULL,NULL,NULL);
 anchor=time(NULL);Bundle a={89,100,1};batch=[@{digest(@"/a"):[NSMutableData dataWithBytes:&a length:sizeof a]} mutableCopy];
 BOOL ok=putBatch(db)&&putBatch(db);
 sqlite3_stmt *st=NULL;
 ok=ok&&sqlite3_prepare_v2(db,"SELECT n,cpu,hot FROM daily",-1,&st,NULL)==SQLITE_OK&&sqlite3_step(st)==SQLITE_ROW&&sqlite3_column_int(st,0)==2&&sqlite3_column_int(st,1)==178&&sqlite3_column_int(st,2)==2;
 sqlite3_finalize(st);sqlite3_close(db);batch=nil;return ok;
}
