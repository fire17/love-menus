#import "Explorer.h"
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurface.h>
#import <sys/file.h>
#import <malloc/malloc.h>
#import <unistd.h>
#import <UserNotifications/UserNotifications.h>

NSMutableDictionary *D;
BOOL testMode;
static NSString *utf(const char *p, size_t n) { return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding]?:@""; }
double lm_num(const char *p,size_t n){return [D[utf(p,n)] doubleValue];}
const char *lm_text(const char *p,size_t n){
  id value=D[utf(p,n)];return value?[[value description] UTF8String]:"";
}
uint64_t lm_get(const char *p,size_t n,uint64_t fallback){
  NSNumber *v=testMode?nil:[NSUserDefaults.standardUserDefaults objectForKey:utf(p,n)];
  return v?v.unsignedLongLongValue:fallback;
}
void lm_save(const char *p,size_t n,uint64_t v){if(!testMode)[NSUserDefaults.standardUserDefaults setObject:@(v) forKey:utf(p,n)];}
double lm_uptime(void){return NSProcessInfo.processInfo.systemUptime;}
void lm_sample(int64_t detail){sampleSystem(detail);}
extern void openDetail(long);
void lm_extras(int64_t detail){
  static long last=-1;
  if(detail!=last && !testMode && detail>0)openDetail(detail);
  last=detail;
  sampleExtras(detail);
}
NSString *folder(void){
  NSString *path=[NSHomeDirectory() stringByAppendingString:@"/Library/Application Support/Love Menus"];
  if(!testMode)[NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:NULL];
  return path;
}

// At most 28 days of one-minute means, plus 641 recent raw samples in RAM.
// Only numeric metrics enter this file. Timestamps distinguish gaps from zero.
enum { N=20, DAYS=28*1440, LIVE=641 };
typedef struct {double at;float v[N];} Sample;
static Sample recent[LIVE];
static int fd=-1,head=0;
static void setSample(Sample *r,double time,const double *v,size_t n){
  if(n!=N)return;
  r->at=time;
  for(int i=0;i<N;i++)r->v[i]=isfinite(v[i])?v[i]:0;
}
void lm_record(double time,const double *v,size_t n){
  setSample(&recent[head],time,v,n);head=(head+1)%LIVE;
}
void lm_store(uint64_t minute,const double *v,size_t n){
  if(fd<0 || n!=N)return;
  Sample row={0};setSample(&row,minute*60,v,n);
  pwrite(fd,&row,sizeof(row),(minute%DAYS)*sizeof(row));
}
static int theme,accent,section=-1;
static BOOL pinned,needsOpen;
static NSPanel *panel;
static NSMutableArray *buttons,*layouts,*barParts,*actions,*ops,*header,*footer;
static id monitor;
static NSInteger lockFile=-1;
static NSColor *rgb(int c){return [NSColor colorWithSRGBRed:(c>>16)/255.0 green:((c>>8)&255)/255.0 blue:(c&255)/255.0 alpha:1];}
static BOOL dark(void){return theme==1 || (theme==0&&[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua]);}
static NSColor *ink(NSInteger role) {
  BOOL night=dark();
  const int colors[6]={0x1687ff,0x2bc6a1,0xff528e,0x9e81ff,0xff9827,0x28b4ea};
  switch(role){
    case 0:return rgb(night?0xf6f6fa:0x17171c);
    case 1:return rgb(night?0xa5a5af:0x60616a);
    case 2:return rgb(colors[accent%6]);
    case 3:return rgb(night?0x99999e:0x8a8a90);
    case 4:return rgb(night?0xff538e:0xdf2868);
    case 5:return rgb(night?0x37d59a:0x0b9760);
    case 6:return rgb(night?0xffb23a:0xbd6100);
    case 7:return rgb(night?0x5a5a64:0xc4c5cb);
    case 8:return rgb(night?0x20212a:0xf9f9fb);
    case 9:return rgb(night?0x191a22:0xececf0);
    case 10:return rgb(night?0x363741:0xdadbe1);
    case 11:return rgb(night?0x9f85ff:0x7454e3);
    case 12:return NSColor.whiteColor;
    default:return rgb(night?0x757680:0xa8a9b3);
  }
}
static void box(NSRect r,CGFloat radius,NSColor *fill,NSColor *edge){
  NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
  if(fill){[fill setFill];[path fill];}
  if(edge){[edge setStroke];[path setLineWidth:0.7];[path stroke];}
}
static void label(NSString *text,NSRect r,CGFloat size,int align,NSColor *color,BOOL bold){
  if(!text.length)return;
  NSFontWeight weight=bold?NSFontWeightSemibold:NSFontWeightRegular;
  NSFont *font=[NSFont monospacedDigitSystemFontOfSize:size weight:weight];
  NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
  style.lineBreakMode=NSLineBreakByTruncatingTail;style.alignment=align==0?NSTextAlignmentLeft:align==1?NSTextAlignmentCenter:NSTextAlignmentRight;
  CGFloat height=ceil(font.ascender-font.descender+font.leading)+1;
  NSRect rect=NSMakeRect(r.origin.x,round(NSMidY(r)-height/2.0),r.size.width,height+1);
  [text drawInRect:rect withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:color,NSParagraphStyleAttributeName:style}];
}
static void symbol(NSString *name,NSRect r,double size,NSColor *tint){
  NSImage *im=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  NSImageSymbolConfiguration *conf=[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium];
  conf=[conf configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:[name hasPrefix:@"moonphase."]?@[tint,ink(7)]:@[tint]]];
  im=[im imageWithSymbolConfiguration:conf];
  if(!im)return;
  NSSize z=im.size;
  double scale=fmin(1,fmin(r.size.width/z.width,r.size.height/z.height));
  [im drawInRect:NSMakeRect(round(NSMidX(r)-z.width*scale/2),round(NSMidY(r)-z.height*scale/2),z.width*scale,z.height*scale) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
static void ring(NSRect r,double start,double end,double weight,NSColor *color){
  if(end<=start)return;
  NSBezierPath *arc=[NSBezierPath bezierPath];
  [arc appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(r),NSMidY(r)) radius:(r.size.width-weight)/2 startAngle:-90+3.6*start endAngle:-90+3.6*fmin(100,end) clockwise:NO];
  arc.lineWidth=weight;[color setStroke];[arc stroke];
}
enum {BINS=104};
typedef struct {double x,y;int samples;} Pair;
@interface Mark:NSObject {
@public int kind,hue,tag;double value,weight;NSRect rect;NSString *text;
  int style,span;double ceiling,base;
  Pair *bins;
}
@end
@implementation Mark
-(void)dealloc{free(bins);}
@end

@interface MonitorPanel:NSPanel
@end
@implementation MonitorPanel
-(BOOL)canBecomeKeyWindow{return YES;}
@end
@interface Dial:NSView
@property double offset;
@property double height;
@property NSPoint hover;
@end
static Dial *canvas;
static void drawPlot(Mark *m,NSPoint mouse){
  NSRect r=m->rect;double w=r.size.width/BINS;
  double mid=m->style==1?NSMidY(r):NSMaxY(r);
  double scale=(m->style==1?0.495:0.99)*r.size.height/fmax(0.01,m->ceiling);
  [ink(10) setFill];NSRectFill(NSMakeRect(r.origin.x,mid-0.5,r.size.width,0.5));
  NSBezierPath *a=[NSBezierPath new],*b=[NSBezierPath new];
  for(int i=0;i<BINS;i++){
    Pair p=m->bins[i];if(p.samples<1)continue;
    double x=r.origin.x+i*w, h=fmin(m->ceiling,p.x)*scale,k=fmin(m->ceiling,p.y)*scale;
    [a appendBezierPathWithRect:NSMakeRect(x,mid-fmax(h,1.25),w-1,fmax(h,1.25))];
    if(k>0)[b appendBezierPathWithRect:NSMakeRect(x,m->style==1?mid:mid-h-k,w-1,k)];
  }
  [ink(m->style==0?3:2) setFill];[a fill];
  [ink(m->style==0?2:m->style==1?3:4) setFill];[b fill];
  if(!NSPointInRect(mouse,r))return;
  int i=MIN(BINS-1,MAX(0,(int)((mouse.x-r.origin.x)/w)));
  Pair p=m->bins[i];
  double t=m->base-(BINS-1-i)*(double)m->span/BINS;
  NSDateFormatter *df=[NSDateFormatter new];df.dateFormat=m->span>86400?@"MMM d, HH:mm":@"HH:mm:ss";
  NSString *time=[df stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
  NSString *v=@"No samples";
  if(p.samples){
    if([m->text isEqual:@"B/s"]){
      v=F(@"%@ · %@/s",[NSByteCountFormatter stringFromByteCount:p.x countStyle:NSByteCountFormatterCountStyleDecimal],[NSByteCountFormatter stringFromByteCount:p.y countStyle:NSByteCountFormatterCountStyleDecimal]);
    }else v=F(@"%.1f%@",p.x+(m->style==0?p.y:0),m->text);
  }
  [ink(0) setFill];NSRectFill(NSMakeRect(mouse.x,r.origin.y,1,r.size.height));
  NSRect tip=NSMakeRect(MAX(r.origin.x,MIN(mouse.x-117,NSMaxX(r)-234)),r.origin.y,234,21);
  box(tip,6,ink(9),ink(7));label(F(@"%@   %@",time,v),tip,11,1,ink(0),YES);
}
// Draw into the display surface itself to avoid full-size intermediate images.
static void drawFlipped(CGContextRef c,NSSize size,CGFloat scale,void (^paint)(void)){
  CGContextTranslateCTM(c,0,size.height*scale);
  CGContextScaleCTM(c,scale,-scale);
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
  paint();
  [NSGraphicsContext restoreGraphicsState];
  CGContextFlush(c);
}
static id panelSurface(NSSize size,CGFloat scale,void (^paint)(void)){
  size_t w=ceil(size.width*scale),h=ceil(size.height*scale);
  if(!w||!h)return nil;
  NSDictionary *attrs=@{(id)kIOSurfaceWidth:@(w),(id)kIOSurfaceHeight:@(h),
    (id)kIOSurfaceBytesPerElement:@4,(id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')};
  IOSurfaceRef surface=IOSurfaceCreate((__bridge CFDictionaryRef)attrs);
  if(!surface)return nil;
  if(IOSurfaceLock(surface,0,NULL)!=0){CFRelease(surface);return nil;}
  CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c=CGBitmapContextCreate(IOSurfaceGetBaseAddress(surface),w,h,8,IOSurfaceGetBytesPerRow(surface),rgb,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
  CGColorSpaceRelease(rgb);
  if(!c){IOSurfaceUnlock(surface,0,NULL);CFRelease(surface);return nil;}
  @autoreleasepool {
    CGContextClearRect(c,CGRectMake(0,0,w,h));
    drawFlipped(c,size,scale,paint);
  }
  CGContextRelease(c);
  if(IOSurfaceUnlock(surface,0,NULL)!=0){CFRelease(surface);return nil;}
  return CFBridgingRelease(surface);
}
static CGImageRef raster(NSSize size,CGFloat scale,void (^paint)(void)) CF_RETURNS_RETAINED;
static CGImageRef raster(NSSize size,CGFloat scale,void (^paint)(void)){
  if(size.width<=0 || size.height<=0 || scale<=0)return NULL;
  CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c=CGBitmapContextCreate(NULL,ceil(size.width*scale),ceil(size.height*scale),8,0,srgb,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
  CGColorSpaceRelease(srgb);
  if(!c)return NULL;
  drawFlipped(c,size,scale,paint);
  CGImageRef result=CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return result;
}
static NSCache *thumbnails;
static NSImage *processIcon(int pid) {
  if(!thumbnails){
    thumbnails=[NSCache new];thumbnails.countLimit=32;thumbnails.totalCostLimit=128*1024;
  }
  id cached=[thumbnails objectForKey:@(pid)];
  if(cached)return cached==NSNull.null?nil:cached;
  NSImage *icon=nil;
  @autoreleasepool {
    NSImage *original=[NSRunningApplication runningApplicationWithProcessIdentifier:pid].icon;
    if(original){
      CGImageRef bitmap=raster(NSMakeSize(16,16),2,^{
        [original drawInRect:NSMakeRect(0,0,16,16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
      });
      if(bitmap){icon=[[NSImage alloc]initWithCGImage:bitmap size:NSMakeSize(16,16)];CGImageRelease(bitmap);}
    }
    [thumbnails setObject:icon?:NSNull.null forKey:@(pid) cost:icon?4096:1];
  }
  return icon;
}
static void drawGroup(NSArray *group,NSPoint mouse,NSRect clip){
  for(Mark *m in group){
    NSRect r=m->rect;
    if(!NSIntersectsRect(r,clip))continue;
    BOOL hovered=m->kind!=10&&m->tag&&NSPointInRect(mouse,r);
    NSColor *color=ink(m->hue);
    if(hovered && m->kind!=8)box(r,6,[ink(0) colorWithAlphaComponent:0.085],nil);
    switch(m->kind){
      case 0:case 1:case 2:case 3:case 4:case 5:
        label(m->text,r,m->value,m->kind%3,color,m->kind>=3);break;
      case 6:box(r,m->value,color,m->hue==8?ink(10):nil);break;
      case 7:symbol(m->text,r,m->value,color);break;
      case 8:if(hovered)box(r,5,[ink(0) colorWithAlphaComponent:0.08],nil);break;
      case 9:ring(r,0,100,m->weight,ink(7));ring(r,0,m->value,m->weight,color);break;
      case 10:ring(r,m->tag/100.,m->value,m->weight,color);break;
      case 11:{
        NSImage *im=processIcon((int)m->value);
        if(im)[im drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        else symbol(@"terminal.fill",r,11,ink(1));break;
      }
      case 12:drawPlot(m,mouse);break;
      case 13:{
        NSRect sw=NSMakeRect(NSMaxX(r)-7-29,NSMidY(r)-8.5,29,17);
        box(sw,8.5,m->value>0?ink(2):ink(7),nil);
        box(NSMakeRect(sw.origin.x+(m->value>0?13.5:1.5),sw.origin.y+1.5,14,14),7,NSColor.whiteColor,nil);
        break;
      }
      case 14:box(r,5,[color colorWithAlphaComponent:0.18],nil);break;
    }
  }
}
static Mark *hit(NSArray *g,NSPoint p){
  for(Mark *m in [g reverseObjectEnumerator])if(m->kind!=10 && m->tag && NSPointInRect(p,m->rect))return m;
  return nil;
}
@implementation Dial
-(BOOL)isFlipped{return YES;}
-(BOOL)acceptsFirstMouse:(NSEvent *)event{return YES;}
-(void)updateTrackingAreas{
  [super updateTrackingAreas];
  for(NSTrackingArea *a in self.trackingAreas)[self removeTrackingArea:a];
  [self addTrackingArea:[[NSTrackingArea alloc]initWithRect:self.bounds options:NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
-(Mark *)mark:(NSPoint)p{
  if(p.y<39)return hit(header,p);
  if(p.y>=self.bounds.size.height-34)return hit(footer,NSMakePoint(p.x,p.y-self.bounds.size.height+34));
  return hit(ops,NSMakePoint(p.x,p.y-39+self.offset));
}
-(NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)p userData:(void *)data{
  Mark *m=[self mark:p];if(!m)return nil;
  if(m->tag>=100 && m->tag<=111)return @[@"Overview",@"CPU & GPU",@"Memory",@"Disks",@"Network",@"Sensors",@"Battery & Power",@"Date & Time",@"Weather",@"Astronomy",@"Notification rules",@"Settings"][m->tag-100];
  if(m->tag>=300 && m->tag<=310)return @"Change history range";
  if(m->tag>=900 && m->tag<990)return @"Copy address";
  if(m->tag>=360 && m->tag<370)return @"Change style";
  if(m->tag>=380 && m->tag<399)return @"Move item";
  if(m->tag>=700 && m->tag<750)return @"Edit or remove clock";
  return @{@200:@"Pause or resume sampling",@201:@"Keep menu open",@206:@"Open System Monitor",@333:@"Show or hide core percentages",@334:@"Show or hide GPU history",@335:@"Show or hide thermal sensors",@337:@"Next six hours",@534:@"Add world clock",@532:@"Today"}[@(m->tag)];
}
-(NSInteger)plotColumn:(NSPoint)p{
  p.y+=self.offset-39;
  for(Mark *m in ops)if(m->kind==12&&NSPointInRect(p,m->rect))
    return (NSInteger)m->rect.origin.y*BINS+(NSInteger)((p.x-NSMinX(m->rect))*BINS/m->rect.size.width);
  return -1;
}
-(void)mouseMoved:(NSEvent *)event{
  NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
  Mark *next=[self mark:p];
  if(next!=[self mark:self.hover]||[self plotColumn:p]!=[self plotColumn:self.hover])self.needsDisplay=YES;
  self.hover=p;
  [(next?NSCursor.pointingHandCursor:NSCursor.arrowCursor) set];
}
-(void)mouseExited:(NSEvent *)event{self.hover=NSMakePoint(-5,-5);self.needsDisplay=YES;[NSCursor.arrowCursor set];}
-(void)mouseDown:(NSEvent *)event{
  Mark *m=[self mark:[self convertPoint:event.locationInWindow fromView:nil]];
  if(m)postAction(m->tag);
}
-(void)scrollWheel:(NSEvent *)e{
  double next=fmax(0,fmin(self.height+73-self.bounds.size.height,self.offset-e.scrollingDeltaY*(e.hasPreciseScrollingDeltas?1:9)));
  if(next!=self.offset){self.offset=next;self.needsDisplay=YES;}
}
-(BOOL)wantsUpdateLayer{return YES;}
-(void)updateLayer{
  if(!ops){self.layer.contents=nil;return;}
  @autoreleasepool {
    CGFloat scale=self.window.backingScaleFactor?:2;
    void (^paint)(void)=^{[self paintPanel];};
    id image=panelSurface(self.bounds.size,scale,paint);
    if(!image)image=CFBridgingRelease(raster(self.bounds.size,scale,paint));
    if(!image)return;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    // Layer geometry avoids a full-panel antialiasing mask on every refresh.
    self.layer.backgroundColor=ink(9).CGColor;
    self.layer.cornerRadius=15;
    self.layer.borderWidth=0.7;
    self.layer.borderColor=[ink(0) colorWithAlphaComponent:0.19].CGColor;
    self.layer.contentsScale=scale;self.layer.contents=image;
    [CATransaction commit];
  }
}
-(void)paintPanel{
  double h=self.bounds.size.height;
  drawGroup(header,self.hover,self.bounds);
  [NSGraphicsContext saveGraphicsState];
  NSRectClip(NSMakeRect(0,39,354,h-73));
  NSAffineTransform *tr=[NSAffineTransform transform];[tr translateXBy:0 yBy:39-self.offset];[tr concat];
  drawGroup(ops,NSMakePoint(self.hover.x,self.hover.y-39+self.offset),NSMakeRect(0,self.offset,354,h-73));
  [NSGraphicsContext restoreGraphicsState];
  if(self.height>h-73){
    double ratio=(h-73)/self.height;
    box(NSMakeRect(348,39+self.offset*ratio,3,(h-73)*ratio),1.5,[ink(1) colorWithAlphaComponent:0.5],nil);
  }
  [NSGraphicsContext saveGraphicsState];
  tr=[NSAffineTransform transform];[tr translateXBy:0 yBy:h-34];[tr concat];
  drawGroup(footer,NSMakePoint(self.hover.x,self.hover.y-h+34),self.bounds);
  [NSGraphicsContext restoreGraphicsState];
}
@end
void lm_begin(uint64_t page,uint64_t color,uint64_t mode,bool pin){
  accent=(int)color;theme=(int)mode;pinned=pin;
  if(section!=(int)page){canvas.offset=0;section=(int)page;}
  ops=[NSMutableArray new];header=[NSMutableArray new];footer=[NSMutableArray new];
}
void lm_item(uint64_t kind,uint64_t x,uint64_t y,uint64_t w,uint64_t h,uint64_t hue,double value,const char *str,size_t len,uint64_t tag){
  Mark *m=[Mark new];m->kind=(int)kind;m->hue=(int)hue;m->value=value;m->tag=(int)tag;m->text=utf(str,len);
  NSMutableArray *group=y>=20000?footer:y>=10000?header:ops;
  m->rect=NSMakeRect(x,y%10000,w,kind==9||kind==10?w:h);m->weight=h;[group addObject:m];
}
void lm_plot(uint64_t key,uint64_t second,uint64_t span,double ceiling,uint64_t style,uint64_t x,uint64_t y,uint64_t w,uint64_t h,const char *unit,size_t len){
  if(key>=N||!span)return;
  Mark *m=[Mark new];m->kind=12;m->style=(int)style;m->span=(int)span;m->text=utf(unit,len);
  m->base=recent[(head+LIVE-1)%LIVE].at;
  m->rect=NSMakeRect(x,y,w,h);
  m->bins=calloc(BINS,sizeof(Pair));
  if(!m->bins)return;
  void (^accumulate)(Sample)=^(Sample row){
    double age=m->base-row.at;
    if(!isfinite(age)||!row.at||age>=span||age<0)return;
    int b=BINS-1-(int)(age*BINS/span);
    if(b<0||b>=BINS)return;
    Pair *p=&m->bins[b];
    p->x+=row.v[key];if(second<N)p->y+=row.v[second];p->samples++;
  };
  if(span<=600){
    for(int k=0;k<LIVE;k++)accumulate(recent[k]);
  }else{
    // Stream the requested slice of the existing minute ring. Leave long
    // history on disk until a chart needs it. A wrap splits the final chunk.
    Sample buf[128];int count=MIN((int)(span/60)+1,DAYS);
    int index=((uint64_t)(m->base/60)+DAYS+1-count)%DAYS;
    while(fd>=0&&count>0){
      int batch=MIN(128,MIN(count,DAYS-index));
      ssize_t bytes=pread(fd,buf,batch*sizeof(Sample),(off_t)index*sizeof(Sample));
      for(int i=0;i<bytes/(ssize_t)sizeof(Sample);i++)accumulate(buf[i]);
      count-=batch;index=(index+batch)%DAYS;
    }
    accumulate(recent[(head+LIVE-1)%LIVE]);
  }
  m->ceiling=ceiling;
  for(int i=0;i<BINS;i++){
    Pair *p=&m->bins[i];if(!p->samples)continue;
    p->x/=p->samples;p->y/=p->samples;
    if(!ceiling)m->ceiling=fmax(m->ceiling,fmax(p->x,p->y));
  }
  // Each counter rate describes its preceding interval. Carry it back
  // only to the prior measurement, never across sleep or a missing minute.
  int right=-1;
  static const double intervals[5]={1,2,3,5,10};
  NSInteger pref=testMode?0:[[NSUserDefaults.standardUserDefaults objectForKey:@"cadence"]?:@1 integerValue];
  double maxGap=span<=600?intervals[MAX(0,pref)%5]+1.15:90;
  for(int i=BINS-1;i>=0;i--){
    if(m->bins[i].samples<1)continue;
    if(right>=0){
      if((right-i)*span/(double)BINS<=maxGap)
        for(int fill=i+1;fill<right;fill++)m->bins[fill]=m->bins[right];
    }
    right=i;
  }
  [ops addObject:m];
}

static NSInteger selected;
static BOOL modal;
static void hide(void){
  [panel orderOut:nil];needsOpen=NO;
  ops=nil;header=nil;footer=nil;
  canvas.layer.contents=nil;canvas.hover=NSMakePoint(-1,-1);
  [thumbnails removeAllObjects];
  // Run once after the event pool and transaction have drained. Skip if the
  // user has already reopened the menu. Do not scavenge the heap on ticks.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
    if(!panel.visible&&!needsOpen)malloc_zone_pressure_relief(NULL,0);
  });
  if(NSApp.active && !modal)[NSApp deactivate];
}
void postAction(NSInteger tag){
  if(!tag)return;
  [actions addObject:@(tag)];
  NSEvent *wake=[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
  [NSApp postEvent:wake atStart:NO];
}
static void showAt(NSInteger slot,NSInteger page) {
  selected=slot;needsOpen=YES;postAction(100+page);
}
@interface Agent:NSObject<NSApplicationDelegate,NSWindowDelegate,UNUserNotificationCenterDelegate>
@end
static Agent *agent;
@implementation Agent
-(BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)v {showAt(0,0);return NO;}
// Keep the panel open across incidental focus changes.
  // An actual outside click, Escape or a second click dismisses it.
-(void)userNotificationCenter:(UNUserNotificationCenter *)c willPresentNotification:(UNNotification *)n withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {done(UNNotificationPresentationOptionBanner|UNNotificationPresentationOptionSound);}
-(void)menuPressed:(NSMenuItem*)item {
  NSInteger tag=item.tag;
  if(tag>=100&&tag<=111)showAt(selected,tag-100);else postAction(tag);
}
-(void)pressed:(NSStatusBarButton *)button{
  NSEvent *e=NSApp.currentEvent;
  NSInteger idx=button.tag;
  if(e.type==NSEventTypeRightMouseUp || (e.modifierFlags&NSEventModifierFlagControl)){
    selected=idx;
    NSMenu *menu=[NSMenu new];
    NSMenuItem *openMonitor=[menu addItemWithTitle:@"System Monitor…" action:@selector(menuPressed:) keyEquivalent:@""];openMonitor.tag=206;openMonitor.target=self;
    openMonitor.image=[NSImage imageWithSystemSymbolName:@"waveform.path.ecg.rectangle" accessibilityDescription:nil];
    [menu addItem:NSMenuItem.separatorItem];
    NSArray *titles=@[@"Overview",@"CPU & GPU",@"Memory",@"Disks",@"Network",@"Sensors",@"Battery & Power",@"Date & Time",@"Weather",@"Astronomy",@"Rules",@"Settings…",@"Pause / Resume",@"Quit Love Menus"];
    for(NSUInteger i=0;i<titles.count;i++){
      if(i==10||i==13)[menu addItem:NSMenuItem.separatorItem];
      NSMenuItem *mi=[menu addItemWithTitle:titles[i] action:@selector(menuPressed:) keyEquivalent:@""];
      mi.target=self;mi.tag=i<=11?100+i:i==12?200:202;
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,button.bounds.size.height+3) inView:button];return;
  }
  if(e.modifierFlags&NSEventModifierFlagShift){postAction(206);return;}
  double x=[button convertPoint:e.locationInWindow fromView:nil].x;
  if(button.image)x-=MAX(0,(button.bounds.size.width-button.image.size.width)/2);
  NSInteger page=0;
  for(NSDictionary *part in layouts[idx]){
    if(x<[part[@"end"] doubleValue]){page=[part[@"page"] integerValue];break;}
  }
  if(e.modifierFlags & NSEventModifierFlagOption)page=0;
  if(panel.visible&&page==section){hide();return;}
  showAt(idx,page);
}
@end
static double barWidth(NSInteger form){
  static const double widths[]={23,69,56,43,48,42,72,76,26,21};
  return widths[form%10];
}
void lm_bar(uint64_t sectionId,uint64_t form,const char *p,size_t len,double value,const double *samples,size_t count){
  NSData *series=[NSData dataWithBytes:samples length:count*sizeof(double)];
  [barParts addObject:[@{@"page":@(sectionId),@"form":@(form),@"label":utf(p,len),@"value":@(value),@"series":series} mutableCopy]];
}
static void drawBar(NSArray *parts,BOOL paused,BOOL colored,BOOL light){
  NSColor *base=colored?(light?NSColor.blackColor:NSColor.whiteColor):NSColor.blackColor;
  NSColor *highlight=colored?ink(2):base;
  double x=1;
  for(NSDictionary *part in parts){
    int form=[part[@"form"] intValue];double width=barWidth(form),value=[part[@"value"] doubleValue];
    NSString *title=part[@"label"];
    NSRect r=NSMakeRect(x,0,width,22);
    if(paused){symbol(@"pause.circle.fill",r,14,base);x+=width;continue;}
    if(form==1||form==8){
      NSData *trace=part[@"series"];const double *points=trace.bytes;size_t n=trace.length/sizeof(double);
      double w=form==1?30:24;
      box(NSMakeRect(x+1,3,w,16),2,[base colorWithAlphaComponent:0.135],nil);
      [highlight setFill];
      for(size_t j=0;j<MIN(n,24);j++){
        double h=fmin(15,fmax(1,points[n-1-j]*0.15));
        NSRectFill(NSMakeRect(x+1+w-(j+1)*(w/24),19-h,1,h));
      }
      if(form==1) label(title,NSMakeRect(x+w+1,0,width-w,22),11,1,base,YES);
    }else if(form==2||form==9){
      NSRect circle=NSMakeRect(x+2,3,16,16);
      ring(circle,0,100,3,[base colorWithAlphaComponent:0.28]);ring(circle,0,value,3,highlight);
      if(form==2)label(title,NSMakeRect(x+19,0,width-19,22),11,1,base,YES);
    }else if(form==3||form==7){
      NSArray *lines=[title componentsSeparatedByString:@"\n"];
      label(lines.firstObject,NSMakeRect(x,0,width-2,11),9.5,2,base,YES);
      label(lines.lastObject,NSMakeRect(x,10,width-2,11),9.5,2,base,YES);
    }else if(form==0)symbol(title,r,14,base);
    else label(title,r,11,1,base,YES);
    x+=width;
  }
}
void lm_commit(bool split,bool paused,uint64_t color){
  if(!barParts.count)return;
  accent=(int)(color%10);
  NSUInteger slots=split?barParts.count:1;
  while(buttons.count>slots){[NSStatusBar.systemStatusBar removeStatusItem:buttons.lastObject];[buttons removeLastObject];}
  for(NSUInteger i=0;i<slots;i++){
    NSStatusItem *item;
    if(i>=buttons.count){
      item=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
      [buttons addObject:item];item.button.tag=i;item.button.target=agent;item.button.action=@selector(pressed:);
      [item.button sendActionOn:NSEventMaskLeftMouseUp|NSEventMaskRightMouseUp];
      item.autosaveName=F(@"LoveMenus%lu",(unsigned long)i);
    }else item=buttons[i];
    NSArray *parts=split?@[barParts[i]]:[barParts copy];
    // macOS may suppress a status item that crosses the camera housing.
    // If that happens, progressively compact this item alone.
    static int fit=0, misses=0;
    static NSUInteger lastCount;
    static NSString *lastKey;
    NSString *key=[[parts valueForKey:@"form"] componentsJoinedByString:@","];
    if(![lastKey isEqual:key]||lastCount!=slots){fit=0;misses=0;lastKey=key;lastCount=slots;}
    if(!split && !testMode && item.button.window && !panel.visible){
      NSWindow *window=item.button.window;
      NSScreen *screen=window.screen?:NSScreen.mainScreen;
      if(screen.auxiliaryTopRightArea.size.width>0 && NSMinX(window.frame)>0 && NSMinX(window.frame)<NSMinX(screen.auxiliaryTopRightArea)+24){
        if(++misses>=2){fit=MIN(fit+1,2);misses=0;}
      }else misses=0;
    }
    if(!split && fit>0){
      for(NSMutableDictionary *part in parts){
        int form=[part[@"form"] intValue];
        if(form==1)part[@"form"]=@8;
        if(form==2)part[@"form"]=@9;
      }
      if(fit>=2)parts=@[[@{@"page":@0,@"form":@0,@"label":@"waveform.path.ecg",@"value":@0,@"series":NSData.data} mutableCopy]];
    }
    double width=1;
    NSMutableArray *descriptions=[NSMutableArray new];
    for(NSMutableDictionary *part in parts){
      width+=barWidth([part[@"form"] intValue]);part[@"end"]=@(width);
      [descriptions addObject:part[@"label"]];
    }
    layouts[i]=parts;
    item.length=width+7;
    BOOL light=[[item.button.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameAqua];
    NSSize size=NSMakeSize(width+1,22);
    CGImageRef bitmap=raster(size,item.button.window.backingScaleFactor?:2,^{drawBar(parts,paused,color>=10,light);});
    if(!bitmap)continue;
    NSImage *im=[[NSImage alloc]initWithCGImage:bitmap size:size];
    CGImageRelease(bitmap);
    im.template=color<10;
    item.button.image=im;
    item.button.imagePosition=NSImageOnly;
    item.button.toolTip=paused?@"Love Menus · Paused":F(@"Love Menus   %@\nOption-click for overview · Right-click for settings",[descriptions componentsJoinedByString:@"   "]);
    item.button.accessibilityLabel=item.button.toolTip;
  }
  [barParts removeAllObjects];
}
bool lm_open(void){return needsOpen||panel.visible;}
void lm_finish(uint64_t height){
  canvas.height=height;
  NSWindow *anchor=selected<(NSInteger)buttons.count?[buttons[selected] button].window:nil;
  NSScreen *screen=anchor.screen?:NSScreen.mainScreen;
  NSRect frame=screen.frame;
  CGFloat top=NSMaxY(frame)-fmax(NSStatusBar.systemStatusBar.thickness,screen.safeAreaInsets.top)-5;
  if(anchor && NSMinY(anchor.frame)>NSMidY(frame))top=MIN(top,NSMinY(anchor.frame)-4);
  double maxHeight=MIN(830,top-NSMinY(screen.visibleFrame)-9);
  double h=fmin(height+73,fmax(290,maxHeight));
  double left=anchor?NSMidX(anchor.frame)-177:NSMaxX(frame)-364;
  left=MAX(NSMinX(frame)+6,MIN(left,NSMaxX(frame)-360));
  NSRect target=NSMakeRect(round(left),round(top-h),354,h);
  if(!NSEqualRects(panel.frame,target)){
    [panel setFrame:target display:NO];
    [canvas removeAllToolTips];
    [canvas addToolTipRect:canvas.bounds owner:canvas userData:NULL];
  }
  canvas.offset=MIN(canvas.offset,MAX(0,height+73.0-h));
  canvas.needsDisplay=YES;
  if(needsOpen){
    [NSApp activateIgnoringOtherApps:YES];[panel makeKeyAndOrderFront:nil];
    needsOpen=NO;
  }
}
void lm_capture(uint64_t page) {
  if(!testMode)return;
  // Flatten the layer background and its transparent foreground for PNG export.
  CGImageRef snapshot=raster(canvas.bounds.size,canvas.window.backingScaleFactor?:2,^{
    box(NSInsetRect(canvas.bounds,0.35,0.35),15,ink(9),[ink(0) colorWithAlphaComponent:0.19]);
    [canvas paintPanel];
  });
  if(!snapshot)return;
  NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:snapshot];
  CGImageRelease(snapshot);
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:F(@"page%llu.png",page) atomically:YES];
  if(page==0&&buttons.count){
    NSImage *im=[buttons.firstObject button].image;
    NSImage *pic=[NSImage imageWithSize:im.size flipped:YES drawingHandler:^BOOL(NSRect r){[NSColor.whiteColor setFill];NSRectFill(r);[im drawInRect:r];return YES;}];
    [[[NSBitmapImageRep imageRepWithData:pic.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@"bar.png" atomically:YES];
  }
}
uint64_t lm_start(uint64_t mode){
  testMode=mode!=0;
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  D=[NSMutableDictionary new];buttons=[NSMutableArray new];layouts=[NSMutableArray new];barParts=[NSMutableArray new];actions=[NSMutableArray new];
  if(!testMode){
    lockFile=open([[folder() stringByAppendingPathComponent:@"session.lock"] fileSystemRepresentation],O_CREAT|O_RDWR|O_NOFOLLOW,0600);
    if(lockFile<0||flock((int)lockFile,LOCK_EX|LOCK_NB)!=0)return 1;
    fd=open([[folder() stringByAppendingPathComponent:@"minutes-v1.bin"] fileSystemRepresentation],O_CREAT|O_RDWR|O_NOFOLLOW,0600);

  }
  agent=[Agent new];NSApp.delegate=agent;[NSApp finishLaunching];
  if(!testMode)UNUserNotificationCenter.currentNotificationCenter.delegate=agent;
  NSMenu *mainMenu=[NSMenu new];
  NSMenuItem *edit=[mainMenu addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""];
  NSMenu *submenu=[[NSMenu alloc]initWithTitle:@"Edit"];
  [submenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
  [submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
  [submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
  [submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
  edit.submenu=submenu;NSApp.mainMenu=mainMenu;
  panel=[[MonitorPanel alloc]initWithContentRect:NSMakeRect(0,0,354,640) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  panel.opaque=NO;panel.backgroundColor=NSColor.clearColor;panel.hasShadow=YES;panel.level=NSPopUpMenuWindowLevel;
  panel.releasedWhenClosed=NO;panel.hidesOnDeactivate=NO;panel.delegate=agent;panel.title=@"Love Menus";
  panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorTransient;
  canvas=[[Dial alloc]initWithFrame:panel.contentView.bounds];canvas.hover=NSMakePoint(-1,-1);
  canvas.wantsLayer=YES;canvas.layerContentsRedrawPolicy=NSViewLayerContentsRedrawOnSetNeedsDisplay;
  panel.contentView=canvas;
  monitor=[NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown handler:^(NSEvent *e){if(!pinned&&!modal&&panel.visible){
      NSPoint mouse=NSEvent.mouseLocation;
      if(NSPointInRect(mouse,panel.frame))return;
      for(NSStatusItem *item in buttons)if(NSPointInRect(mouse,item.button.window.frame))return;
      hide();
    }}];
  return 0;
}
uint64_t lm_wait(double seconds){
  NSDate *until=[NSDate dateWithTimeIntervalSinceNow:MAX(0,seconds)];
  do{
    if(actions.count){NSNumber *n=actions.firstObject;[actions removeObjectAtIndex:0];return n.unsignedLongLongValue;}
    @autoreleasepool{
      NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
      if(!e)break;
      if(e.type==NSEventTypeKeyDown && panel.visible){
        if(e.keyCode==53){hide();continue;}
        if(e.keyCode==123||e.keyCode==124){return e.keyCode==123?204:205;}
        if(e.modifierFlags&NSEventModifierFlagCommand){
          if(e.keyCode==12)return 202;if(e.keyCode==43)return 111;if(e.keyCode==13){hide();continue;}
        }
      }
      [NSApp sendEvent:e];[NSApp updateWindows];
    }
  }while(until.timeIntervalSinceNow>0);
  return 0;
}
void lm_alert(const char *p,size_t n){
  NSString *body=utf(p,n);
  D[@"lastAlert"]=body;
  if(testMode)return;
  UNMutableNotificationContent *c=[UNMutableNotificationContent new];
  c.title=@"Love Menus";c.body=body;c.sound=UNNotificationSound.defaultSound;
  [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:c trigger:nil] withCompletionHandler:nil];
}
void lm_action(uint64_t idn){
  if(idn==203){hide();return;}
  if(testMode)return;
  modal=YES;
  if(idn==206||idn>=10000){hide();LMShowMonitor(idn==206?0:(int)(idn-10000));}
  else if(idn==207)[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@"/System/Applications/Utilities/Disk Utility.app"]];
  else if(idn==208)[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@"/"]];
  else if(idn==209)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.network"]];
  else if(idn==210)[UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionSound|UNAuthorizationOptionAlert completionHandler:^(BOOL granted,NSError *error){
    dispatch_async(dispatch_get_main_queue(),^{D[@"notifications"]=granted?@"Allowed":@"Disabled in System Settings";postAction(998);});
  }];
  else if(idn==211)[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@"/System/Applications/Calendar.app"]];
  else if(idn==212)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Battery-Settings.extension"]];
  else if(idn>=800&&idn<900){NSString *path=D[F(@"path%llu",idn-800)];if(path)[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];}
  else {
    if(idn==510 || idn==511 || idn==534 || (idn>=700 && idn<750))[NSApp activateIgnoringOtherApps:YES];
    actionExtra((long)idn);
  }
  modal=NO;
}
uint64_t lm_test_hit(uint64_t x,uint64_t y){
  if(!testMode)return 0;
  Mark *target=[canvas mark:NSMakePoint(x,y)];return target?target->tag:0;
}
void lm_stop(void){
  if(fd>=0)close(fd);
  if(monitor)[NSEvent removeMonitor:monitor];
  for(NSStatusItem *item in buttons)[NSStatusBar.systemStatusBar removeStatusItem:item];
  [NSUserDefaults.standardUserDefaults synchronize];
}

#import <libproc.h>
uint64_t lm_footprint(bool peak){
  struct rusage_info_v4 r={};
  if(proc_pid_rusage(getpid(),RUSAGE_INFO_V4,(rusage_info_t *)&r))return 0;
  return peak?r.ri_lifetime_max_phys_footprint:r.ri_phys_footprint;
}
void lm_test_frame(uint64_t page,uint64_t tick){
  if(!testMode)return;
  if(!panel.visible){
    panel.ignoresMouseEvents=YES;
    panel.level=kCGDesktopWindowLevel-1;
    [panel orderBack:nil];
  }
  canvas.hover=NSMakePoint(34+65*tick,93);
  if(tick==3)canvas.offset=MAX(0,canvas.height+73-canvas.bounds.size.height);
  [canvas displayIfNeeded];
  [CATransaction flush];
}
id LMDisplay(NSSize size,CGFloat scale,void (^paint)(void)){
 id image=panelSurface(size,scale,paint);
 if(!image)image=CFBridgingRelease(raster(size,scale,paint));
 return image;
}
