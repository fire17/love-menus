#import "Host.h"
#import <libproc.h>
#import <sys/sysctl.h>
#import <mach/mach_time.h>
#import <sys/file.h>
#import <unistd.h>
#import <pwd.h>
#import <sqlite3.h>
typedef struct {float cpu,mem,disk,net,wake; double at;} LMPoint;
enum { HISTORY=120 };
@interface Process : NSObject {
@public
 int pid,ppid,uid,threads,nice,depth,state,streak,priority,fds,faults,csw;
 uint64_t birth,readTotal,writeTotal,wakeTotal,resident,peak,virt,pgid;
 double born,stamp,cpuSeconds,userSeconds,mem,cpu,rd,wr,wake,rx,tx,interval,previous[4],first,avg,baseMem,high;
 int samples,points;
 BOOL known,readable,hasNet,group,canGroup,active;
 NSString *badge,*name,*path,*job,*cwd,*user,*key,*identity,*status;
 NSArray<Process*> *members;
 LMPoint trail[HISTORY];
}
@end
extern NSArray<Process *> *live;
extern NSDictionary<NSNumber *,Process *> *byID;
extern NSMutableDictionary *history;
NSString *LMName(int pid);
NSString *LMPath(int pid);
NSString *LMCwd(int pid);
NSString *LMJob(int pid,NSString *path);
NSString *LMKey(NSString *path,NSString *job,NSString *cwd);
BOOL LMCurrent(Process *p);
NSString *LMSize(double b);
NSString *LMAge(double s);
NSString *LMDate(double t);
NSString *LMSignal(int n);
NSString *LMPathShort(NSString *s);
NSString *LMOwner(int uid);
NSArray *LMAncestors(Process *p);
NSDictionary *LMReport(Process *p,BOOL detailed);
NSString *LMInfo(Process *p,int tab);
void LMHistory(void);
void LMRecord(int pid,double cpu,double bytes,BOOL valid);
BOOL LMRecording(double now);
void LMCommit(void);
void LMNetwork(void);
void LMShowMonitor(int pid);
void LMNetworkCounters(NSDictionary *counters);
uint64_t lm_footprint(bool peak);
extern int monitorMode,failures;
extern NSString *requested;
void LMStartView(void);
void LMRender(const double *v,const double *cores,size_t n);
int LMPoll(void);
void LMMore(BOOL allowed);
BOOL LMTestSpark(void);
BOOL LMTestLists(void);
BOOL LMSparkPending(void);
void LMProbe(Process *p,NSString *mode,void (^done)(NSString *));
NSDictionary *LMServiceFor(int pid);
void LMServices(void);
NSString *LMOrigin(Process *p);
NSDictionary *LMBrief(Process *p);
NSString *LMAnswer(Process *p,NSString *q);
NSString *LMJSON(id d);
BOOL LMHistoryTest(void);
void LMCancelJobs(void);
void LMTestView(void);
NSArray *LMBaseline(Process *p);
BOOL LMInterpreted(NSString *s);
id LMDisplay(NSSize size,CGFloat scale,void (^paint)(void));
void LMAsk(Process *p,NSString *question);
NSString *LMResponse(Process *p);
BOOL LMBusy(Process *p);
void LMStop(Process *p);
NSArray *LMRows(NSArray<Process*> *pool,NSString *filter,int scope,int layout,NSString *sort,BOOL asc,NSSet *expanded);
NSString *LMCell(Process *p,NSString *col);
NSString *LMTitle(Process *p);
double LMMetric(Process *p,NSString *col);
void LMExport(NSArray *pool);
void LMGraphs(NSView *view,Process *selection,int tab);
void LMFeed(const double *v,const double *cores,int count);
NSString *LMSummary(int page);
extern void LMSelectPage(int page);
extern void LMOpenSpark(void);
NSString *LMCoreReport(void);
void LMSparkRefresh(void);
