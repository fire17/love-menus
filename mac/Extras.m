#import "Host.h"
#import <EventKit/EventKit.h>
#import <UserNotifications/UserNotifications.h>

static NSUserDefaults *prefs;
static NSMutableArray *clocks;
static NSDate *selectedDate,*gridStart;
static EKEventStore *events;
static NSTimeInterval nextEvents,nextWeather,nextIP;
static NSURLSession *session;
static NSDictionary *place;
static NSInteger requestID;
static BOOL checking,loading;
static NSString *timeString(NSDate *date,NSString *pattern,NSTimeZone *tz) {
  static NSMutableDictionary *formatters;
  if(!formatters)formatters=[NSMutableDictionary new];
  NSString *key=F(@"%@-%@",pattern,tz.name?:@"local");
  NSDateFormatter *format=formatters[key];
  if(!format){
    format=[NSDateFormatter new];format.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.dateFormat=pattern;
    if(tz)format.timeZone=tz;
    formatters[key]=format;
  }
  return [format stringFromDate:date];
}
static void calendarData(void){
  NSCalendar *cal=[[NSCalendar alloc]initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  NSDate *today=[cal startOfDayForDate:NSDate.date];
  NSDate *target=selectedDate?:today;
  NSDateComponents *ym=[cal components:NSCalendarUnitYear|NSCalendarUnitMonth fromDate:target];
  NSDate *first=[cal dateFromComponents:ym];
  NSInteger shift=([cal component:NSCalendarUnitWeekday fromDate:first]+5)%7;
  gridStart=[cal dateByAddingUnit:NSCalendarUnitDay value:-shift toDate:first options:0];
  D[@"month"]=[timeString(target,@"MMMM yyyy",nil) uppercaseString];
  D[@"selected"]=timeString(target,@"EEEE, MMMM d",nil);
  D[@"first"]=@(shift);D[@"days"]=@([cal rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:target].length);
  D[@"today"]=@([cal isDate:today equalToDate:target toUnitGranularity:NSCalendarUnitMonth]?[cal component:NSCalendarUnitDay fromDate:today]:0);
  D[@"day"]=@([cal component:NSCalendarUnitDay fromDate:target]);
  EKAuthorizationStatus permission=testMode?EKAuthorizationStatusNotDetermined:[EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
  if(permission==EKAuthorizationStatusFullAccess){
    if(!events)events=[EKEventStore new];
    D[@"canRead"]=@1;
    if(NSDate.timeIntervalSinceReferenceDate>nextEvents){
      nextEvents=NSDate.timeIntervalSinceReferenceDate+45;
      NSDate *end=[cal dateByAddingUnit:NSCalendarUnitDay value:42 toDate:gridStart options:0];
      NSArray *items=[events eventsMatchingPredicate:[events predicateForEventsWithStartDate:gridStart endDate:end calendars:nil]];
      items=[items sortedArrayUsingComparator:^NSComparisonResult(EKEvent *a,EKEvent *b){return [a.startDate compare:b.startDate];}];
      for(int i=0;i<42;i++)D[F(@"event%d",i)]=@0;
      int k=0;
      NSDate *tomorrow=[cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:target options:0];
      for(EKEvent *event in items){
        NSInteger a=[cal components:NSCalendarUnitDay fromDate:gridStart toDate:[cal startOfDayForDate:event.startDate] options:0].day;
        NSInteger b=[cal components:NSCalendarUnitDay fromDate:gridStart toDate:[cal startOfDayForDate:[event.endDate dateByAddingTimeInterval:-1]] options:0].day;
        for(NSInteger j=MAX(0,a);j<=MIN(41,MAX(b,a));j++)D[F(@"event%ld",(long)j)]=@1;
        if(k<20 && [event.startDate compare:tomorrow]==NSOrderedAscending && [event.endDate compare:target]==NSOrderedDescending){
          D[F(@"eventTitle%d",k)]=event.title?:@"Calendar event";
          D[F(@"eventTime%d",k++)]=event.isAllDay?@"All day":timeString(event.startDate,@"HH:mm",nil);
        }
      }
      D[@"eventCount"]=@(k);
    }
  }else{
    D[@"canRead"]=@0; D[@"eventCount"]=@0;
    D[@"eventAccess"]=permission==EKAuthorizationStatusDenied?@"Open Privacy Settings":@"Connect Calendars";
  }
  D[@"clockCount"]=@(clocks.count);
  int i=0;
  for(NSDictionary *entry in clocks){
    NSTimeZone *zone=[NSTimeZone timeZoneWithName:entry[@"tz"]];
    D[F(@"name%d",i)]=entry[@"name"];D[F(@"world%d",i)]=timeString(NSDate.date,@"EEE   HH:mm",zone);
    D[F(@"zone%d",i++)]=zone.abbreviation;
  }
}
static void fetch(NSString *url,void (^done)(NSData *)){
  NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
  [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *r,NSError *e){
    BOOL ok=!e && [(NSHTTPURLResponse*)r statusCode]==200 && data.length<3000000;
    dispatch_async(dispatch_get_main_queue(),^{done(ok?data:nil);postAction(998);});
  }] resume];
}
static NSDictionary *json(NSData *data){
  if(!data)return nil;
  id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
  return [parsed isKindOfClass:NSDictionary.class]?parsed:nil;
}
static id at(NSDictionary *d,NSString *field,NSUInteger index){
  NSArray *arr=d[field];if(![arr isKindOfClass:NSArray.class]||index>=arr.count||arr[index]==NSNull.null)return nil;
  return arr[index];
}
static void forecast(NSDictionary *doc){
  NSDictionary *c=doc[@"current"],*h=doc[@"hourly"],*d=doc[@"daily"];
  if(![c isKindOfClass:NSDictionary.class]||![h isKindOfClass:NSDictionary.class]||![d isKindOfClass:NSDictionary.class]||!at(h,@"temperature_2m",30)||!at(d,@"time",6)){
    D[@"forecastStatus"]=@"Forecast unavailable. Click to retry.";nextWeather=NSDate.timeIntervalSinceReferenceDate+300;return;
  }
  D[@"outside"]=c[@"temperature_2m"];D[@"condition"]=c[@"weather_code"];D[@"wind"]=c[@"wind_speed_10m"];
  D[@"feels"]=c[@"apparent_temperature"];D[@"humidity"]=c[@"relative_humidity_2m"];D[@"dew"]=c[@"dew_point_2m"];
  D[@"pressureHpa"]=c[@"pressure_msl"];D[@"windDirection"]=c[@"wind_direction_10m"];D[@"daytime"]=c[@"is_day"];
  D[@"forecastStatus"]=@"";
  NSTimeZone *tz=[NSTimeZone timeZoneWithName:doc[@"timezone"]?:@"UTC"];
  NSInteger start=0;
  while(start<24 && [at(h,@"time",start+1) doubleValue]<=[c[@"time"] doubleValue])start++;
  D[@"updated"]=timeString([NSDate dateWithTimeIntervalSince1970:[c[@"time"] doubleValue]],@"HH:mm z",tz);
  D[@"uv"]=at(h,@"uv_index",start);D[@"visibility"]=at(h,@"visibility",start);
  D[@"sunup"]=timeString([NSDate dateWithTimeIntervalSince1970:[at(d,@"sunrise",0) doubleValue]],@"HH:mm",tz);
  D[@"sundown"]=timeString([NSDate dateWithTimeIntervalSince1970:[at(d,@"sunset",0) doubleValue]],@"HH:mm",tz);
  for(int j=0;j<24;j++){
    NSInteger i=start+j;
    D[F(@"hh%d",j)]=timeString([NSDate dateWithTimeIntervalSince1970:[at(h,@"time",i) doubleValue]],@"HH:mm",tz);
    D[F(@"ht%d",j)]=at(h,@"temperature_2m",i);
    D[F(@"hc%d",j)]=at(h,@"weather_code",i);D[F(@"hd%d",j)]=at(h,@"is_day",i);
    D[F(@"rain%d",j)]=at(h,@"precipitation_probability",i);
    D[F(@"cloud%d",j)]=at(h,@"cloud_cover",i);D[F(@"vis%d",j)]=at(h,@"visibility",i);
    D[F(@"humid%d",j)]=at(h,@"relative_humidity_2m",i);
    D[F(@"wind%d",j)]=at(h,@"wind_speed_10m",i);
  }
  for(int j=0;j<7;j++){
    D[F(@"dow%d",j)]=timeString([NSDate dateWithTimeIntervalSince1970:[at(d,@"time",j) doubleValue]+43200],@"EEEE",tz);
    D[F(@"dc%d",j)]=at(d,@"weather_code",j);D[F(@"low%d",j)]=at(d,@"temperature_2m_min",j);
    D[F(@"high%d",j)]=at(d,@"temperature_2m_max",j);D[F(@"drain%d",j)]=at(d,@"precipitation_probability_max",j);
  }
}
static void requestForecast(void){
  if(!place||loading)return;
  loading=YES;NSInteger generation=++requestID;
  nextWeather=NSDate.timeIntervalSinceReferenceDate+1800;
  D[@"forecastStatus"]=@"Updating forecast…";
  NSString *url=F(@"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&timezone=auto&timeformat=unixtime&current=temperature_2m,weather_code,wind_speed_10m,apparent_temperature,relative_humidity_2m,dew_point_2m,pressure_msl,wind_direction_10m,is_day&hourly=temperature_2m,weather_code,is_day,precipitation_probability,cloud_cover,visibility,relative_humidity_2m,wind_speed_10m,uv_index&daily=sunrise,sunset,weather_code,temperature_2m_min,temperature_2m_max,precipitation_probability_max",[place[@"latitude"] doubleValue],[place[@"longitude"] doubleValue]);
  fetch(url,^(NSData *data){if(generation!=requestID)return;loading=NO;forecast(json(data));});
}
static void ip(void){
  if(checking)return;
  checking=YES;nextIP=NSDate.timeIntervalSinceReferenceDate+600;
  D[@"ipStatus"]=@"Checking…";
  fetch(@"https://api.ipify.org?format=json",^(NSData *data){
    checking=NO;
    NSString *value=json(data)[@"ip"];
    if(value){D[@"ip"]=value;D[@"ipStatus"]=@"";}else D[@"ipStatus"]=@"Retry";
  });
}
static void weatherCity(void){
  NSAlert *a=[NSAlert new];a.messageText=@"Choose a weather location";
  a.informativeText=@"Open-Meteo receives the city you enter and the coordinates of your selected result. Forecasts refresh twice an hour.";
  NSTextField *input=[NSTextField textFieldWithString:@""];input.frame=NSMakeRect(0,0,298,25);input.placeholderString=@"City or postal code";a.accessoryView=input;
  [a addButtonWithTitle:@"Search"];[a addButtonWithTitle:@"Cancel"];if(place)[a addButtonWithTitle:@"Remove location"];
  a.window.initialFirstResponder=input;
  NSModalResponse result=[a runModal];
  if(result==NSAlertThirdButtonReturn){
    requestID++;loading=NO;place=nil;[prefs removeObjectForKey:@"weatherLocation"];
    for(NSString *k in @[@"city",@"outside",@"forecastStatus",@"wind",@"rain0"])[D removeObjectForKey:k];
    return;
  }
  if(result!=NSAlertFirstButtonReturn||input.stringValue.length<2)return;
  D[@"forecastStatus"]=@"Searching…";
  NSString *term=[input.stringValue stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
  NSInteger generation=++requestID;loading=NO;nextWeather=NSDate.timeIntervalSinceReferenceDate+1800;
  fetch(F(@"https://geocoding-api.open-meteo.com/v1/search?name=%@&count=10&language=en&format=json",term),^(NSData *data){
    if(generation!=requestID)return;
    NSArray *results=json(data)[@"results"];
    if(!results.count){D[@"forecastStatus"]=@"No results. Try a different city.";return;}
    D[@"locations"]=results;postAction(511);
  });
}
static void pickCity(void){
  NSArray *results=D[@"locations"];if(!results.count)return;
  NSAlert *a=[NSAlert new];a.messageText=@"Weather location";
  NSPopUpButton *list=[[NSPopUpButton alloc]initWithFrame:NSMakeRect(0,0,320,28)];
  for(NSDictionary *r in results)[list addItemWithTitle:F(@"%@, %@ · %@",r[@"name"],r[@"admin1"]?:r[@"country_code"],r[@"country"]?:@"")];
  a.accessoryView=list;[a addButtonWithTitle:@"Use location"];[a addButtonWithTitle:@"Cancel"];
  [NSApp activateIgnoringOtherApps:YES];
  if([a runModal]==NSAlertFirstButtonReturn){
    NSDictionary *row=results[list.indexOfSelectedItem];
    place=@{@"city":row[@"name"],@"latitude":row[@"latitude"],@"longitude":row[@"longitude"]};
    [prefs setObject:place forKey:@"weatherLocation"];D[@"city"]=place[@"city"];[D removeObjectForKey:@"outside"];requestForecast();
  }else D[@"forecastStatus"]=@"";
  [D removeObjectForKey:@"locations"];
}
static void worldClock(long idx){
  if(idx>=0&&idx>=(long)clocks.count)return;
  NSAlert *a=[NSAlert new];a.messageText=idx<0?@"Add world clock":@"Edit world clock";
  NSView *v=[[NSView alloc]initWithFrame:NSMakeRect(0,0,305,65)];
  NSTextField *input=[NSTextField textFieldWithString:idx<0?@"":clocks[idx][@"name"]];input.placeholderString=@"Custom name (optional)";input.frame=NSMakeRect(0,35,305,25);
  NSPopUpButton *zones=[[NSPopUpButton alloc]initWithFrame:NSMakeRect(0,0,305,27)];
  [zones addItemsWithTitles:[NSTimeZone.knownTimeZoneNames sortedArrayUsingSelector:@selector(compare:)]];
  [zones selectItemWithTitle:idx<0?NSTimeZone.localTimeZone.name:clocks[idx][@"tz"]];
  [v addSubview:input];[v addSubview:zones];a.accessoryView=v;
  [a addButtonWithTitle:@"Save"];[a addButtonWithTitle:@"Cancel"];if(idx>=0)[a addButtonWithTitle:@"Remove"];
  NSModalResponse choice=[a runModal];
  if(choice==NSAlertFirstButtonReturn){
    NSString *zone=zones.titleOfSelectedItem;
    NSString *name=input.stringValue.length?input.stringValue:[zone.lastPathComponent stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    clocks[idx<0?clocks.count:(NSUInteger)idx]=@{@"name":name,@"tz":zone};
  }else if(choice==NSAlertThirdButtonReturn && idx>=0)[clocks removeObjectAtIndex:idx];
  [prefs setObject:clocks forKey:@"cities"];
}
void actionExtra(long tag){
  if(tag==500)ip();
  if(tag==501){
    D[@"latency"]=@"Testing…";double start=NSProcessInfo.processInfo.systemUptime;
    fetch(@"https://www.cloudflare.com/cdn-cgi/trace",^(NSData *data){
      D[@"latency"]=data?F(@"%.0f ms",1000*(NSProcessInfo.processInfo.systemUptime-start)):@"Retry";
    });
  }
  if(tag==510)weatherCity();
  if(tag==511)pickCity();
  if(tag==512)requestForecast();
  if(tag==513)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://open-meteo.com/"]];
  if(tag==520)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.LoginItems-Settings.extension"]];
  if(tag>=530 && tag<=532){
    selectedDate=tag==532?nil:[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitMonth value:tag==530?-1:1 toDate:selectedDate?:NSDate.date options:0];
    if(selectedDate)selectedDate=[NSCalendar.currentCalendar startOfDayForDate:selectedDate];
    nextEvents=0;
  }
  if(tag==533){
    if([EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent]==EKAuthorizationStatusDenied)
      [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"]];
    else{
      if(!events)events=[EKEventStore new];
      [events requestFullAccessToEventsWithCompletion:^(BOOL granted,NSError *err){dispatch_async(dispatch_get_main_queue(),^{nextEvents=0;postAction(998);});}];
    }
  }
  if(tag==534)worldClock(-1);
  if(tag>=600&&tag<642){selectedDate=[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitDay value:tag-600 toDate:gridStart options:0];nextEvents=0;}
  if(tag>=700&&tag<750)worldClock(tag-700);
  if(tag>=900&&tag<990){
    NSString *ipAddress=D[F(@"addr%ld",tag-900)];
    if(ipAddress){[NSPasteboard.generalPasteboard clearContents];[NSPasteboard.generalPasteboard setString:ipAddress forType:NSPasteboardTypeString];}
  }
}
void sampleExtras(long detail){
  static dispatch_once_t once;
  dispatch_once(&once,^{
    prefs=testMode?nil:NSUserDefaults.standardUserDefaults;
    clocks=[[prefs arrayForKey:@"cities"] mutableCopy]?:[@[@{@"name":@"San Francisco",@"tz":@"America/Los_Angeles"},@{@"name":@"New York",@"tz":@"America/New_York"},@{@"name":@"London",@"tz":@"Europe/London"},@{@"name":@"Tokyo",@"tz":@"Asia/Tokyo"}] mutableCopy];
    NSURLSessionConfiguration *conf=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    conf.HTTPCookieStorage=nil;conf.URLCache=nil;session=[NSURLSession sessionWithConfiguration:conf];
    place=[prefs dictionaryForKey:@"weatherLocation"];
    if(testMode&&[NSProcessInfo.processInfo.arguments containsObject:@"--forecast"])place=@{@"city":@"London",@"latitude":@51.51,@"longitude":@(-0.13)};
    if(place)D[@"city"]=place[@"city"];
    if(!testMode)[UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings){
      dispatch_async(dispatch_get_main_queue(),^{D[@"notifications"]=settings.authorizationStatus==UNAuthorizationStatusAuthorized?@"Allowed":settings.authorizationStatus==UNAuthorizationStatusDenied?@"Off in Settings":@"Enable a rule";});
    }];
  });
  D[@"clock"]=timeString(NSDate.date,[prefs boolForKey:@"twelve"]?@"EEE h:mm a":@"EEE HH:mm",nil);
  D[@"time"]=timeString(NSDate.date,[prefs boolForKey:@"twelve"]?@"h:mm a":@"HH:mm",nil);
  D[@"date"]=timeString(NSDate.date,@"EEE, MMMM d",nil);
  if(detail==7)calendarData();
  if(place&&NSDate.timeIntervalSinceReferenceDate>=nextWeather)requestForecast();
  if([prefs boolForKey:@"rule11"]&&NSDate.timeIntervalSinceReferenceDate>=nextIP)ip();
}
