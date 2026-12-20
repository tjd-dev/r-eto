//
//  HomeKitOffload.h
//  MinisApp
//
//  Native offload handler for `apple-homekit` — HomeKit.
//

#ifndef HomeKitOffload_h
#define HomeKitOffload_h

#import <Foundation/Foundation.h>

/// Off the main thread, after the caller has checked apple-homekit permission.
NSDictionary<NSString *, id> * _Nonnull eto_homekit_run(NSString * _Nonnull action,
    NSDictionary<NSString *, NSString *> * _Nonnull options, BOOL (^ _Nullable cancelled)(void));

/// Register the apple-homekit native handler.
void homekit_offload_register(void);

#endif /* HomeKitOffload_h */
