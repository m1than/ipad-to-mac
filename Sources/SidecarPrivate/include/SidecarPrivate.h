// Приватные API. Сигнатуры сняты с runtime macOS 27.2 (class_copyMethodList).
// Классы ищутся через NSClassFromString: если Apple их уберёт, утилита сообщит об ошибке, а не упадёт при запуске.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Виртуальный дисплей существует, пока жив этот объект.
@interface SPVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
/// sizes — логические размеры (точки) в NSValue(size); каждый получает HiDPI-режим 2x.
+ (nullable instancetype)createWithName:(NSString *)name
                                  sizes:(NSArray<NSValue *> *)sizes
                            refreshRate:(double)refreshRate
                                  error:(NSError **)error;
@end

typedef NS_ENUM(NSInteger, SPTransport) { SPTransportUnknown = 0, SPTransportWired = 2 };

/// Текущая сессия Sidecar.
@interface SPSession : NSObject
@property(nonatomic, readonly) id device;
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) NSInteger framerate;
@property(nonatomic, readonly) NSInteger transport;
@property(nonatomic, readonly) NSInteger maxBitrate;
@property(nonatomic, readonly) BOOL lowLatency;
@end

@interface SPSidecar : NSObject
+ (BOOL)isAvailable;
+ (nullable SPSession *)currentSession;
/// Блокирующие вызовы, не для главного потока.
+ (BOOL)disconnect:(id)device error:(NSError **)error;
/// config — свойства SidecarDisplayConfig; пусто — конфигурация Apple по умолчанию.
+ (BOOL)connect:(id)device config:(NSDictionary<NSString *, NSNumber *> *)config error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
