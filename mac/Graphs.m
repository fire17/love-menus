#import "Explorer.h"
#import <QuartzCore/QuartzCore.h>
static float lines[6][HISTORY],perCore[128];
static double metrics[20];
static int count,coreCount;
static NSColor *accent(int channel){
 return @[NSColor.systemBlueColor,NSColor.systemPurpleColor,NSColor.systemOrangeColor,NSColor.systemTealColor,NSColor.systemGreenColor,NSColor.systemPinkColor][channel];
}
void LMFeed(const double *v,const double *cores,int n){
 memcpy(metrics,v,sizeof metrics);
 coreCount=MIN(n,128);
 for(int i=0;i<coreCount;i++)perCore[i]=cores[i];
 int k=count++%HISTORY;
 lines[0][k]=v[17];lines[1][k]=v[3];lines[2][k]=v[13];lines[3][k]=v[5]+v[6];lines[4][k]=v[7]+v[8];lines[5][k]=v[2];
}
static NSString *globalValue(int i){
 float v=count?lines[i][(count-1)%HISTORY]:0;
 if(i==3||i==4)return F(@"%@/s",LMSize(v));
 if(i==2)return v>0?F(@"%.1f W",v):@"—";
 return F(@"%.1f%%",v);
}
NSString *LMSummary(int page){
 switch(page){
  case 1:return F(@"Used %@ of %@     •     Wired %@     •     Compressed %@     •     Swap %@",LMSize([D[@"ram"] doubleValue]*metrics[3]/100),LMSize([D[@"ram"] doubleValue]),LMSize([D[@"wired"] doubleValue]),LMSize([D[@"compressed"] doubleValue]),LMSize([D[@"swap"] doubleValue]));
  case 2:return F(@"System power %@     •     Thermal %@     •     Wakeups and CPU are indicators of energy use",globalValue(2),D[@"thermal"]?:@"—");
  case 3:return F(@"Read %@/s     •     Write %@/s     •     Available %@",LMSize(metrics[5]),LMSize(metrics[6]),LMSize([D[@"available"] doubleValue]));
  case 4:return F(@"Received %@/s     •     Sent %@/s     •     Total ↓ %@   ↑ %@",LMSize(metrics[7]),LMSize(metrics[8]),LMSize([D[@"received"] doubleValue]),LMSize([D[@"sent"] doubleValue]));
  case 5:return F(@"GPU utilization %@     •     GPU memory %@     •     Process rows show CPU and RAM",globalValue(5),LMSize([D[@"gmem"] doubleValue]));
  default:return F(@"User %.1f%%     •     System %.1f%%     •     Idle %.1f%%     •     Load %@     •     %d logical cores",metrics[0],metrics[1],100-metrics[17],D[@"load"]?:@"—",coreCount);
 }
}
static void label(NSString *s,double x,double y,double size,double width,NSColor *color,BOOL strong){
 NSFont *font=[NSFont monospacedDigitSystemFontOfSize:size weight:strong?NSFontWeightSemibold:NSFontWeightRegular];
 [s drawInRect:NSMakeRect(x,y,width,size+6) withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:color}];
}
static void chart(NSRect rect,float *series,int points,float limit,NSColor *color){
 int n=MIN(HISTORY,points);if(!n)return;
 double dx=rect.size.width/(double)(MAX(20,n)-1),hi=fmax(limit,1e-4);
 for(int j=0;j<n;j++)hi=MAX(hi,series[j]);
 NSBezierPath *line=[NSBezierPath new];line.lineWidth=1.6;line.lineJoinStyle=NSLineJoinStyleRound;
 double start=NSMaxX(rect)-(n-1)*dx;
 for(int j=0;j<n;j++){
  NSPoint pt=NSMakePoint(start+dx*j,NSMaxY(rect)-series[(points-n+j)%HISTORY]/hi*rect.size.height);
  if(j)[line lineToPoint:pt];else [line moveToPoint:pt];
 }
 NSPoint last=line.currentPoint;
 [color setStroke];[line stroke];[line lineToPoint:NSMakePoint(NSMaxX(rect),NSMaxY(rect))];[line lineToPoint:NSMakePoint(start,NSMaxY(rect))];[line closePath];
 [[color colorWithAlphaComponent:0.14] setFill];[line fill];[color setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(last.x-2,last.y-2,4,4)] fill];
}
void LMGraphs(NSView *view,Process *p,int page){
 NSSize size=view.bounds.size;CGFloat scale=view.window.backingScaleFactor?:2;
 if(size.width<=0||size.height<=0)return;
 id image=LMDisplay(size,scale,^{
  NSColor *fg=NSColor.labelColor,*sub=NSColor.secondaryLabelColor;
  if(!p){
   double w=size.width/6;
   for(int i=0;i<6;i++){
    NSColor *c=accent(i);
    double x=i*w;
    if(page==i){
     [[c colorWithAlphaComponent:0.11] setFill];
     [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x+2,3,w-4,size.height-6) xRadius:9 yRadius:9] fill];
     [c setFill];NSRectFill(NSMakeRect(x+13,size.height-4,w-26,2));
    }
    label(@[@"CPU",@"Memory",@"Energy",@"Disk",@"Network",@"GPU"][i],x+13,10,12,w-25,page==i?c:sub,YES);
    label(globalValue(i),x+13,27,17,w-22,fg,YES);
    chart(NSMakeRect(x+14,53,w-29,21),lines[i],count,i==0||i==1||i==5?100:0,c);
    if(i>0){[NSColor.separatorColor setFill];NSRectFill(NSMakeRect(x,12,.5,size.height-24));}
   }
  }else{
   int types[]={0,1,page==4?4:page==2?2:3};
   int n=MIN(HISTORY,p->points);
   for(int j=0;j<3;j++){
    int i=types[j];double y=j*43;
    NSString *name=i==0?@"CPU":i==1?@"Memory":i==2?@"Wake/s":i==3?@"Disk/s":@"Net/s";
    NSString *num=i==0?F(@"%.1f%%",p->cpu):i==1?LMSize(p->mem):i==2?F(@"%.1f",p->wake):i==4&&!p->hasNet?@"—":LMSize(i==3?p->rd+p->wr:p->rx+p->tx);
    label(name,1,y+2,11,76,sub,NO);label(p->readable?num:@"—",1,y+16,12,84,fg,YES);
    float a[HISTORY]={};
    for(int k=0;k<n;k++){LMPoint t=p->trail[(p->points-n+k)%HISTORY];a[k]=i==0?t.cpu:i==1?t.mem:i==2?t.wake:i==3?t.disk:t.net;}
    chart(NSMakeRect(92,y+7,size.width-96,24),a,n,i==0?100:0,accent(i));
    [NSColor.separatorColor setFill];NSRectFill(NSMakeRect(0,y+40,size.width,.5));
   }
  }
 });
 [CATransaction begin];[CATransaction setDisableActions:YES];
 view.layer.contentsScale=scale;view.layer.contents=image;[CATransaction commit];
}
NSString *LMCoreReport(void){
 NSMutableString *r=[NSMutableString stringWithString:@"LOGICAL CORE LOAD\n\n"];
 for(int i=0;i<coreCount;i++){
  int bars=MIN(16,round(perCore[i]*.16));
  [r appendFormat:@"%c%02d  %@   %.1f%%\n",i<[D[@"eff"] intValue]?'E':'P',i+1,[@"" stringByPaddingToLength:bars withString:@"▮" startingAtIndex:0],perCore[i]];
 }
 return r;
}
