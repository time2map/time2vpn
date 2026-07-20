#import "ScepterNEBridge.h"

#import <Foundation/Foundation.h>
#import <NetworkExtension/NetworkExtension.h>

#include <stdlib.h>
#include <string.h>

static NSString *const kTunnelBundleID = @"com.time2map.vpn.tunnel";
static NSString *const kAppGroupID = @"group.com.time2map.vpn";

static void set_err(char **err_msg, NSString *message) {
  if (err_msg == NULL) {
    return;
  }
  const char *utf8 = message.UTF8String ?: "unknown error";
  *err_msg = strdup(utf8);
}

static NETunnelProviderManager *LoadOrCreateManager(NSError **outError) {
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  __block NETunnelProviderManager *result = nil;
  __block NSError *blockError = nil;

  [NETunnelProviderManager loadAllFromPreferencesWithCompletionHandler:^(
                               NSArray<NETunnelProviderManager *> *_Nullable managers,
                               NSError *_Nullable error) {
    if (error) {
      blockError = error;
      dispatch_semaphore_signal(sem);
      return;
    }
    if (managers.count > 0) {
      result = managers.firstObject;
      dispatch_semaphore_signal(sem);
      return;
    }
    NETunnelProviderManager *manager = [[NETunnelProviderManager alloc] init];
    NETunnelProviderProtocol *proto = [[NETunnelProviderProtocol alloc] init];
    proto.providerBundleIdentifier = kTunnelBundleID;
    proto.serverAddress = @"Time2VPN";
    manager.protocolConfiguration = proto;
    manager.localizedDescription = @"Time2VPN";
    manager.enabled = YES;
    [manager saveToPreferencesWithCompletionHandler:^(NSError *_Nullable saveError) {
      if (saveError) {
        blockError = saveError;
        dispatch_semaphore_signal(sem);
        return;
      }
      [manager loadFromPreferencesWithCompletionHandler:^(NSError *_Nullable loadError) {
        blockError = loadError;
        result = loadError ? nil : manager;
        dispatch_semaphore_signal(sem);
      }];
    }];
  }];

  dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
  if (outError) {
    *outError = blockError;
  }
  return result;
}

int scepter_ne_start(char **err_msg) {
  @autoreleasepool {
    NSError *error = nil;
    NETunnelProviderManager *manager = LoadOrCreateManager(&error);
    if (!manager) {
      set_err(err_msg, error.localizedDescription ?: @"failed to load VPN manager");
      return -1;
    }
    NSError *startError = nil;
    BOOL ok = [manager.connection startVPNTunnelAndReturnError:&startError];
    if (!ok) {
      set_err(err_msg, startError.localizedDescription ?: @"startVPNTunnel failed");
      return -2;
    }
    return 0;
  }
}

int scepter_ne_stop(char **err_msg) {
  @autoreleasepool {
    NSError *error = nil;
    NETunnelProviderManager *manager = LoadOrCreateManager(&error);
    if (!manager) {
      set_err(err_msg, error.localizedDescription ?: @"failed to load VPN manager");
      return -1;
    }
    [manager.connection stopVPNTunnel];
    return 0;
  }
}

int scepter_ne_write_active_config(const char *json_utf8, char **err_msg) {
  @autoreleasepool {
    if (json_utf8 == NULL) {
      set_err(err_msg, @"json is NULL");
      return -1;
    }
    NSURL *container =
        [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:kAppGroupID];
    if (!container) {
      set_err(err_msg, @"App Group container unavailable — check entitlements / Team ID");
      return -2;
    }
    NSURL *path = [container URLByAppendingPathComponent:@"active-config.json"];
    NSData *data = [NSData dataWithBytes:json_utf8 length:strlen(json_utf8)];
    NSError *writeError = nil;
    if (![data writeToURL:path options:NSDataWritingAtomic error:&writeError]) {
      set_err(err_msg, writeError.localizedDescription ?: @"write failed");
      return -3;
    }
    return 0;
  }
}
