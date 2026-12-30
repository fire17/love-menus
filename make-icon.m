// Rebuild the application icon with AppKit and iconutil.
#import <AppKit/AppKit.h>
static NSColor *color(int c){return [NSColor colorWithSRGBRed:(c>>16)/255. green:((c>>8)&255)/255. blue:(c&255)/255. alpha:1];}
int main(int argc,const char **argv){@autoreleasepool{
  if(argc!=2)return 1;
  for(int s=16;s<=512;s*=2){
    if(s==64)continue;
    for(int scale=1;scale<=2;scale++){
      int pixels=s*scale;
      NSBitmapImageRep *rep=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:nil pixelsWide:pixels pixelsHigh:pixels bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
      NSGraphicsContext *ctx=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
      NSGraphicsContext.currentContext=ctx;
      CGContextScaleCTM(ctx.CGContext,pixels/1024.,pixels/1024.);
      NSBezierPath *tile=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100,100,824,824) xRadius:187 yRadius:187];
      [NSGraphicsContext saveGraphicsState];
      NSShadow *shadow=[NSShadow new];shadow.shadowColor=[NSColor colorWithWhite:0 alpha:.36];shadow.shadowBlurRadius=20*pixels/1024.;shadow.shadowOffset=NSMakeSize(0,-12*pixels/1024.);[shadow set];
      [color(0x0a1020) setFill];[tile fill];[NSGraphicsContext restoreGraphicsState];
      [[[NSGradient alloc]initWithStartingColor:color(0x34374c) endingColor:color(0x0b0d1a)] drawInBezierPath:tile angle:-90];
      [[NSColor colorWithWhite:1 alpha:.16]setStroke];tile.lineWidth=4;[tile stroke];
      int bars[]={323,403,481,526,555,562,549,510,446,510,549,562,555,526,481,403,323};
      for(int i=0;i<17;i++){
        double ht=bars[i],dx=abs(8-i);
        double y=220+dx*33;
        if(i<8)y+=14*sin(i*.6);else y-=13*sin(i*.52);
        double top=MIN(780,y+ht-143-dx*6);
        NSBezierPath *line=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(188+i*38,y,27,top-y) xRadius:13.5 yRadius:13.5];
        NSColor *a=[color(0x0096ff) blendedColorWithFraction:i/16. ofColor:color(0xff347f)];
        NSColor *b=[color(0x55ebff) blendedColorWithFraction:i/16. ofColor:color(0xff91cd)];
        [[[NSGradient alloc]initWithStartingColor:a endingColor:b] drawInBezierPath:line angle:90];
      }
      NSGraphicsContext.currentContext=nil;
      NSString *name=[NSString stringWithFormat:@"%s/icon_%dx%d%@.png",argv[1],s,s,scale==2?@"@2x":@""];
      if(![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:name atomically:YES])return 2;
    }
  }
}return 0;}
