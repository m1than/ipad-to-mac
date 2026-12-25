#import "SidecarPrivate.h"
#import <dlfcn.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)hz;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@property(nonatomic, strong) dispatch_queue_t queue;
@end
@interface CGVirtualDisplay : NSObject
- (nullable instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@property(nonatomic, readonly) unsigned int displayID;
@end

@interface SidecarDisplayConfig : NSObject
@property(nonatomic, copy, nullable) NSNumber *framerate;
@property(nonatomic, copy, nullable) NSNumber *txMaxBitrate, *lowLatency;
@property(nonatomic) long long transport;
@end
@interface SidecarDisplayManager : NSObject
+ (instancetype)sharedManager;
- (NSArray *)devices;
- (NSArray *)connectedDevices;
- (nullable SidecarDisplayConfig *)configForDevice:(id)device;
- (void)connectToDevice:(id)device withConfig:(nullable SidecarDisplayConfig *)c completion:(void (^)(NSError *_Nullable))done;
- (void)disconnectFromDevice:(id)device completion:(void (^)(NSError *_Nullable))done;
@end

static NSError *fail(NSString *message) {
  return [NSError errorWithDomain:@"sidecar120" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}

@implementation SPVirtualDisplay {
  CGVirtualDisplay *_display;
}

+ (instancetype)createWithName:(NSString *)name sizes:(NSArray<NSValue *> *)sizes refreshRate:(double)hz error:(NSError **)error {
  Class D = NSClassFromString(@"CGVirtualDisplay"), Desc = NSClassFromString(@"CGVirtualDisplayDescriptor");
  Class Set = NSClassFromString(@"CGVirtualDisplaySettings"), Mode = NSClassFromString(@"CGVirtualDisplayMode");
  if (!D || !Desc || !Set || !Mode) {
    if (error) *error = fail(@"CGVirtualDisplay is missing in this version of macOS");
    return nil;
  }
  @try {
    NSMutableArray *modes = [NSMutableArray array];
    CGSize max = CGSizeZero;
    for (NSValue *v in sizes) {
      CGSize s = v.sizeValue;
      max.width = MAX(max.width, s.width * 2);
      max.height = MAX(max.height, s.height * 2);
      [modes addObject:[[Mode alloc] initWithWidth:s.width height:s.height refreshRate:hz]];
    }
    CGVirtualDisplayDescriptor *desc = [[Desc alloc] init];
    desc.name = name;
    desc.maxPixelsWide = max.width;
    desc.maxPixelsHigh = max.height;
    desc.sizeInMillimeters = CGSizeMake(max.width * 25.4 / 264, max.height * 25.4 / 264);  // 264 ppi, как у iPad
    // Постоянные ID, чтобы macOS узнавала дисплей между запусками.
    desc.vendorID = 0x5343;
    desc.productID = 0x0120;
    desc.serialNum = 1;
    desc.redPrimary = CGPointMake(0.680, 0.320);  // Display P3
    desc.greenPrimary = CGPointMake(0.265, 0.690);
    desc.bluePrimary = CGPointMake(0.150, 0.060);
    desc.whitePoint = CGPointMake(0.3127, 0.3290);
    desc.queue = dispatch_queue_create("sidecar120.virtual-display", DISPATCH_QUEUE_SERIAL);

    CGVirtualDisplay *display = [[D alloc] initWithDescriptor:desc];
    CGVirtualDisplaySettings *settings = [[Set alloc] init];
    settings.hiDPI = 1;
    settings.modes = modes;
    if (!display || ![display applySettings:settings]) {
      if (error) *error = fail(@"macOS refused to create a virtual display");
      return nil;
    }
    SPVirtualDisplay *result = [[self alloc] init];
    result->_display = display;
    return result;
  } @catch (NSException *e) {
    if (error) *error = fail(e.reason ?: e.name);
    return nil;
  }
}

- (CGDirectDisplayID)displayID { return _display.displayID; }
@end

@interface SPSession ()
@property(nonatomic, readwrite) id device;
@property(nonatomic, readwrite) NSString *name;
@property(nonatomic, readwrite) NSInteger framerate, transport, maxBitrate;
@property(nonatomic, readwrite) BOOL lowLatency;
@end
@implementation SPSession
@end

@implementation SPSidecar

+ (SidecarDisplayManager *)manager {
  static SidecarDisplayManager *m;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_NOW);
    m = [NSClassFromString(@"SidecarDisplayManager") sharedManager];
  });
  return m;
}

+ (BOOL)isAvailable {
  SEL s = @selector(connectToDevice:withConfig:completion:);
  return [[self manager] respondsToSelector:s] &&
         [NSClassFromString(@"SidecarDisplayConfig") instancesRespondToSelector:@selector(setFramerate:)];
}

+ (SPSession *)currentSession {
  @try {
    id device = [self manager].connectedDevices.firstObject;
    if (!device) return nil;
    SidecarDisplayConfig *config = [[self manager] configForDevice:device];
    SPSession *s = [[SPSession alloc] init];
    s.device = device;
    s.name = [device valueForKey:@"name"] ?: @"iPad";
    s.framerate = config.framerate.integerValue;
    s.transport = config.transport;
    s.maxBitrate = config.txMaxBitrate.integerValue;
    s.lowLatency = config.lowLatency.boolValue;
    return s;
  } @catch (NSException *e) {
    return nil;
  }
}

+ (BOOL)wait:(NSError **)error for:(void (^)(void (^done)(NSError *)))start {
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  __block NSError *result = nil;
  @try {
    start(^(NSError *e) {
      result = e;
      dispatch_semaphore_signal(sem);
    });
  } @catch (NSException *e) {
    if (error) *error = fail(e.reason ?: e.name);
    return NO;
  }
  if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC))) {
    if (error) *error = fail(@"Sidecar did not respond within 40 seconds");
    return NO;
  }
  if (result && error) *error = result;
  return result == nil;
}

+ (BOOL)disconnect:(id)device error:(NSError **)error {
  return [self wait:error for:^(void (^done)(NSError *)) {
    [[self manager] disconnectFromDevice:device completion:done];
  }];
}

+ (BOOL)connect:(id)device config:(NSDictionary<NSString *, NSNumber *> *)values error:(NSError **)error {
  return [self wait:error for:^(void (^done)(NSError *)) {
    SidecarDisplayConfig *config = nil;
    if (values.count) {
      config = [[NSClassFromString(@"SidecarDisplayConfig") alloc] init];
      [config setValuesForKeysWithDictionary:values];
    }
    // После отключения объект устройства может обновиться: берём свежий, если он уже в списке.
    id target = device;
    for (id d in [self manager].devices)
      if ([[d valueForKey:@"identifier"] isEqual:[device valueForKey:@"identifier"]]) target = d;
    [[self manager] connectToDevice:target withConfig:config completion:done];
  }];
}
@end
