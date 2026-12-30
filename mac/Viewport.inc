// Virtualized process grid. The backing surface is always viewport-sized.
// Cells are formatted only for intersecting rows and columns.
static NSMutableDictionary *widths;
static CGFloat dx,dy,dragX,dragWidth;
static NSString *resizeKey;
static NSInteger dragColumn;
static NSScroller *vertical,*horizontal;
enum { headerH=30,rowH=26 };
static double colWidth(NSString *k){
 if(widths[k])return [widths[k] doubleValue];
 if([k isEqual:@"Process"])return 234;
 if([k isEqual:@"Spark"])return 36;
 if([k isEqual:@"Path"]||[k isEqual:@"Directory"])return 384;
 if([k isEqual:@"Signal"])return 99;
 if([k isEqual:@"PID"])return 67;
 return 88;
}
static double fullWidth(void){double total=0;for(NSString *s in columns)total+=colWidth(s);return total;}
static void gridText(NSString *s,NSRect r,BOOL right,NSFont *f,NSColor *c){
 NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];style.lineBreakMode=NSLineBreakByTruncatingMiddle;style.alignment=right?NSTextAlignmentRight:NSTextAlignmentLeft;
 [s drawInRect:r withAttributes:@{NSFontAttributeName:f,NSForegroundColorAttributeName:c,NSParagraphStyleAttributeName:style}];
}
@interface LMTable:NSView @end
@implementation LMTable
-(BOOL)isFlipped{return YES;}
-(BOOL)acceptsFirstResponder{return YES;}
-(BOOL)wantsUpdateLayer{return YES;}
-(void)fit{
 CGFloat w=self.bounds.size.width-13,h=self.bounds.size.height-headerH-13;
 double height=rows.count*rowH,width=fullWidth();
 dy=MIN(MAX(dy,0),MAX(0,height-h));dx=MIN(MAX(dx,0),MAX(0,width-w));
 vertical.frame=NSMakeRect(w,headerH,13,MAX(0,h));horizontal.frame=NSMakeRect(0,headerH+h,w,13);
 vertical.enabled=height>h;horizontal.enabled=width>w;
 vertical.knobProportion=MIN(1,h/MAX(1,height));vertical.doubleValue=dy/MAX(1,height-h);
 horizontal.knobProportion=MIN(1,w/MAX(1,width));horizontal.doubleValue=dx/MAX(1,width-w);
 self.needsDisplay=YES;
}
-(void)scrollBar:(NSScroller*)s{
 BOOL v=s==vertical;double *offset=v?&dy:&dx;
 double viewport=v?self.bounds.size.height-headerH-13:self.bounds.size.width-13;
 switch(s.hitPart){
  case NSScrollerIncrementPage:*offset+=viewport;break;
  case NSScrollerDecrementPage:*offset-=viewport;break;
  default:*offset=s.doubleValue*((v?rows.count*rowH:fullWidth())-viewport);
 }
 [self fit];
}
-(void)scrollWheel:(NSEvent *)e{
 CGFloat speed=e.hasPreciseScrollingDeltas?1:rowH;
 dx-=e.scrollingDeltaX*speed;dy-=e.scrollingDeltaY*speed;[self fit];
}
-(void)scrollRowToVisible:(NSInteger)i{
 if(i<0)return;
 double h=self.bounds.size.height-headerH-13,y=i*rowH;
 if(y<dy)dy=y;else if(y+rowH>dy+h)dy=y+rowH-h;
 [self fit];
}
-(void)updateLayer{
 NSSize z=self.bounds.size;CGFloat scale=self.window.backingScaleFactor?:2;
 if(z.width<20||z.height<60)return;
 id image=LMDisplay(z,scale,^{
  NSColor *fg=NSColor.labelColor,*sub=NSColor.secondaryLabelColor,*accent=NSColor.controlAccentColor;
  NSFont *small=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],*plain=[NSFont systemFontOfSize:13],*strong=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold],*digits=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
  [NSColor.textBackgroundColor setFill];NSRectFill(self.bounds);
  double w=z.width-13,h=z.height-13;
  [[fg colorWithAlphaComponent:.06] setFill];NSRectFill(NSMakeRect(0,0,w,headerH));
  CGFloat x=-dx;
  for(NSString *k in columns){
   CGFloat cw=colWidth(k);if(x>=w)break;
   if(x+cw>0){
    NSString *name=[k isEqual:@"CPU"]?@"% CPU":[k isEqual:@"Spark"]?@"✦":k;
    BOOL sorted=[k isEqual:sortKey];
    if(sorted)name=[name stringByAppendingString:asc?@"  ↑":@"  ↓"];
    gridText(name,NSMakeRect(x+9,8,cw-12,17),NO,small,sorted?accent:sub);
    [NSColor.separatorColor setFill];NSRectFill(NSMakeRect(x+cw-1,7,.5,16));
   }
   x+=cw;
  }
  NSRectClip(NSMakeRect(0,headerH,w,h-headerH));
  int start=(int)(dy/rowH);double y=headerH+start*rowH-floor(dy);
  if(!rows.count)gridText(@"No matching processes",NSMakeRect(19,headerH+16,w-40,22),NO,strong,sub);
  for(int i=start;i<(int)rows.count&&y<h;i++,y+=rowH){
   Process *p=rows[i];BOOL picked=[p->identity isEqual:chosen];
   if(picked||i%2){[(picked?[accent colorWithAlphaComponent:.19]:[fg colorWithAlphaComponent:.037]) setFill];NSRectFill(NSMakeRect(0,y,w,rowH));}
   if(picked){[accent setFill];NSRectFill(NSMakeRect(0,y,3,rowH));}
   x=-dx;
   for(NSString *k in columns){
    CGFloat cw=colWidth(k);if(x>=w)break;
    if(x+cw>0){
     NSString *val=LMCell(p,k);NSFont *font=digits;NSColor *color=fg;BOOL right=YES;
     CGFloat pad=8;
     if([k isEqual:@"Process"]){
      pad=MIN(cw-40,25+12*p->depth);right=NO;font=p->group?strong:plain;
      if(p->members.count){
       BOOL open=p->group?[expanded containsObject:p->identity]:![collapsed containsObject:p->identity];
       gridText(open?@"▾":@"▸",NSMakeRect(x+pad-15,y+5,14,18),NO,strong,sub);
      }
     }else if([k isEqual:@"Spark"]){font=[NSFont systemFontOfSize:16];right=NO;color=NSColor.systemPurpleColor;pad=10;}
     else if([k isEqual:@"Signal"]){color=p->state>=3?NSColor.systemOrangeColor:p->state==1?NSColor.systemBlueColor:sub;right=NO;}
     else if([@[@"Path",@"Directory",@"Status",@"User"] containsObject:k]){color=sub;right=NO;}
     else if([k isEqual:@"CPU"]&&p->cpu>=80)color=NSColor.systemOrangeColor;
     gridText(val,NSMakeRect(x+pad,y+5,cw-pad-6,19),right,font,color);
    }
    x+=cw;
   }
  }
 });
 [CATransaction begin];[CATransaction setDisableActions:YES];self.layer.contentsScale=scale;self.layer.contents=image;[CATransaction commit];
}
-(NSInteger)at:(NSPoint)pt{return pt.y<headerH?-1:(NSInteger)((dy+pt.y-headerH)/rowH);}
-(void)mouseDown:(NSEvent*)e{
 [self.window makeFirstResponder:self];
 NSPoint pt=[self convertPoint:e.locationInWindow fromView:nil];CGFloat x=-dx;NSString *key=nil;dragColumn=-1;
 for(NSString *k in columns){
  x+=colWidth(k);
  if(pt.y<headerH&&fabs(x-pt.x)<5){resizeKey=k;dragX=pt.x;dragWidth=colWidth(k);return;}
  if(pt.x<x){key=k;break;}
 }
 if(!key)return;
 if(pt.y<headerH){
  if([key isEqual:@"Spark"])return;
  dragColumn=[columns indexOfObject:key];dragX=pt.x;
  return;
 }
 NSInteger i=[self at:pt];if(i<0||i>=(NSInteger)rows.count)return;
 Process *p=rows[i];initialSelection=NO;changeSelection(p);self.needsDisplay=YES;
 if([key isEqual:@"Spark"]&&!p->group)LMOpenSpark();
 else if([key isEqual:@"Process"]&&p->members.count&&e.clickCount==1)toggle(p);
 else if(e.clickCount==2){tabs.selectedSegment=1;tabChange();}
}
-(void)mouseDragged:(NSEvent*)e{
 if(!resizeKey)return;
 CGFloat x=[self convertPoint:e.locationInWindow fromView:nil].x;
 widths[resizeKey]=@(MAX(35,MIN(900,dragWidth+x-dragX)));[self fit];
}
-(void)mouseUp:(NSEvent*)e{
 resizeKey=nil;if(dragColumn<0||dragColumn>=(NSInteger)columns.count)return;
 CGFloat at=[self convertPoint:e.locationInWindow fromView:nil].x;
 NSString *key=columns[dragColumn];
 if(fabs(at-dragX)<7){
  asc=[key isEqual:sortKey]?!asc:[@[@"Process",@"User",@"Path",@"Directory"] containsObject:key];sortKey=key;dy=0;
 }else{
  CGFloat x=-dx;NSInteger to=0;
  for(NSString *k in columns){x+=colWidth(k);if(x>at)break;to++;}
  NSMutableArray *order=columns.mutableCopy;[order removeObjectAtIndex:dragColumn];[order insertObject:key atIndex:MIN((NSInteger)order.count,to)];columns=order;
 }
 dragColumn=-1;rebuild();
}
-(void)keyDown:(NSEvent *)e{
 if(selection&&selection->members.count&&(e.keyCode==123||e.keyCode==124)){
  BOOL opened=selection->group?[expanded containsObject:selection->identity]:![collapsed containsObject:selection->identity];
  if(opened==(e.keyCode==123))toggle(selection);return;
 }
 if(e.keyCode==36){LMOpenSpark();return;}
 if((e.keyCode==125||e.keyCode==126)&&rows.count){
  NSInteger i=selection?[rows indexOfObjectIdenticalTo:selection]:0;if(i==NSNotFound)i=0;
  i=MAX(0,MIN((NSInteger)rows.count-1,i+(e.keyCode==125?1:-1)));
  changeSelection(rows[i]);[self scrollRowToVisible:i];return;
 }
 [super keyDown:e];
}
-(NSMenu *)menuForEvent:(NSEvent*)e{
 NSInteger i=[self at:[self convertPoint:e.locationInWindow fromView:nil]];
 if(i>=0&&i<(NSInteger)rows.count){changeSelection(rows[i]);self.needsDisplay=YES;}
 return actions;
}
@end
