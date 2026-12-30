#import "Explorer.h"
#import <QuartzCore/QuartzCore.h>
#import <signal.h>
#import <sys/resource.h>
static NSWindow *win;
static NSTableView *table;
static NSScrollView *scroll,*details;
static NSTextView *text;
static NSSearchField *search;
static NSTextField *title,*subtitle,*summary,*counter,*ask;
static NSView *dashboard,*graphs,*divider;
static NSButton *pauseButton,*menuButton,*local,*sendButton,*stop,*reveal,*quit;
static NSPopUpButton *scope,*speed,*tools;
static NSSegmentedControl *grouping,*tabs;
static NSMutableSet *expanded,*collapsed;
static NSArray<Process *> *rows;
static NSString *sortKey=@"CPU",*chosen,*probeResult,*localResult;
static BOOL asc,paused,finished,rebuilding,immediate,showCore;
static int page,step,toolGeneration;
static double next,rate=2;
static Process *selection;
static NSArray<NSString *> *columns;
static NSMutableArray *extras;
static NSMenu *actions;
static double uptime(void){return NSProcessInfo.processInfo.systemUptime;}
static void rebuild(void),inspect(void),changeSelection(Process *p),configure(void),layout(void),toggle(Process *p),runProbe(void);
@interface LMPanel:NSView @end
@implementation LMPanel
-(BOOL)isFlipped{return YES;}
-(void)layout{[super layout];if(table)layout();}
@end
@interface LMChart:NSView @end
@implementation LMChart
-(BOOL)wantsUpdateLayer{return YES;}
-(void)updateLayer{if(self==dashboard||selection)LMGraphs(self,self==dashboard?nil:selection,page);else self.layer.contents=nil;}
-(void)mouseDown:(NSEvent *)e{
 if(self==dashboard)LMSelectPage(MIN(5,MAX(0,(int)(6*[self convertPoint:e.locationInWindow fromView:nil].x/self.bounds.size.width))));
}
@end
@interface LMTable:NSTableView @end
@implementation LMTable
-(void)keyDown:(NSEvent *)e{
 if(selection&&selection->members.count&&(e.keyCode==123||e.keyCode==124)){
  BOOL opened=selection->group?[expanded containsObject:selection->identity]:![collapsed containsObject:selection->identity];
  if(opened==(e.keyCode==123))toggle(selection);return;
 }
 if(e.keyCode==36){LMOpenSpark();return;}[super keyDown:e];
}
-(NSMenu *)menuForEvent:(NSEvent*)e{
 NSInteger row=[self rowAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
 if(row>=0&&row<rows.count)[self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
 return actions;
}
@end
@interface LMController:NSObject<NSTableViewDelegate,NSTableViewDataSource,NSWindowDelegate,NSSearchFieldDelegate,NSApplicationDelegate>
@end
static LMController *ctl;
static void setText(NSString *value){
 if(![text.string isEqual:value]){
  NSPoint point=details.contentView.bounds.origin;
  text.string=value?:@"";text.textColor=NSColor.labelColor;
  [details.contentView scrollToPoint:point];
 }
}
static void inspect(void){
 Process *p=selection;int tab=(int)tabs.selectedSegment;
 title.stringValue=p?LMTitle(p):@"Select a process";title.toolTip=p?p->path:nil;
 subtitle.stringValue=p?(p->group?F(@"%lu matching instances",p->members.count):F(@"PID %d    ·    %@    ·    %@",p->pid,p->user,p->active?LMCell(p,@"Signal"):@"Exited")):@"Live statistics and origin";
 graphs.hidden=tab!=0||!p;graphs.needsDisplay=YES;
 tools.hidden=tab!=2;ask.hidden=local.hidden=sendButton.hidden=stop.hidden=tab!=3;
 BOOL one=p&&p->active&&!p->group;
 reveal.enabled=p&&p->path.length;quit.enabled=one&&p->uid==getuid()&&p->pid!=getpid()&&p->pid>1&&p->readable;
 tools.enabled=one;local.enabled=one;sendButton.enabled=one&&!LMBusy(p);stop.enabled=p&&LMBusy(p);
 if(!p){setText(@"Select a row to see its history, parent process and available actions.");return;}
 if(tab==0)setText(showCore?LMCoreReport():LMInfo(p,0));
 else if(tab==1){if(!probeResult)probeResult=LMOrigin(p);setText(probeResult);}
 else if(tab==2)setText(probeResult?:(p->group?@"Expand the group and select an instance.":@"Choose a local diagnostic above. Results stay on this Mac."));
 else {
  NSString *answer=LMResponse(p);
  setText(p->group?@"Expand this group to investigate one process.":answer.length?answer:localResult?:@"Ask about CPU, memory or startup.\n\nLocal uses this Mac only. Ask Codex shows exactly what will be sent and asks for your approval for this instance.\n\nUse Stop to cancel a running investigation.");
 }
}
static void layout(void){
 NSSize z=win.contentView.bounds.size;double w=z.width,h=z.height,side=w>=1260?338:304,x=w-side;
 dashboard.frame=NSMakeRect(12,3,w-24,85);
 grouping.frame=NSMakeRect(13,96,220,27);scope.frame=NSMakeRect(242,96,139,27);
 search.frame=NSMakeRect(392,95,w-392-333,27);speed.frame=NSMakeRect(w-321,96,87,27);
 pauseButton.frame=NSMakeRect(w-231,95,81,28);menuButton.frame=NSMakeRect(w-148,95,136,28);
 scroll.frame=NSMakeRect(0,133,x,h-167);divider.frame=NSMakeRect(x,133,1,h-167);
 title.frame=NSMakeRect(x+15,146,side-30,24);subtitle.frame=NSMakeRect(x+15,173,side-30,19);
 tabs.frame=NSMakeRect(x+10,203,side-20,28);
 graphs.frame=NSMakeRect(x+16,243,side-32,129);
 tools.frame=NSMakeRect(x+13,245,side-26,27);
 ask.frame=NSMakeRect(x+14,242,side-28,27);
 local.frame=NSMakeRect(x+10,275,74,29);sendButton.frame=NSMakeRect(x+84,275,125,29);stop.frame=NSMakeRect(x+side-85,275,74,29);
 double top=tabs.selectedSegment==0?381:tabs.selectedSegment==1?242:tabs.selectedSegment==2?283:316;
 details.frame=NSMakeRect(x+11,top,side-18,MAX(52,h-86-top));text.textContainer.containerSize=NSMakeSize(side-39,CGFLOAT_MAX);
 reveal.frame=NSMakeRect(x+10,h-75,side/2-10,30);quit.frame=NSMakeRect(x+side/2,h-75,side/2-10,30);
 summary.frame=NSMakeRect(14,h-25,w-310,20);counter.frame=NSMakeRect(w-310,h-25,296,20);
 dashboard.needsDisplay=YES;graphs.needsDisplay=YES;
}
static void changeSelection(Process *p){
 if(![chosen isEqual:p?p->identity:@""]){toolGeneration++;probeResult=nil;localResult=nil;showCore=NO;[details.contentView scrollToPoint:NSZeroPoint];}
 selection=p;chosen=p?p->identity:nil;
 inspect();
}
static void configure(void){
 NSArray *dynamic=@[@[@"CPU",@"Memory",@"Threads",@"Signal",@"User",@"CPU time"],@[@"Memory",@"Peak",@"RSS",@"CPU",@"Signal",@"User"],@[@"Wake/s",@"CPU",@"CPU time",@"Threads",@"Signal"],@[@"I/O",@"Read/s",@"Write/s",@"Read",@"Written",@"CPU"],@[@"Traffic",@"In/s",@"Out/s",@"CPU",@"Memory",@"User"],@[@"CPU",@"Memory",@"Threads",@"User",@"Signal"]];
 NSMutableArray *cols=[@[@"Process",@"Spark",@"PID"] mutableCopy];
 [cols addObjectsFromArray:dynamic[page]];
 for(NSString *c in extras)if(![cols containsObject:c])[cols addObject:c];
 [cols addObject:@"Path"];columns=cols;
 for(NSTableColumn *c in table.tableColumns.copy)[table removeTableColumn:c];
 for(NSString *key in cols){
  NSTableColumn *c=[[NSTableColumn alloc] initWithIdentifier:key];
  c.title=[key isEqual:@"Spark"]?@"✦":[key isEqual:@"CPU"]?@"% CPU":key;
  c.width=[key isEqual:@"Process"]?230:[key isEqual:@"Spark"]?33:[key isEqual:@"PID"]?58:[key isEqual:@"Path"]||[key isEqual:@"Directory"]?340:[key isEqual:@"Signal"]?96:80;
  c.minWidth=MIN(c.width,50);
  NSTextFieldCell *cell=[NSTextFieldCell new];cell.editable=NO;cell.lineBreakMode=NSLineBreakByTruncatingMiddle;
  cell.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
  if(![@[@"Process",@"Path",@"Directory",@"User",@"Signal",@"Status"] containsObject:key])cell.alignment=NSTextAlignmentRight;
  if([key isEqual:@"Spark"]){cell.alignment=NSTextAlignmentCenter;cell.textColor=NSColor.systemPurpleColor;cell.font=[NSFont systemFontOfSize:17];}
  c.dataCell=cell;
  if(![key isEqual:@"Spark"])c.sortDescriptorPrototype=[NSSortDescriptor sortDescriptorWithKey:key ascending:[key isEqual:@"Process"]];
  [table addTableColumn:c];
 }
 rebuilding=YES;table.sortDescriptors=@[[NSSortDescriptor sortDescriptorWithKey:sortKey ascending:asc]];rebuilding=NO;
}
static void rebuild(void){
 if(rebuilding)return;
 rebuilding=YES;
 NSString *old=chosen;
 if(monitorMode==1&&requested.intValue>0){
  Process *q=byID[@(requested.intValue)];
  if(q){old=q->identity;[expanded addObject:[@"group:" stringByAppendingString:q->key]];search.stringValue=@"";[scope selectItemAtIndex:0];[collapsed removeAllObjects];}
 }
 rows=LMRows(live,search.stringValue,(int)scope.indexOfSelectedItem,(int)grouping.selectedSegment,sortKey,asc,grouping.selectedSegment==2?collapsed:expanded);
 NSInteger idx=-1,total=0;
 for(Process *p in live)total+=p->threads;
 if(old)for(NSUInteger i=0;i<rows.count;i++)if([rows[i]->identity isEqual:old]){idx=i;break;}
 if(idx<0&&!old&&rows.count)idx=0;
 if(idx<0&&selection&&selection->active&&!selection->group&&[selection->identity isEqual:old]){
  for(NSUInteger i=0;i<rows.count;i++)if(rows[i]->group&&[rows[i]->key isEqual:selection->key]){idx=i;break;}
 }
 NSPoint offset=scroll.contentView.bounds.origin;
 [table reloadData];
 if(idx>=0){
  [table selectRowIndexes:[NSIndexSet indexSetWithIndex:idx] byExtendingSelection:NO];
  changeSelection(rows[idx]);
 }else{
  [table deselectAll:nil];
  if(selection&&![selection->identity isEqual:old])changeSelection(nil);
  else if(selection&&!selection->active){inspect();}
  else changeSelection(nil);
 }
 if(requested.intValue>0&&idx>=0)[table scrollRowToVisible:idx];else [scroll.contentView scrollToPoint:offset];
 if(monitorMode==1)requested=@"";
 counter.stringValue=F(@"%@%lu processes    ·    %ld threads",paused?@"Paused    ·    ":@"",live.count,total);
 summary.stringValue=LMSummary(page);
 rebuilding=NO;
}
void LMSelectPage(int i){
 page=i;sortKey=@[@"CPU",@"Memory",@"Wake/s",@"I/O",@"Traffic",@"CPU"][page];asc=NO;showCore=NO;
 configure();dashboard.needsDisplay=YES;rebuild();immediate=YES;
}
static void toggle(Process *p){
 if(!p||!p->members.count)return;
 NSMutableSet *state=p->group?expanded:collapsed;
 if([state containsObject:p->identity])[state removeObject:p->identity];else [state addObject:p->identity];
 rebuild();
}
static void tabChange(void){
 probeResult=nil;toolGeneration++;showCore=NO;[tools selectItemAtIndex:0];
 if(tabs.selectedSegment==1||tabs.selectedSegment==3)LMServices();
 [details.contentView scrollToPoint:NSZeroPoint];layout();inspect();
}
void LMOpenSpark(void){[tabs setSelectedSegment:3];tabChange();[win makeFirstResponder:ask];}
static void runProbe(void){
 if(!selection||tools.indexOfSelectedItem<1)return;
 int token=++toolGeneration;
 probeResult=@"Measuring locally…";inspect();
 LMProbe(selection,tools.titleOfSelectedItem,^(NSString *s){if(token==toolGeneration){probeResult=s;inspect();}});
}
static void confirmSignal(int sig){
 Process *p=selection;
 if(!p||p->group||p->pid==getpid()||p->uid!=getuid()||p->pid<=1||!LMCurrent(p)){NSBeep();return;}
 NSString *token=p->identity;
 NSAlert *a=[NSAlert new];
 NSString *label=sig==SIGKILL?@"Force Quit":sig==SIGTERM?@"Quit":sig==SIGSTOP?@"Suspend":sig==SIGCONT?@"Resume":sig==SIGHUP?@"Hang Up":sig==SIGINT?@"Interrupt":@"Send Signal";
 a.messageText=F(@"%@ %@ (PID %d)?",label,p->name,p->pid);
 a.informativeText=F(@"%@\n%@\n\nThis affects this instance only. Unsaved work may be lost. A service manager may restart it.",p->path,p->job);
 [a addButtonWithTitle:@"Cancel"];[a addButtonWithTitle:label];
 if([a runModal]!=NSAlertSecondButtonReturn)return;
 struct proc_bsdinfo b={};
 if(![token isEqual:p->identity]||!LMCurrent(p)||proc_pidinfo(p->pid,PROC_PIDTBSDINFO,0,&b,sizeof b)!=sizeof b||b.pbi_uid!=getuid()||kill(p->pid,sig)!=0){
  NSAlert *e=[NSAlert new];e.messageText=@"The process changed, exited or denied this action.";[e runModal];
 }
 immediate=YES;
}

@implementation LMController
-(NSInteger)numberOfRowsInTableView:(NSTableView*)t{return rows.count;}
-(id)tableView:(NSTableView*)t objectValueForTableColumn:(NSTableColumn*)c row:(NSInteger)i{
 if(i<0||i>=rows.count)return @"";
 Process *p=rows[i];NSString *col=c.identifier;
 if([col isEqual:@"Process"]){
  BOOL open=p->group?[expanded containsObject:p->identity]:![collapsed containsObject:p->identity];
  NSString *pad=[@"" stringByPaddingToLength:MIN(22,2*p->depth) withString:@"  " startingAtIndex:0];
  return F(@"%@%@%@",pad,p->members.count?(open?@"▾  ":@"▸  "):@"    ",LMTitle(p));
 }
 return LMCell(p,col);
}
-(void)tableView:(NSTableView *)t willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)c row:(NSInteger)i{
 if(i<0||i>=rows.count)return;
 Process *p=rows[i];
 if([c.identifier isEqual:@"Process"])[cell setFont:[NSFont systemFontOfSize:13 weight:p->group?NSFontWeightSemibold:NSFontWeightRegular]];
 if([c.identifier isEqual:@"Signal"])[cell setTextColor:p->state>=3?NSColor.systemOrangeColor:p->state==1?NSColor.systemBlueColor:NSColor.secondaryLabelColor];
}
-(NSString*)tableView:(NSTableView*)t toolTipForCell:(NSCell*)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn*)c row:(NSInteger)i mouseLocation:(NSPoint)pt{
 if(i<0||i>=rows.count)return nil;
 Process *p=rows[i];return [c.identifier isEqual:@"Spark"]?@"Inspect locally or approve a Codex question":F(@"%@\n%@\n%@",p->path,p->job,p->cwd);
}
-(void)tableView:(NSTableView*)t sortDescriptorsDidChange:(NSArray*)old{
 if(rebuilding||!t.sortDescriptors.count)return;
 sortKey=t.sortDescriptors.firstObject.key;asc=t.sortDescriptors.firstObject.ascending;rebuild();
}
-(void)tableViewSelectionDidChange:(NSNotification*)n{
 if(rebuilding)return;
 NSInteger i=table.selectedRow;changeSelection(i>=0&&i<rows.count?rows[i]:nil);
}
-(void)clicked:(id)sender{
 NSInteger i=table.clickedRow,c=table.clickedColumn;if(i<0||i>=rows.count||c<0)return;
 Process *p=rows[i];NSString *key=table.tableColumns[c].identifier;
 if([key isEqual:@"Spark"]&&!p->group){changeSelection(p);LMOpenSpark();}
 else if([key isEqual:@"Process"]&&p->members.count)toggle(p);
}
-(void)doubleClick:(id)sender{if(selection&&!selection->group){tabs.selectedSegment=1;tabChange();}}
-(void)controlTextDidChange:(NSNotification *)note{if(note.object==search)rebuild();}
-(void)filter:(id)o{rebuild();}
-(void)tab:(id)o{tabChange();}
-(void)speed:(id)o{rate=(double[]){1,2,5,10}[speed.indexOfSelectedItem];immediate=YES;}
-(void)pause:(id)o{paused=!paused;pauseButton.title=paused?@"Resume":@"Pause";immediate=YES;rebuild();}
-(void)probe:(id)o{runProbe();}
-(void)local:(id)o{if(selection){localResult=LMAnswer(selection,ask.stringValue);setText(localResult);}}
-(void)ask:(id)o{if(selection)LMAsk(selection,ask.stringValue);inspect();}
-(void)stop:(id)o{if(selection)LMStop(selection);inspect();}
-(void)reveal:(id)o{if(selection&&selection->path.length)[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:selection->path]]];}
-(void)quit:(id)o{confirmSignal(SIGTERM);}
-(void)menu:(id)o{[actions popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,menuButton.bounds.size.height+3) inView:menuButton];}
-(void)command:(NSMenuItem*)item{
 int tag=(int)item.tag;
 if(tag>=100&&tag<200){confirmSignal(tag-100);return;}
 if(tag==1){LMOpenSpark();return;}
 if(tag==2){LMExport(live);return;}
 if(tag==3){[self reveal:nil];return;}
 if(tag==4){[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@"/System/Applications/Utilities/Activity Monitor.app"]];return;}
 if(tag==5){[win makeFirstResponder:search];return;}
 if(tag==6){tabs.selectedSegment=0;tabChange();showCore=YES;inspect();return;}
 if(tag==7){
  [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.LoginItems-Settings.extension"]];return;
 }
 if(tag==8){
  item.state=!item.state;[NSUserDefaults.standardUserDefaults setBool:item.state==0 forKey:@"NoProcessHistory"];LMHistory();return;
 }
 if(tag==9){
  [expanded removeAllObjects];[collapsed removeAllObjects];rebuild();return;
 }
 if(tag==10){[win performClose:nil];return;}
 if(tag==11){[NSPasteboard.generalPasteboard clearContents];[NSPasteboard.generalPasteboard setString:text.string forType:NSPasteboardTypeString];return;}
 if(tag==12){[self pause:nil];return;}
 if(tag==13){if(selection)toggle(selection);return;}
 if(tag==14){tabs.selectedSegment=1;tabChange();return;}
 if(tag==15){[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Sharing-Settings.extension"]];return;}
 if(tag==16){[self coreWindow];return;}
 if(tag>=200){
  item.state=!item.state;if(item.state)[extras addObject:item.title];else [extras removeObject:item.title];
  configure();rebuild();
 }
}
-(void)coreWindow{tabs.selectedSegment=0;tabChange();showCore=YES;inspect();}
-(void)windowWillClose:(NSNotification*)n{if(n.object==win)finished=YES;}
-(NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender{finished=YES;return NSTerminateCancel;}
@end
static NSMenuItem *add(NSMenu *m,NSString *s,int tag,NSString *key){
 NSMenuItem *i=[m addItemWithTitle:s action:@selector(command:) keyEquivalent:key];i.target=ctl;i.tag=tag;return i;
}
static void initMenus(void){
 NSMenu *main=[NSMenu new];NSMenu *app=[NSMenu new];
 [main addItemWithTitle:@"Love Monitor" action:nil keyEquivalent:@""].submenu=app;
 add(app,@"Close System Monitor",10,@"q");
 NSMenu *file=[NSMenu new];[main addItemWithTitle:@"File" action:nil keyEquivalent:@""].submenu=file;
 add(file,@"Export All Processes…",2,@"s");add(file,@"Close",10,@"w");
 NSMenu *edit=[NSMenu new];[main addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu=edit;
 [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
 [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
 [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
 [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];add(edit,@"Find Process",5,@"f");
 actions=[NSMenu new];[main addItemWithTitle:@"Process" action:nil keyEquivalent:@""].submenu=actions;
 add(actions,@"✦  Ask about this process…",1,@"i");add(actions,@"Show Origin",14,@"o");add(actions,@"Expand / Collapse",13,@"");
 add(actions,@"Reveal Executable",3,@"r");add(actions,@"Copy Inspector",11,@"");
 [actions addItem:NSMenuItem.separatorItem];
 NSMenu *signals=[NSMenu new];[actions addItemWithTitle:@"Send Signal" action:nil keyEquivalent:@""].submenu=signals;
 add(signals,@"Quit (TERM)…",100+SIGTERM,@"");add(signals,@"Force Quit (KILL)…",100+SIGKILL,@"");
 add(signals,@"Interrupt (INT)…",100+SIGINT,@"");add(signals,@"Hang Up (HUP)…",100+SIGHUP,@"");
 add(signals,@"Suspend (STOP)…",100+SIGSTOP,@"");add(signals,@"Resume (CONT)…",100+SIGCONT,@"");
 NSMenu *cols=[NSMenu new];[actions addItemWithTitle:@"Additional Columns" action:nil keyEquivalent:@""].submenu=cols;
 for(NSString *s in @[@"Parent",@"Status",@"Priority",@"Age",@"Directory",@"Faults",@"Mean CPU",@"Peak CPU",@"Instances",@"RSS",@"Read",@"Written",@"Wake/s",@"CPU time",@"Signal",@"User",@"Threads"])add(cols,s,200,@"");
 add(actions,@"Reset Expansion",9,@"");add(actions,@"Logical Core Load",6,@"l");
 add(actions,@"Pause / Resume",12,@"p");add(actions,@"Export All Processes…",2,@"");
 add(actions,@"Record 14-Day Family History",8,@"").state=![NSUserDefaults.standardUserDefaults boolForKey:@"NoProcessHistory"];
 [actions addItem:NSMenuItem.separatorItem];
 add(actions,@"Login Items…",7,@"");add(actions,@"Content Caching Settings…",15,@"");add(actions,@"Open Apple Activity Monitor",4,@"");
 NSApp.mainMenu=main;
}
static id child(NSView *v){[win.contentView addSubview:v];return v;}
static NSButton *button(NSString *s,SEL a){return child([NSButton buttonWithTitle:s target:ctl action:a]);}
static NSTextField *lab(int size,BOOL bold){
 NSTextField *l=child([NSTextField labelWithString:@""]);l.font=[NSFont systemFontOfSize:size weight:bold?NSFontWeightSemibold:NSFontWeightRegular];
 l.lineBreakMode=NSLineBreakByTruncatingMiddle;if(!bold)l.textColor=NSColor.secondaryLabelColor;return l;
}
static NSPopUpButton *popup(NSArray *strings,SEL sel){
 NSPopUpButton *p=child([NSPopUpButton new]);[p addItemsWithTitles:strings];p.target=ctl;p.action=sel;return p;
}
static NSSegmentedControl *segments(NSArray *labels,SEL sel){
 NSSegmentedControl *v=child([NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne target:ctl action:sel]);
 v.selectedSegment=0;v.segmentStyle=NSSegmentStyleRounded;v.font=[NSFont systemFontOfSize:12];return v;
}
void LMStartView(void){
 ctl=[LMController new];NSApp.delegate=ctl;initMenus();expanded=[NSMutableSet new];collapsed=[NSMutableSet new];extras=[NSMutableArray new];
 NSRect visible=NSScreen.mainScreen.visibleFrame;
 NSRect r=NSMakeRect(0,0,MIN(1192,visible.size.width-32),MIN(732,visible.size.height-60));
 win=[[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
 win.releasedWhenClosed=NO;win.delegate=ctl;win.title=@"System Monitor   ·   Love Menus";win.contentView=[LMPanel new];win.contentMinSize=NSMakeSize(970,590);[win center];
 dashboard=child([LMChart new]);dashboard.wantsLayer=YES;dashboard.toolTip=@"Select a metric to change the process table";
 graphs=child([LMChart new]);graphs.wantsLayer=YES;
 grouping=segments(@[@"Groups",@"List",@"Tree"],@selector(filter:));
 scope=popup(@[@"All Processes",@"My Processes",@"Other Users",@"Active",@"High Load",@"New Here",@"Applications",@"Seen Before"],@selector(filter:));
 search=child([NSSearchField new]);search.placeholderString=@"Name, path, user or PID";search.delegate=ctl;search.target=ctl;search.action=@selector(filter:);
 speed=popup(@[@"1 sec",@"2 sec",@"5 sec",@"10 sec"],@selector(speed:));[speed selectItemAtIndex:1];
 pauseButton=button(@"Pause",@selector(pause:));menuButton=button(@"Actions  ⌄",@selector(menu:));
 divider=child([NSView new]);divider.wantsLayer=YES;divider.layer.backgroundColor=NSColor.separatorColor.CGColor;
 title=lab(17,YES);subtitle=lab(12,NO);summary=lab(12,NO);counter=lab(12,NO);counter.alignment=NSTextAlignmentRight;
 tabs=segments(@[@"Vitals",@"Origin",@"Tools",@"✦ Spark"],@selector(tab:));
 tools=popup(@[@"Run local diagnostic…",@"Open files",@"Ports",@"Footprint",@"Memory map",@"Sample"],@selector(probe:));
 ask=child([NSTextField new]);ask.placeholderString=@"Ask about this PID…";ask.target=ctl;ask.action=@selector(local:);
 local=button(@"Local",@selector(local:));sendButton=button(@"Ask Codex…",@selector(ask:));stop=button(@"Stop",@selector(stop:));
 reveal=button(@"Show in Finder",@selector(reveal:));quit=button(@"Quit Process…",@selector(quit:));
 details=child([NSScrollView new]);details.hasVerticalScroller=YES;details.autohidesScrollers=YES;details.drawsBackground=NO;
 text=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,266,120)];text.editable=NO;text.selectable=YES;
 text.drawsBackground=NO;text.font=[NSFont systemFontOfSize:13];text.verticallyResizable=YES;text.autoresizingMask=NSViewWidthSizable;
 text.textContainer.widthTracksTextView=YES;details.documentView=text;
 scroll=child([NSScrollView new]);scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;scroll.autohidesScrollers=YES;
 table=[[LMTable alloc] initWithFrame:NSZeroRect];table.usesAlternatingRowBackgroundColors=YES;table.rowHeight=24;table.style=NSTableViewStylePlain;
 table.columnAutoresizingStyle=NSTableViewNoColumnAutoresizing;table.allowsColumnReordering=YES;table.allowsColumnResizing=YES;
 table.allowsMultipleSelection=NO;table.dataSource=ctl;table.delegate=ctl;table.target=ctl;table.action=@selector(clicked:);table.doubleAction=@selector(doubleClick:);
 configure();scroll.documentView=table;layout();inspect();
 if(monitorMode==1){
  [win setFrameAutosaveName:@"Monitor12"];[NSApp activateIgnoringOtherApps:YES];[win makeKeyAndOrderFront:nil];
 }else{win.ignoresMouseEvents=YES;win.level=kCGDesktopWindowLevel-1;[win orderBack:nil];}
}
void LMRender(const double *v,const double *cores,size_t n){
 step++;LMFeed(v,cores,(int)n);
 if(page==4)LMNetwork();
 rebuild();dashboard.needsDisplay=YES;
 next=uptime()+(monitorMode==3?.18:rate);
 if(monitorMode>1){
  [win displayIfNeeded];[CATransaction flush];
  fprintf(stderr,"frame=%d window=%ld rows=%lu page=%d physical=%.2f peak=%.2f\n",step,win.windowNumber,rows.count,page,lm_footprint(false)/1048576.,lm_footprint(true)/1048576.);
 }
}
void LMTestView(void){
 if(step==3){search.stringValue=@"zsh";rebuild();}
 if(step==4){search.stringValue=@"";grouping.selectedSegment=1;rebuild();}
 if(step==5){grouping.selectedSegment=2;rebuild();}
 if(step==6){grouping.selectedSegment=0;[table scrollRowToVisible:MIN((NSInteger)rows.count-1,30)];}
 if(step>=7&&step<=12)LMSelectPage(step-7);
 if(step==13){tabs.selectedSegment=1;tabChange();}
 if(step==14){tabs.selectedSegment=2;tabChange();}
 if(step==15){LMOpenSpark();}
 if(step==16){tabs.selectedSegment=0;tabChange();LMSelectPage(0);}
 if(!live.count||(!rows.count&&step!=3))failures++;
}
int LMPoll(void){
 if(monitorMode==3&&step>=20)return 0;
 if(monitorMode==5&&step>=MAX(3,MIN(120,requested.intValue)))return 0;
 while(!finished)@autoreleasepool{
  if(LMSparkPending())return 2;
  if(monitorMode==1&&requested.intValue>0){rebuild();[win makeKeyAndOrderFront:nil];}
  double now=uptime();
  if(!paused&&(immediate||now>=next)){
   if(monitorMode==3)LMTestView();
   immediate=NO;return 1;
  }
  NSTimeInterval wait=paused?0.5:MAX(0,MIN(.5,next-now));
  NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:wait] inMode:NSDefaultRunLoopMode dequeue:YES];
  if(e)[NSApp sendEvent:e];
  [NSApp updateWindows];
 }
 return 0;
}
void LMSparkRefresh(void){if(tabs.selectedSegment==3)inspect();}
